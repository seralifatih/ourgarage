import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/reminder_rule_repository.dart';
import 'package:ourgarage/data/sync/sync_payloads.dart';
import 'package:ourgarage/features/reminders/reminder_engine.dart';
import 'package:ourgarage/features/reminders/reminder_engine_adapter.dart';

/// Where a distance rule counts from before it is first done.
void main() {
  late AppDatabase db;
  late ReminderRuleRepository rules;
  final now = DateTime(2026, 12, 2, 12);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    rules = ReminderRuleRepository(db.reminderRuleDao, clock: () => now);
  });

  tearDown(() => db.close());

  Future<void> addVehicle(String id, {int odometer = 0, DateTime? readAt}) {
    return db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: id,
        nickname: 'Car $id',
        odometerUnit: 'km',
        odometer: Value(odometer),
        odometerUpdatedAt: Value(readAt),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<ReminderRule> rule(String id) =>
      db.reminderRuleDao.getRule(id).then((r) => r!);

  group('creating a rule', () {
    test('a distance rule counts from the current reading', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);

      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      expect((await rule(id)).distanceBaseline, 40000);
    });

    test('a time-only rule gets none', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);

      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalMonths: 6,
      );

      expect((await rule(id)).distanceBaseline, isNull);
    });

    test('a car whose odometer was never entered gives none', () async {
      // 0 here means "unknown", not a reading.
      await addVehicle('v1');

      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      expect((await rule(id)).distanceBaseline, isNull);
    });

    test('adding a distance interval later counts from then', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalMonths: 6,
      );

      await rules.updateRule(id, intervalDistance: const Value(10000));

      expect((await rule(id)).distanceBaseline, 40000);
    });
  });

  group('re-anchoring', () {
    Future<String> distanceRule() async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      return rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );
    }

    test('a service logged without a reading counts from today', () async {
      final id = await distanceRule();
      await db.vehicleDao.updateOdometer('v1', 50300, now);

      await rules.markRuleDone(id, now, null);

      final done = await rule(id);
      expect(done.lastDoneOdometer, isNull);
      expect(done.distanceBaseline, 50300, reason: 'not overdue any more');
    });

    test('clearing the last-done reading counts from today', () async {
      final id = await distanceRule();
      await rules.markRuleDone(id, now, 45000);
      await db.vehicleDao.updateOdometer('v1', 47000, now);

      await rules.updateRule(id, lastDoneOdometer: const Value(null));

      expect((await rule(id)).distanceBaseline, 47000);
    });

    test('an edit that leaves the reading empty keeps the start', () async {
      // The form sends the field on every save, empty or not.
      final id = await distanceRule();
      await db.vehicleDao.updateOdometer('v1', 47000, now);

      await rules.updateRule(
        id,
        type: ServiceType.oilChange,
        lastDoneOdometer: const Value(null),
      );

      expect((await rule(id)).distanceBaseline, 40000);
    });

    test('a distance interval removed and added back starts over', () async {
      final id = await distanceRule();
      await rules.updateRule(
        id,
        intervalMonths: const Value(6),
        intervalDistance: const Value(null),
      );
      await db.vehicleDao.updateOdometer('v1', 60000, now);

      await rules.updateRule(id, intervalDistance: const Value(10000));

      expect((await rule(id)).distanceBaseline, 60000);
    });

    test('a service with a higher reading anchors the other rules', () async {
      await addVehicle('v1');
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      await db.serviceRecordDao.insertRecordAndSyncOdometer(
        ServiceRecordsCompanion.insert(
          id: 'tyres',
          vehicleId: 'v1',
          performedAt: now,
          type: ServiceType.tireRotation.name,
          odometer: const Value(82000),
          createdAt: now,
          updatedAt: now,
        ),
        vehicleId: 'v1',
        odometer: 82000,
        now: now,
      );

      expect((await rule(id)).distanceBaseline, 82000);
    });
  });

  group('the engine', () {
    test('counts from the baseline until the rule is done', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );
      await db.vehicleDao.updateOdometer('v1', 49600, now);

      final status = ReminderEngine.compute(
        rule: (await rule(id)).toEngineInput(),
        vehicle: (await db.vehicleDao.getVehicle('v1'))!.toEngineContext(),
        now: now,
      );
      expect(status.dueOdometer, 50000);
      expect(status.distanceRemaining, 400);

      await rules.markRuleDone(id, now, 49600);
      final rebased = ReminderEngine.compute(
        rule: (await rule(id)).toEngineInput(),
        vehicle: (await db.vehicleDao.getVehicle('v1'))!.toEngineContext(),
        now: now,
      );
      expect(rebased.dueOdometer, 59600, reason: 'the last service wins');
    });
  });

  group('readings', () {
    test('the first real reading anchors a rule that had none', () async {
      await addVehicle('v1');
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      await db.vehicleDao.updateOdometer('v1', 82000, now);

      expect((await rule(id)).distanceBaseline, 82000);
      expect(
        (await db.syncQueueDao.pending()).map((p) => p.entityId),
        contains(id),
        reason: 'household members get the anchor too',
      );
    });

    test('a later reading leaves an anchored rule alone', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      await db.vehicleDao.updateOdometer('v1', 45000, now);

      expect((await rule(id)).distanceBaseline, 40000);
    });

    test('correcting a typo clamps a baseline above the fix', () async {
      await addVehicle('v1', odometer: 400000, readAt: now);
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );

      await db.vehicleDao.updateOdometer('v1', 40000, now);

      expect((await rule(id)).distanceBaseline, 40000);
    });
  });

  group('sync payloads', () {
    test('a set baseline is sent, a missing one is left out', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      final anchored = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );
      final timed = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalMonths: 6,
      );

      expect(
        SyncPayloads.reminderRuleToRemote(await rule(anchored)),
        containsPair('distance_baseline', 40000),
      );
      expect(
        SyncPayloads.reminderRuleToRemote(await rule(timed)),
        isNot(contains('distance_baseline')),
      );
    });

    test('a null from the server does not wipe a local baseline', () async {
      await addVehicle('v1', odometer: 40000, readAt: now);
      final id = await rules.createRule(
        vehicleId: 'v1',
        type: ServiceType.oilChange,
        intervalDistance: 10000,
      );
      final remote = {
        ...SyncPayloads.reminderRuleToRemote(await rule(id)),
        'distance_baseline': null,
        'interval_distance': 12000,
      };

      await db
          .into(db.reminderRules)
          .insertOnConflictUpdate(SyncPayloads.reminderRuleFromRemote(remote));

      final merged = await rule(id);
      expect(merged.intervalDistance, 12000);
      expect(merged.distanceBaseline, 40000);
    });
  });

  test('upgrading to v4 back-fills never-done distance rules', () async {
    // A v3 database is reached through every earlier upgrade from v1, so this
    // starts at v1 and exercises the whole chain, v4 step included.
    final executor = NativeDatabase.memory(
      setup: (raw) {
        raw
          ..execute('''
            CREATE TABLE vehicles (
              id TEXT NOT NULL PRIMARY KEY, nickname TEXT NOT NULL,
              make TEXT NULL, model TEXT NULL, year INTEGER NULL,
              plate TEXT NULL, odometer INTEGER NOT NULL DEFAULT 0,
              odometer_unit TEXT NOT NULL, odometer_updated_at INTEGER NULL,
              household_id TEXT NULL, created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL, deleted_at INTEGER NULL
            )''')
          ..execute('''
            CREATE TABLE service_records (
              id TEXT NOT NULL PRIMARY KEY,
              vehicle_id TEXT NOT NULL REFERENCES vehicles (id),
              type TEXT NOT NULL, custom_type_label TEXT NULL,
              performed_at INTEGER NOT NULL, odometer INTEGER NULL,
              cost REAL NULL, currency TEXT NULL, notes TEXT NULL,
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
              deleted_at INTEGER NULL
            )''')
          ..execute('''
            CREATE TABLE reminder_rules (
              id TEXT NOT NULL PRIMARY KEY,
              vehicle_id TEXT NOT NULL REFERENCES vehicles (id),
              type TEXT NOT NULL, custom_type_label TEXT NULL,
              interval_months INTEGER NULL, interval_distance INTEGER NULL,
              last_done_at INTEGER NULL, last_done_odometer INTEGER NULL,
              is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
              deleted_at INTEGER NULL
            )''')
          // Known reading, and a car whose odometer was never entered.
          ..execute('''
            INSERT INTO vehicles (id, nickname, odometer, odometer_unit,
              odometer_updated_at, created_at, updated_at)
            VALUES ('known', 'Civic', 40000, 'km', 100, 0, 0),
                   ('unknown', 'Wagon', 0, 'km', NULL, 0, 0)''')
          ..execute('''
            INSERT INTO reminder_rules (id, vehicle_id, type,
              interval_months, interval_distance, last_done_odometer,
              created_at, updated_at)
            VALUES ('never-done', 'known', 'oilChange', NULL, 10000, NULL, 0, 7),
                   ('done', 'known', 'tireRotation', NULL, 8000, 35000, 0, 7),
                   ('timed', 'known', 'inspection', 12, NULL, NULL, 0, 7),
                   ('no-reading', 'unknown', 'oilChange', NULL, 10000, NULL,
                    0, 7)''')
          ..execute('PRAGMA user_version = 1');
      },
    );
    final upgraded = AppDatabase.forTesting(executor);
    addTearDown(upgraded.close);

    final rows = {
      for (final r in await upgraded.select(upgraded.reminderRules).get())
        r.id: r,
    };
    expect(rows['never-done']!.distanceBaseline, 40000);
    expect(rows['done']!.distanceBaseline, isNull, reason: 'has its own');
    expect(rows['timed']!.distanceBaseline, isNull);
    expect(rows['no-reading']!.distanceBaseline, isNull);
    expect(
      rows['never-done']!.updatedAt,
      rows['done']!.updatedAt,
      reason: 'the back-fill is not an edit',
    );
    expect(
      await upgraded.syncQueueDao.pending(),
      isEmpty,
      reason: 'every device back-fills the same value itself',
    );
  });
}
