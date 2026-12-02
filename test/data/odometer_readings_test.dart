import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/sync/sync_service.dart';

import '../support/fake_remote_garage.dart';

/// The device-local reading history the mileage estimate works from.
void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 2, 12);
  final longAgo = DateTime(2025, 1, 1);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: 'v1',
        nickname: 'Civic',
        odometerUnit: 'km',
        odometer: const Value(40000),
        householdId: const Value('household-1'),
        createdAt: now,
        updatedAt: now,
      ),
    );
  });

  tearDown(() => db.close());

  Future<List<(int, DateTime)>> readings() async => [
    for (final r in await db.vehicleDao.readingsSince('v1', longAgo))
      (r.odometer, r.readAt),
  ];

  test('a reading typed in is recorded', () async {
    await db.vehicleDao.updateOdometer('v1', 41000, now);

    expect(await readings(), [(41000, now)]);
  });

  test('a service with a reading is recorded at its own date', () async {
    final performed = DateTime(2026, 6, 1);
    await db.serviceRecordDao.insertRecordAndSyncOdometer(
      ServiceRecordsCompanion.insert(
        id: 'r1',
        vehicleId: 'v1',
        performedAt: performed,
        type: ServiceType.oilChange.name,
        odometer: const Value(35000),
        createdAt: now,
        updatedAt: now,
      ),
      vehicleId: 'v1',
      odometer: 35000,
      now: now,
    );

    // Lower than today's reading, so the vehicle keeps 40,000; still history.
    expect(await readings(), [(35000, performed)]);
  });

  test('a car added with a reading starts its history', () async {
    await db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: 'v2',
        nickname: 'Wagon',
        odometerUnit: 'km',
        odometer: const Value(12000),
        odometerUpdatedAt: Value(now),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final rows = await db.vehicleDao.readingsSince('v2', longAgo);
    expect(rows.map((r) => r.odometer), [12000]);
  });

  group('a service record\'s reading follows the record', () {
    final performed = DateTime(2026, 6, 1);

    setUp(() async {
      await db.serviceRecordDao.insertRecordAndSyncOdometer(
        ServiceRecordsCompanion.insert(
          id: 'r1',
          vehicleId: 'v1',
          performedAt: performed,
          type: ServiceType.oilChange.name,
          odometer: const Value(3500),
          createdAt: now,
          updatedAt: now,
        ),
        vehicleId: 'v1',
        odometer: 3500,
        now: now,
      );
    });

    test('a corrected reading replaces the typo', () async {
      await db.serviceRecordDao.updateRecord(
        'r1',
        ServiceRecordsCompanion(
          odometer: const Value(35000),
          updatedAt: Value(now),
        ),
      );

      expect(await readings(), [(35000, performed)]);
    });

    test('deleting the record takes it out, undo puts it back', () async {
      await db.serviceRecordDao.softDeleteRecord('r1', now);
      expect(await readings(), isEmpty);

      await db.serviceRecordDao.restoreRecord('r1', now);
      expect(await readings(), [(3500, performed)]);
    });

    test('an edit that leaves the reading alone keeps it', () async {
      await db.serviceRecordDao.updateRecord(
        'r1',
        ServiceRecordsCompanion(
          notes: const Value('synthetic'),
          updatedAt: Value(now),
        ),
      );

      expect(await readings(), [(3500, performed)]);
    });
  });

  test('the same reading is stored once', () async {
    await db.vehicleDao.recordReading('v1', 41000, now);
    await db.vehicleDao.recordReading('v1', 41000, now);

    expect(await readings(), hasLength(1));
  });

  test('readings from household members are recorded when pulled', () async {
    final remote = FakeRemoteGarage();
    final sync = SyncService(db: db, remote: remote);
    addTearDown(sync.dispose);
    final readAt = DateTime.utc(2026, 11, 20);
    final performed = DateTime.utc(2026, 10, 1);

    remote
      ..seedRemote('vehicle', {
        'id': 'v1',
        'household_id': 'household-1',
        'nickname': 'Civic',
        'make': null,
        'model': null,
        'year': null,
        'plate': null,
        'odometer': 42500,
        'odometer_unit': 'km',
        'odometer_updated_at': readAt.toIso8601String(),
        'created_at': now.toUtc().toIso8601String(),
        'updated_at': now
            .add(const Duration(days: 1))
            .toUtc()
            .toIso8601String(),
        'deleted_at': null,
      })
      ..seedRemote('serviceRecord', {
        'id': 'peer-record',
        'vehicle_id': 'v1',
        'performed_at': performed.toIso8601String(),
        'odometer': 41200,
        'type': 'oilChange',
        'custom_type_label': null,
        'notes': null,
        'cost': null,
        'currency': null,
        'created_at': performed.toIso8601String(),
        'updated_at': performed.toIso8601String(),
        'deleted_at': null,
      });

    await sync.sync(householdId: 'household-1');

    final pulled = await readings();
    expect(
      pulled.map((r) => (r.$1, r.$2.toUtc())),
      containsAll([(41200, performed), (42500, readAt)]),
    );
  });

  test('upgrading to v5 starts the history from what is there', () async {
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
          ..execute('''
            INSERT INTO vehicles (id, nickname, odometer, odometer_unit,
              odometer_updated_at, created_at, updated_at)
            VALUES ('known', 'Civic', 43000, 'km', 300, 0, 0),
                   ('unknown', 'Wagon', 0, 'km', NULL, 0, 0)''')
          ..execute('''
            INSERT INTO service_records (id, vehicle_id, type, performed_at,
              odometer, created_at, updated_at, deleted_at)
            VALUES ('kept', 'known', 'oilChange', 100, 40000, 0, 0, NULL),
                   ('no-reading', 'known', 'wash', 150, NULL, 0, 0, NULL),
                   ('deleted', 'known', 'oilChange', 200, 99999, 0, 0, 250)''')
          ..execute('PRAGMA user_version = 1');
      },
    );
    final upgraded = AppDatabase.forTesting(executor);
    addTearDown(upgraded.close);

    final rows = await upgraded.select(upgraded.odometerReadings).get();
    expect(
      {for (final r in rows) (r.vehicleId, r.odometer)},
      {('known', 40000), ('known', 43000)},
    );
  });
}
