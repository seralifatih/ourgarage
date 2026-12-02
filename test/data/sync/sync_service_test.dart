import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/vehicle_repository.dart';
import 'package:ourgarage/data/sync/sync_payloads.dart';
import 'package:ourgarage/data/sync/sync_service.dart';
import 'package:ourgarage/features/household/household_migration_service.dart';
import 'package:ourgarage/services/remote_garage.dart';

import '../../support/fake_remote_garage.dart';

const _householdId = 'household-1';
const _vehicleId = 'vehicle-1';

/// Fixed instants, so "which edit is newer" is a fact rather than a race.
final _t0 = DateTime.utc(2026, 6, 1, 12);
final _t1 = DateTime.utc(2026, 6, 1, 13);
final _t2 = DateTime.utc(2026, 6, 1, 14);

void main() {
  late AppDatabase db;
  late FakeRemoteGarage remote;
  late SyncService sync;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    remote = FakeRemoteGarage();
    sync = SyncService(db: db, remote: remote);

    await db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: _vehicleId,
        nickname: 'Blue Civic',
        odometerUnit: 'mi',
        odometer: const Value(10000),
        householdId: const Value(_householdId),
        createdAt: _t0,
        updatedAt: _t0,
      ),
    );
  });

  tearDown(() async {
    await sync.dispose();
    await db.close();
  });

  /// Returns whether everything got through, which the offline cases assert on.
  Future<bool> runSync() => sync.sync(householdId: _householdId);

  /// A row as another device would have pushed it.
  Map<String, dynamic> remoteRecord({
    required String id,
    required DateTime updatedAt,
    String type = 'oilChange',
    double? cost,
    DateTime? deletedAt,
  }) {
    return {
      'id': id,
      'vehicle_id': _vehicleId,
      'performed_at': _t0.toIso8601String(),
      'odometer': 10000,
      'type': type,
      'custom_type_label': null,
      'notes': null,
      'cost': cost,
      'currency': 'USD',
      'created_at': _t0.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'deleted_at': deletedAt?.toIso8601String(),
    };
  }

  Future<void> insertLocalRecord({
    required String id,
    required DateTime at,
    double? cost,
  }) {
    return db.serviceRecordDao.insertRecord(
      ServiceRecordsCompanion.insert(
        id: id,
        vehicleId: _vehicleId,
        performedAt: _t0,
        type: ServiceType.oilChange.name,
        cost: Value(cost),
        createdAt: at,
        updatedAt: at,
      ),
    );
  }

  group('local writes enqueue', () {
    test('every write lands in the outbox', () async {
      // The vehicle from setUp, plus this record.
      await insertLocalRecord(id: 'record-1', at: _t0);

      final pending = await db.syncQueueDao.pending();
      expect(pending, hasLength(2));
      expect(
        pending.map((p) => p.entityType),
        containsAll(<String>['vehicle', 'serviceRecord']),
      );
    });

    test('repeated edits to one row coalesce into a single entry', () async {
      await insertLocalRecord(id: 'record-1', at: _t0);
      for (var i = 0; i < 5; i++) {
        await db.serviceRecordDao.updateRecord(
          'record-1',
          ServiceRecordsCompanion(
            cost: Value(10.0 * i),
            updatedAt: Value(_t0.add(Duration(minutes: i))),
          ),
        );
      }

      final forRecord = (await db.syncQueueDao.pending())
          .where((p) => p.entityId == 'record-1')
          .toList();
      expect(forRecord, hasLength(1), reason: 'one row per entity');
    });
  });

  group('offline write then reconnect', () {
    test('writes survive being offline and push on reconnect', () async {
      remote.offline = true;

      // The garage with no signal. Everything must still work.
      await insertLocalRecord(id: 'record-1', at: _t0, cost: 80);
      await insertLocalRecord(id: 'record-2', at: _t1, cost: 45);

      final okOffline = await runSync();
      expect(okOffline, isFalse);
      expect(remote.serviceRecords, isEmpty);
      expect(sync.status, SyncStatus.pendingOffline);

      // The local database is entirely unaffected — this is the read path.
      expect(await db.serviceRecordDao.getAllRecords(), hasLength(2));

      remote.offline = false;
      final okOnline = await runSync();

      expect(okOnline, isTrue);
      expect(remote.serviceRecords, hasLength(2));
      expect(remote.vehicles, hasLength(1));
      expect(await db.syncQueueDao.pending(), isEmpty);
      expect(sync.status, SyncStatus.idle);
    });

    test(
      'a failed push leaves the entry queued and counts the attempt',
      () async {
        await insertLocalRecord(id: 'record-1', at: _t0);

        remote.failOn = 'upsertVehicles';
        await runSync();

        final pending = await db.syncQueueDao.pending();
        expect(pending, isNotEmpty);
        expect(pending.first.attempts, greaterThanOrEqualTo(1));
      },
    );

    test('pulled rows are not queued straight back for pushing', () async {
      // The ping-pong bug: applying a pulled change through the DAOs would
      // enqueue it again, and two devices would bounce it forever.
      remote.seedRemote(
        'serviceRecord',
        remoteRecord(id: 'from-peer', updatedAt: _t1),
      );

      await runSync();

      expect(await db.syncQueueDao.pending(), isEmpty);
    });
  });

  group('conflicting edits on two devices', () {
    test('the later edit wins, whichever side it came from', () async {
      await insertLocalRecord(id: 'record-1', at: _t0, cost: 80);
      await runSync();

      // The peer edited the same record afterwards.
      remote.seedRemote(
        'serviceRecord',
        remoteRecord(id: 'record-1', updatedAt: _t2, cost: 120),
      );

      await runSync();

      final local = await db.serviceRecordDao.getRecord('record-1');
      expect(local?.cost, 120, reason: 'the newer remote edit wins');
      expect(local?.updatedAt.toUtc(), _t2);
    });

    test(
      'an unpushed local edit is not reverted by an older remote row',
      () async {
        // This is the case that makes naive "remote always wins" sync lose data.
        await insertLocalRecord(id: 'record-1', at: _t0, cost: 80);
        await runSync();

        // Offline, the user edits it. Meanwhile the remote still holds the old
        // copy — older than what is on this device.
        remote.offline = true;
        await db.serviceRecordDao.updateRecord(
          'record-1',
          ServiceRecordsCompanion(
            cost: const Value(200),
            updatedAt: Value(_t2),
          ),
        );
        remote.offline = false;

        await runSync();

        final local = await db.serviceRecordDao.getRecord('record-1');
        expect(
          local?.cost,
          200,
          reason: 'the local edit is newer and survives',
        );
        // And it reached the peer rather than being quietly dropped.
        expect(remote.serviceRecords['record-1']?['cost'], 200);
      },
    );

    test('an equal timestamp is left alone rather than churned', () async {
      await insertLocalRecord(id: 'record-1', at: _t1, cost: 80);
      await runSync();

      remote.seedRemote(
        'serviceRecord',
        remoteRecord(id: 'record-1', updatedAt: _t1, cost: 999),
      );

      await runSync();

      final local = await db.serviceRecordDao.getRecord('record-1');
      expect(local?.cost, 80, reason: 'not strictly newer, so not applied');
    });
  });

  group('a delete racing an edit', () {
    test('a delete propagates as a tombstone, not a disappearance', () async {
      await insertLocalRecord(id: 'record-1', at: _t0);
      await runSync();

      await db.serviceRecordDao.softDeleteRecord('record-1', _t1);
      await runSync();

      final pushed = remote.serviceRecords['record-1'];
      expect(pushed, isNotNull, reason: 'the row still exists remotely');
      expect(pushed?['deleted_at'], isNotNull);
    });

    test('a stale edit does not resurrect a deleted row', () async {
      // Device A deletes at t1. Device B, which never saw the delete, pushes
      // an edit it made at t0. The delete is newer and must hold.
      await insertLocalRecord(id: 'record-1', at: _t0);
      await runSync();

      await db.serviceRecordDao.softDeleteRecord('record-1', _t1);
      await runSync();

      remote.seedRemote(
        'serviceRecord',
        remoteRecord(id: 'record-1', updatedAt: _t0, cost: 55),
      );

      await runSync();

      final local = await db.serviceRecordDao.getRecord('record-1');
      expect(
        local,
        isNull,
        reason: 'getRecord filters tombstones — it must stay deleted',
      );
    });

    test(
      'a genuinely newer edit does undelete, since that is what LWW means',
      () async {
        await insertLocalRecord(id: 'record-1', at: _t0);
        await db.serviceRecordDao.softDeleteRecord('record-1', _t1);
        await runSync();

        // Someone edited it after the delete: under last-write-wins that is a
        // deliberate resurrection, not a stale push.
        remote.seedRemote(
          'serviceRecord',
          remoteRecord(id: 'record-1', updatedAt: _t2, cost: 70),
        );

        await runSync();

        final local = await db.serviceRecordDao.getRecord('record-1');
        expect(local?.cost, 70);
      },
    );

    test('deleting a vehicle propagates tombstones to its children', () async {
      await insertLocalRecord(id: 'record-1', at: _t0);
      await db.reminderRuleDao.insertRule(
        ReminderRulesCompanion.insert(
          id: 'rule-1',
          vehicleId: _vehicleId,
          type: ServiceType.oilChange.name,
          intervalMonths: const Value(6),
          createdAt: _t0,
          updatedAt: _t0,
        ),
      );
      await runSync();

      await db.vehicleDao.softDeleteVehicle(_vehicleId, _t1);
      await runSync();

      // A peer that only heard about the vehicle would keep showing its
      // history, so every child needs its own tombstone pushed.
      expect(remote.vehicles[_vehicleId]?['deleted_at'], isNotNull);
      expect(remote.serviceRecords['record-1']?['deleted_at'], isNotNull);
      expect(remote.reminderRules['rule-1']?['deleted_at'], isNotNull);
    });
  });

  group('pull', () {
    test('an edit that reaches the server late is still seen', () async {
      // A peer edited offline at t0 and only got signal after this device had
      // already pulled. A cursor on updated_at would skip it forever.
      await runSync();
      await runSync();
      remote.seedRemote(
        'serviceRecord',
        remoteRecord(id: 'late', updatedAt: _t0),
      );

      await runSync();

      expect(await db.serviceRecordDao.getRecord('late'), isNotNull);
    });

    test('an unreadable row costs neither the others nor the push', () async {
      await insertLocalRecord(id: 'mine', at: _t0);
      remote.vehicles[_vehicleId] = {
        ...SyncPayloads.vehicleToRemote(
          (await db.vehicleDao.getVehicle(_vehicleId))!,
        ),
      };
      remote
        ..seedRemote('serviceRecord', {
          ...remoteRecord(id: 'bad', updatedAt: _t1),
          'updated_at': null,
        })
        ..seedRemote('serviceRecord', remoteRecord(id: 'good', updatedAt: _t1));

      expect(await runSync(), isFalse);

      expect(await db.serviceRecordDao.getRecord('good'), isNotNull);
      expect(remote.serviceRecords, contains('mine'));
      expect(sync.status, SyncStatus.idle);
    });

    test('nothing is pushed over rows that could not be fetched', () async {
      remote.failOn = 'fetchHousehold';

      expect(await runSync(), isFalse);
      expect(remote.vehicles, isEmpty);
      expect(await db.syncQueueDao.pending(), hasLength(1));
    });

    test('a new vehicle from a peer arrives before its children', () async {
      // Reversing the order would violate the local foreign key.
      remote.seedRemote('vehicle', {
        'id': 'peer-vehicle',
        'household_id': _householdId,
        'nickname': 'Peer Truck',
        'make': null,
        'model': null,
        'year': null,
        'plate': null,
        'odometer': 500,
        'odometer_unit': 'km',
        'odometer_updated_at': null,
        'created_at': _t0.toIso8601String(),
        'updated_at': _t1.toIso8601String(),
        'deleted_at': null,
      });
      remote.seedRemote('serviceRecord', {
        ...remoteRecord(id: 'peer-record', updatedAt: _t1),
        'vehicle_id': 'peer-vehicle',
      });

      await runSync();

      expect(await db.vehicleDao.getVehicle('peer-vehicle'), isNotNull);
      expect(await db.serviceRecordDao.getRecord('peer-record'), isNotNull);
    });
  });

  group('sharing a garage', () {
    late AppDatabase own;
    late SyncService ownSync;
    late VehicleRepository vehicles;

    setUp(() {
      own = AppDatabase.forTesting(NativeDatabase.memory());
      ownSync = SyncService(db: own, remote: remote);
      vehicles = VehicleRepository(own.vehicleDao);
    });

    tearDown(() async {
      await ownSync.dispose();
      await own.close();
    });

    Future<void> log(String id, String vehicleId) =>
        own.serviceRecordDao.insertRecord(
          ServiceRecordsCompanion.insert(
            id: id,
            vehicleId: vehicleId,
            performedAt: _t0,
            type: ServiceType.oilChange.name,
            createdAt: _t0,
            updatedAt: _t0,
          ),
        );

    Future<void> share() => HouseholdMigrationService(
      vehicleDao: own.vehicleDao,
      serviceRecordDao: own.serviceRecordDao,
      reminderRuleDao: own.reminderRuleDao,
      remote: remote,
    ).migrate(householdId: _householdId, userId: 'owner');

    test('rows queued before sharing do not hold up later changes', () async {
      final civic = await vehicles.createVehicle(
        nickname: 'Civic',
        odometerUnit: 'mi',
      );
      await share();
      await log('after-share', civic);

      expect(await ownSync.sync(householdId: _householdId), isTrue);

      expect(remote.serviceRecords, contains('after-share'));
      expect(remote.vehicles[civic]?['household_id'], _householdId);
      expect(await own.syncQueueDao.pending(), isEmpty);
    });

    test('a car added after sharing joins the household', () async {
      await vehicles.createVehicle(nickname: 'Civic', odometerUnit: 'mi');
      await share();

      // Offline and before any sync: the shared car alone says which
      // household this is.
      final truck = await vehicles.createVehicle(
        nickname: 'Truck',
        odometerUnit: 'mi',
      );
      await log('truck-service', truck);
      // Re-queues the vehicle behind its own record.
      await vehicles.updateOdometer(truck, 500);

      expect(await ownSync.sync(householdId: _householdId), isTrue);
      expect(remote.vehicles[truck]?['household_id'], _householdId);
      expect(remote.serviceRecords, contains('truck-service'));
    });

    test(
      'a member with no car of their own adds one to the household',
      () async {
        await ownSync.sync(householdId: _householdId);

        final id = await vehicles.createVehicle(
          nickname: 'Wagon',
          odometerUnit: 'km',
        );
        await ownSync.sync(householdId: _householdId);

        expect(remote.vehicles[id]?['household_id'], _householdId);
      },
    );

    test('a car without a household stays on this device', () async {
      final id = await vehicles.createVehicle(
        nickname: 'Mine',
        odometerUnit: 'mi',
      );
      await log('mine', id);

      expect(await ownSync.sync(householdId: _householdId), isTrue);
      expect(remote.vehicles, isEmpty);
      expect(remote.serviceRecords, isEmpty);
      expect(await own.syncQueueDao.pending(), isEmpty);

      // Nothing was lost by not sending it: sharing uploads all of it.
      await share();
      expect(remote.vehicles, contains(id));
      expect(remote.serviceRecords, contains('mine'));
    });

    test('a row that went stale in the queue does not overwrite a newer '
        'edit', () async {
      final civic = await vehicles.createVehicle(
        nickname: 'Civic',
        odometerUnit: 'mi',
      );
      await share();
      // Still queued from before sharing, while a peer moves on.
      remote.seedRemote('vehicle', {
        ...remote.vehicles[civic]!,
        'odometer': 9000,
        'updated_at': DateTime.now()
            .add(const Duration(minutes: 5))
            .toUtc()
            .toIso8601String(),
      });

      await ownSync.sync(householdId: _householdId);

      expect(remote.vehicles[civic]?['odometer'], 9000);
      expect((await own.vehicleDao.getVehicle(civic))?.odometer, 9000);
    });

    test('a row the server rejects does not hold up the rest', () async {
      final civic = await vehicles.createVehicle(
        nickname: 'Civic',
        odometerUnit: 'mi',
      );
      await share();
      await log('behind', civic);
      remote.failOn = 'upsertVehicles';

      expect(await ownSync.sync(householdId: _householdId), isFalse);
      expect(remote.serviceRecords, contains('behind'));
      expect(await own.syncQueueDao.pending(), hasLength(1));

      expect(await ownSync.sync(householdId: _householdId), isTrue);
      expect(await own.syncQueueDao.pending(), isEmpty);
    });
  });

  group('payload round trip', () {
    test('a row survives the trip out and back unchanged', () async {
      await insertLocalRecord(id: 'record-1', at: _t0, cost: 99.5);
      await runSync();

      final sent = remote.serviceRecords['record-1']!;
      final back = SyncPayloads.serviceRecordFromRemote(sent);

      expect(back.id.value, 'record-1');
      expect(back.cost.value, 99.5);
      expect(back.updatedAt.value, _t0);
    });
  });

  group('household premium', () {
    test('a sync caches the household premium flag for every member', () async {
      remote.householdPremium[_householdId] = true;

      await sync.sync(householdId: _householdId);

      expect(await db.householdEntitlementDao.isHouseholdPremium(), isTrue);
    });

    test('a lapsed household premium is cached as not premium', () async {
      await db.householdEntitlementDao.cacheEntitlement(isPremium: true);
      remote.householdPremium[_householdId] = false;

      await sync.sync(householdId: _householdId);

      expect(await db.householdEntitlementDao.isHouseholdPremium(), isFalse);
    });

    test('a failed read keeps the previous value', () async {
      await db.householdEntitlementDao.cacheEntitlement(isPremium: true);
      remote.failOn = 'fetchHouseholdPremium';

      await sync.sync(householdId: _householdId);

      expect(await db.householdEntitlementDao.isHouseholdPremium(), isTrue);
    });
  });

  group('remote changes hook', () {
    late int hookCalls;
    late SyncService hooked;

    setUp(() async {
      hookCalls = 0;
      hooked = SyncService(
        db: db,
        remote: remote,
        onRemoteChanges: () async => hookCalls++,
      );
      // Settle the vehicle from the outer setUp so it isn't "new" below.
      await hooked.sync(householdId: _householdId);
      hookCalls = 0;
    });

    tearDown(() => hooked.dispose());

    Future<void> runHooked() => hooked.sync(householdId: _householdId);

    Map<String, dynamic> remoteRule({
      required DateTime updatedAt,
      int months = 6,
      DateTime? deletedAt,
    }) {
      return {
        'id': 'rule-1',
        'vehicle_id': _vehicleId,
        'type': ServiceType.oilChange.name,
        'custom_type_label': null,
        'interval_months': months,
        'interval_distance': null,
        'last_done_at': null,
        'last_done_odometer': null,
        'is_active': true,
        'created_at': _t0.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'deleted_at': deletedAt?.toIso8601String(),
      };
    }

    Map<String, dynamic> remoteVehicle({
      required DateTime updatedAt,
      int odometer = 10000,
      String? plate,
    }) {
      return {
        ...remote.vehicles[_vehicleId]!,
        'odometer': odometer,
        'plate': plate,
        'updated_at': updatedAt.toIso8601String(),
      };
    }

    test('fires when another member adds a reminder rule', () async {
      remote.seedRemote('reminderRule', remoteRule(updatedAt: _t1));

      await runHooked();

      expect(hookCalls, 1);
      expect(await db.reminderRuleDao.getRule('rule-1'), isNotNull);
    });

    test('fires when a rule is edited or deleted remotely', () async {
      remote.seedRemote('reminderRule', remoteRule(updatedAt: _t1));
      await runHooked();

      remote.seedRemote('reminderRule', remoteRule(updatedAt: _t2, months: 3));
      await runHooked();
      expect(hookCalls, 2, reason: 'edit');

      remote.seedRemote(
        'reminderRule',
        remoteRule(
          updatedAt: _t2.add(const Duration(hours: 1)),
          deletedAt: _t2,
        ),
      );
      await runHooked();
      expect(hookCalls, 3, reason: 'delete');
    });

    test('fires when a vehicle odometer changes remotely', () async {
      remote.seedRemote(
        'vehicle',
        remoteVehicle(
          updatedAt: _t2.add(const Duration(days: 1)),
          odometer: 12000,
        ),
      );

      await runHooked();

      expect(hookCalls, 1);
      expect((await db.vehicleDao.getVehicle(_vehicleId))?.odometer, 12000);
    });

    test('stays quiet for changes notifications do not depend on', () async {
      // A plate edit and a service record: nothing to re-plan.
      remote
        ..seedRemote(
          'vehicle',
          remoteVehicle(
            updatedAt: _t2.add(const Duration(days: 1)),
            plate: 'X',
          ),
        )
        ..seedRemote(
          'serviceRecord',
          remoteRecord(id: 'peer-record', updatedAt: _t1),
        );

      await runHooked();

      expect(hookCalls, 0);
      expect((await db.vehicleDao.getVehicle(_vehicleId))?.plate, 'X');
    });

    test('stays quiet when the pull brings nothing new', () async {
      remote.seedRemote('reminderRule', remoteRule(updatedAt: _t1));
      await runHooked();
      await runHooked();

      expect(hookCalls, 1, reason: 'the second pull applied nothing');
    });

    test('a failing hook does not fail the sync', () async {
      final failing = SyncService(
        db: db,
        remote: remote,
        onRemoteChanges: () async => throw StateError('scheduler down'),
      );
      addTearDown(failing.dispose);
      remote.seedRemote('reminderRule', remoteRule(updatedAt: _t1));

      expect(await failing.sync(householdId: _householdId), isTrue);
    });
  });

  group('one sync at a time', () {
    late _GatedRemoteGarage gated;
    late SyncService gatedSync;

    setUp(() {
      gated = _GatedRemoteGarage();
      gatedSync = SyncService(db: db, remote: gated);
    });

    tearDown(() => gatedSync.dispose());

    test('a call during a run waits for a fresh run instead of being '
        'dropped', () async {
      final first = gatedSync.sync(householdId: _householdId);
      await pumpEventQueue();
      expect(gated.fetches, 1);

      // A change queued after the first run already read the outbox.
      final second = gatedSync.sync(householdId: _householdId);
      await pumpEventQueue();
      expect(gated.fetches, 1, reason: 'never two at once');

      gated.release();
      expect(await first, isTrue);
      await pumpEventQueue();
      expect(gated.fetches, 2, reason: 'the waiting call got its own run');

      gated.release();
      expect(await second, isTrue);
    });

    test('calls arriving during one run share a single follow-up', () async {
      final first = gatedSync.sync(householdId: _householdId);
      await pumpEventQueue();

      final waiting = [
        for (var i = 0; i < 3; i++) gatedSync.sync(householdId: _householdId),
      ];

      gated.release();
      await first;
      await pumpEventQueue();
      gated.release();
      await Future.wait(waiting);

      expect(gated.fetches, 2);
      expect(gated.maxConcurrent, 1);
    });
  });

  group('householdPremiumFromRow', () {
    final now = DateTime.utc(2026, 11, 17);

    test('honours the flag and the expiry', () {
      expect(householdPremiumFromRow(null, now), isFalse);
      expect(householdPremiumFromRow({'is_premium': false}, now), isFalse);
      expect(
        householdPremiumFromRow({
          'is_premium': true,
          'premium_expires_at': null,
        }, now),
        isTrue,
        reason: 'lifetime',
      );
      expect(
        householdPremiumFromRow({
          'is_premium': true,
          'premium_expires_at': '2026-12-01T00:00:00Z',
        }, now),
        isTrue,
      );
      expect(
        householdPremiumFromRow({
          'is_premium': true,
          'premium_expires_at': '2026-11-01T00:00:00Z',
        }, now),
        isFalse,
        reason: 'expired, even if the webhook has not cleared the flag yet',
      );
    });
  });
}

/// Holds every fetch until the test releases it, so runs can be overlapped
/// deliberately.
class _GatedRemoteGarage extends FakeRemoteGarage {
  final _gates = <Completer<void>>[];
  int fetches = 0;
  int _running = 0;
  int maxConcurrent = 0;

  void release() => _gates.removeAt(0).complete();

  @override
  Future<List<Map<String, dynamic>>> fetchHousehold(String householdId) async {
    fetches++;
    _running++;
    if (_running > maxConcurrent) maxConcurrent = _running;
    final gate = Completer<void>();
    _gates.add(gate);
    await gate.future;
    _running--;
    return super.fetchHousehold(householdId);
  }
}
