import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/sync/outbox_sync_trigger.dart';

const _debounce = Duration(milliseconds: 250);

/// Long enough for a debounce window to run out, plus slack.
Future<void> _afterDebounce() =>
    Future<void>.delayed(_debounce * 2 + const Duration(milliseconds: 100));

void main() {
  late StreamController<void> enqueued;
  late List<String> synced;
  String? householdId;
  late OutboxSyncTrigger trigger;

  setUp(() {
    enqueued = StreamController<void>.broadcast();
    synced = [];
    householdId = 'household-1';
    trigger = OutboxSyncTrigger(
      enqueued: enqueued.stream,
      householdId: () async => householdId,
      sync: (id) async => synced.add(id),
      debounce: _debounce,
    )..start();
  });

  tearDown(() async {
    await trigger.dispose();
    await enqueued.close();
  });

  test('syncs once the outbox has been quiet for the debounce', () async {
    enqueued.add(null);
    await Future<void>.delayed(_debounce ~/ 2);
    expect(synced, isEmpty, reason: 'still inside the window');

    await _afterDebounce();
    expect(synced, ['household-1']);
  });

  test('a burst of changes costs one sync', () async {
    for (var i = 0; i < 5; i++) {
      enqueued.add(null);
      await Future<void>.delayed(_debounce ~/ 3);
    }
    await _afterDebounce();

    expect(synced, hasLength(1));
  });

  test('does nothing for a device that shares nothing', () async {
    householdId = null;
    enqueued.add(null);
    await _afterDebounce();

    expect(synced, isEmpty);
  });

  test('a failing household lookup is swallowed', () async {
    final failing = OutboxSyncTrigger(
      enqueued: enqueued.stream,
      householdId: () async => throw StateError('offline'),
      sync: (id) async => synced.add(id),
      debounce: _debounce,
    )..start();
    addTearDown(failing.dispose);

    enqueued.add(null);
    await _afterDebounce();

    expect(synced, ['household-1'], reason: 'only the healthy trigger ran');
  });

  test('dispose cancels a pending sync', () async {
    enqueued.add(null);
    await trigger.dispose();
    await _afterDebounce();

    expect(synced, isEmpty);
  });

  group('with the real outbox', () {
    late AppDatabase db;
    late OutboxSyncTrigger dbTrigger;
    late List<String> dbSynced;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      dbSynced = [];
      dbTrigger = OutboxSyncTrigger(
        enqueued: db.syncQueueDao.watchEnqueued(),
        householdId: () async => 'household-1',
        sync: (id) async => dbSynced.add(id),
        debounce: _debounce,
      )..start();
    });

    tearDown(() async {
      await dbTrigger.dispose();
      await db.close();
    });

    test('writing a vehicle and a reminder rule triggers a sync', () async {
      final now = DateTime.utc(2026, 6, 1);
      await db.vehicleDao.insertVehicle(
        VehiclesCompanion.insert(
          id: 'v1',
          nickname: 'Civic',
          odometerUnit: 'km',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.reminderRuleDao.insertRule(
        ReminderRulesCompanion.insert(
          id: 'r1',
          vehicleId: 'v1',
          type: ServiceType.oilChange.name,
          intervalMonths: const Value(6),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _afterDebounce();

      expect(dbSynced, hasLength(1));
    });

    test('draining the outbox does not trigger another sync', () async {
      final now = DateTime.utc(2026, 6, 1);
      await db.vehicleDao.insertVehicle(
        VehiclesCompanion.insert(
          id: 'v1',
          nickname: 'Civic',
          odometerUnit: 'km',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _afterDebounce();
      dbSynced.clear();

      for (final item in await db.syncQueueDao.pending()) {
        await db.syncQueueDao.recordAttempt(item.id);
        await db.syncQueueDao.remove(item.id);
      }
      await _afterDebounce();

      expect(dbSynced, isEmpty);
    });
  });
}
