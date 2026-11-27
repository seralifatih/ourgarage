import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/reminder_rule_repository.dart';
import 'package:ourgarage/data/repositories/service_record_repository.dart';
import 'package:ourgarage/data/repositories/vehicle_repository.dart';

void main() {
  late AppDatabase db;
  late VehicleRepository vehicles;
  late ServiceRecordRepository records;
  late ReminderRuleRepository rules;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    vehicles = VehicleRepository(db.vehicleDao);
    records = ServiceRecordRepository(db.serviceRecordDao);
    rules = ReminderRuleRepository(db.reminderRuleDao);
  });

  tearDown(() async {
    await db.close();
  });

  group('softDeleteVehicle', () {
    test(
      'cascades the tombstone to service records and reminder rules',
      () async {
        final vehicleId = await vehicles.createVehicle(
          nickname: 'Blue Civic',
          odometerUnit: 'km',
        );

        final recordId = await records.createRecord(
          vehicleId: vehicleId,
          performedAt: DateTime(2026, 1, 10),
          type: ServiceType.oilChange,
        );
        final ruleId = await rules.createRule(
          vehicleId: vehicleId,
          type: ServiceType.oilChange,
          intervalMonths: 6,
        );

        // Everything is visible before the delete.
        expect(await vehicles.getVehicle(vehicleId), isNotNull);
        expect(await records.getRecord(recordId), isNotNull);
        expect(await rules.getRule(ruleId), isNotNull);

        await vehicles.softDeleteVehicle(vehicleId);

        // The vehicle and both children drop out of the active views.
        expect(await vehicles.getVehicle(vehicleId), isNull);
        expect(await records.getRecord(recordId), isNull);
        expect(await rules.getRule(ruleId), isNull);

        // ...because they were tombstoned, not physically removed.
        final rawVehicle = await (db.select(
          db.vehicles,
        )..where((v) => v.id.equals(vehicleId))).getSingle();
        final rawRecord = await (db.select(
          db.serviceRecords,
        )..where((r) => r.id.equals(recordId))).getSingle();
        final rawRule = await (db.select(
          db.reminderRules,
        )..where((r) => r.id.equals(ruleId))).getSingle();

        expect(rawVehicle.deletedAt, isNotNull);
        expect(rawRecord.deletedAt, isNotNull);
        expect(rawRule.deletedAt, isNotNull);
      },
    );

    test('leaves other vehicles and their children untouched', () async {
      final doomedId = await vehicles.createVehicle(
        nickname: 'Old Truck',
        odometerUnit: 'km',
      );
      final keeperId = await vehicles.createVehicle(
        nickname: 'Blue Civic',
        odometerUnit: 'km',
      );

      final doomedRecord = await records.createRecord(
        vehicleId: doomedId,
        performedAt: DateTime(2026, 1, 10),
        type: ServiceType.brakes,
      );
      final keeperRecord = await records.createRecord(
        vehicleId: keeperId,
        performedAt: DateTime(2026, 1, 11),
        type: ServiceType.brakes,
      );
      final keeperRule = await rules.createRule(
        vehicleId: keeperId,
        type: ServiceType.inspection,
        intervalMonths: 12,
      );

      await vehicles.softDeleteVehicle(doomedId);

      expect(await records.getRecord(doomedRecord), isNull);
      expect(await vehicles.getVehicle(keeperId), isNotNull);
      expect(await records.getRecord(keeperRecord), isNotNull);
      expect(await rules.getRule(keeperRule), isNotNull);
    });

    test(
      'preserves the original tombstone on already-deleted children',
      () async {
        final vehicleId = await vehicles.createVehicle(
          nickname: 'Blue Civic',
          odometerUnit: 'km',
        );
        final recordId = await records.createRecord(
          vehicleId: vehicleId,
          performedAt: DateTime(2026, 1, 10),
          type: ServiceType.airFilter,
        );

        await records.softDeleteRecord(recordId);
        final firstTombstone = await (db.select(
          db.serviceRecords,
        )..where((r) => r.id.equals(recordId))).getSingle();

        await vehicles.softDeleteVehicle(vehicleId);
        final afterCascade = await (db.select(
          db.serviceRecords,
        )..where((r) => r.id.equals(recordId))).getSingle();

        expect(afterCascade.deletedAt, firstTombstone.deletedAt);
      },
    );

    test(
      'soft-deleted vehicles stop counting against the free-tier gate',
      () async {
        final firstId = await vehicles.createVehicle(
          nickname: 'Blue Civic',
          odometerUnit: 'km',
        );
        await vehicles.createVehicle(nickname: 'Old Truck', odometerUnit: 'km');
        expect(await vehicles.countActiveVehicles(), 2);

        await vehicles.softDeleteVehicle(firstId);

        expect(await vehicles.countActiveVehicles(), 1);
      },
    );

    test('watchAllVehicles excludes soft-deleted vehicles', () async {
      final firstId = await vehicles.createVehicle(
        nickname: 'Blue Civic',
        odometerUnit: 'km',
      );
      await vehicles.createVehicle(nickname: 'Old Truck', odometerUnit: 'km');

      await vehicles.softDeleteVehicle(firstId);

      final visible = await vehicles.watchAllVehicles().first;
      expect(visible.map((v) => v.nickname), ['Old Truck']);
    });
  });

  group('updateOdometer', () {
    test('records the reading and stamps odometerUpdatedAt', () async {
      final id = await vehicles.createVehicle(
        nickname: 'Blue Civic',
        odometerUnit: 'km',
      );
      expect((await vehicles.getVehicle(id))!.odometerUpdatedAt, isNull);

      await vehicles.updateOdometer(id, 12000);

      final updated = await vehicles.getVehicle(id);
      expect(updated!.odometer, 12000);
      expect(updated.odometerUpdatedAt, isNotNull);
    });

    group('a lower reading (a confirmed typo fix)', () {
      late String vehicleId;

      setUp(() async {
        vehicleId = await vehicles.createVehicle(
          nickname: 'Blue Civic',
          odometerUnit: 'km',
          odometer: 1285000,
        );
      });

      Future<String> rule({int? lastDone, bool isActive = true}) {
        return rules.createRule(
          vehicleId: vehicleId,
          type: ServiceType.oilChange,
          intervalDistance: 10000,
          lastDoneOdometer: lastDone,
          isActive: isActive,
        );
      }

      Future<int?> lastDone(String ruleId) async {
        final row = await (db.select(
          db.reminderRules,
        )..where((r) => r.id.equals(ruleId))).getSingle();
        return row.lastDoneOdometer;
      }

      test('clamps a rule that counted from the typo', () async {
        final stranded = await rule(lastDone: 1285000);

        await vehicles.updateOdometer(vehicleId, 128500);

        expect(await lastDone(stranded), 128500);
      });

      test('leaves rules at or below the corrected reading alone', () async {
        final below = await rule(lastDone: 120000);
        final equal = await rule(lastDone: 128500);
        final none = await rule();
        final before = await (db.select(
          db.reminderRules,
        )..where((r) => r.id.equals(below))).getSingle();

        await vehicles.updateOdometer(vehicleId, 128500);

        expect(await lastDone(below), 120000);
        expect(await lastDone(equal), 128500);
        expect(await lastDone(none), isNull);
        final after = await (db.select(
          db.reminderRules,
        )..where((r) => r.id.equals(below))).getSingle();
        expect(after.updatedAt, before.updatedAt);
      });

      test('clamps inactive rules too, but not deleted ones', () async {
        final inactive = await rule(lastDone: 1285000, isActive: false);
        final deleted = await rule(lastDone: 1285000);
        await rules.softDeleteRule(deleted);

        await vehicles.updateOdometer(vehicleId, 128500);

        expect(await lastDone(inactive), 128500);
        expect(await lastDone(deleted), 1285000);
      });

      test('queues the clamped rule for household sync', () async {
        final stranded = await rule(lastDone: 1285000);
        await db.delete(db.syncQueue).go();

        await vehicles.updateOdometer(vehicleId, 128500);

        final queued = await db.select(db.syncQueue).get();
        final ruleRow = queued.singleWhere((q) => q.entityId == stranded);
        expect(ruleRow.payload, contains('"last_done_odometer":128500'));
        expect(queued.map((q) => q.entityId), contains(vehicleId));
      });

      test('leaves service history alone', () async {
        final recordId = await records.createRecord(
          vehicleId: vehicleId,
          performedAt: DateTime(2026, 1, 10),
          type: ServiceType.oilChange,
          odometer: 1285000,
        );

        await vehicles.updateOdometer(vehicleId, 128500);

        expect((await records.getRecord(recordId))!.odometer, 1285000);
      });

      test('leaves another vehicle\'s rules alone', () async {
        final otherId = await vehicles.createVehicle(
          nickname: 'Old Truck',
          odometerUnit: 'km',
          odometer: 2000000,
        );
        final other = await rules.createRule(
          vehicleId: otherId,
          type: ServiceType.oilChange,
          intervalDistance: 10000,
          lastDoneOdometer: 1500000,
        );

        await vehicles.updateOdometer(vehicleId, 128500);

        expect(await lastDone(other), 1500000);
      });
    });

    test('a higher reading never touches rules', () async {
      final vehicleId = await vehicles.createVehicle(
        nickname: 'Blue Civic',
        odometerUnit: 'km',
        odometer: 100000,
      );
      // Hand-entered ahead of the stored reading.
      final ruleId = await rules.createRule(
        vehicleId: vehicleId,
        type: ServiceType.oilChange,
        intervalDistance: 10000,
        lastDoneOdometer: 105000,
      );
      await db.delete(db.syncQueue).go();

      await vehicles.updateOdometer(vehicleId, 104000);

      expect((await rules.getRule(ruleId))!.lastDoneOdometer, 105000);
      final queued = await db.select(db.syncQueue).get();
      expect(queued.map((q) => q.entityId), [vehicleId]);
    });
  });
}
