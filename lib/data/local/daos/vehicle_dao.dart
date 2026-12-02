import 'package:drift/drift.dart';

import '../../sync/sync_payloads.dart';
import '../database.dart';
import '../sync_enqueue.dart';

part 'vehicle_dao.g.dart';

@DriftAccessor(
  tables: [Vehicles, ServiceRecords, ReminderRules, OdometerReadings],
)
class VehicleDao extends DatabaseAccessor<AppDatabase> with _$VehicleDaoMixin {
  VehicleDao(super.db);

  /// Live list of vehicles that have not been soft-deleted, oldest first.
  Stream<List<Vehicle>> watchAllVehicles() {
    return (select(vehicles)
          ..where((v) => v.deletedAt.isNull())
          ..orderBy([(v) => OrderingTerm.asc(v.createdAt)]))
        .watch();
  }

  /// Live view of a single vehicle. Emits null once the vehicle is gone or
  /// soft-deleted.
  Stream<Vehicle?> watchVehicle(String id) {
    return (select(vehicles)
          ..where((v) => v.id.equals(id) & v.deletedAt.isNull()))
        .watchSingleOrNull();
  }

  Future<Vehicle?> getVehicle(String id) {
    return (select(
      vehicles,
    )..where((v) => v.id.equals(id) & v.deletedAt.isNull())).getSingleOrNull();
  }

  /// Every live vehicle, oldest first. The migration's read side.
  Future<List<Vehicle>> getAllVehicles() {
    return (select(vehicles)
          ..where((v) => v.deletedAt.isNull())
          ..orderBy([(v) => OrderingTerm.asc(v.createdAt)]))
        .get();
  }

  /// Stamps [householdId] onto the given vehicles, marking them as synced.
  ///
  /// Deliberately does not touch `updatedAt`: this is a sync bookkeeping write,
  /// not a user edit, and bumping the timestamp would make every vehicle look
  /// freshly modified to whatever reconciles changes later.
  Future<int> assignHousehold(List<String> ids, String householdId) {
    if (ids.isEmpty) return Future.value(0);

    return (update(vehicles)..where((v) => v.id.isIn(ids))).write(
      VehiclesCompanion(householdId: Value(householdId)),
    );
  }

  /// Clears the household from every vehicle, returning them to local-only.
  ///
  /// Used after account deletion. Like [assignHousehold], a bookkeeping write:
  /// no `updatedAt` bump and nothing enqueued for sync, since there is no
  /// longer a server to sync with.
  Future<int> detachAllFromHousehold() {
    return (update(vehicles)..where((v) => v.householdId.isNotNull())).write(
      const VehiclesCompanion(householdId: Value(null)),
    );
  }

  /// The household this device is in, or null for a local-only garage.
  ///
  /// Read from local data so it works offline. The entitlement cache names the
  /// household after any successful sync; until then a shared vehicle does.
  /// Leaving the household clears both (`forgetHouseholdLocally`).
  Future<String?> localHouseholdId() async {
    final cached = await attachedDatabase.householdEntitlementDao.getCached();
    if (cached?.householdId != null) return cached!.householdId;

    final shared =
        await (select(vehicles)
              ..where((v) => v.householdId.isNotNull())
              ..limit(1))
            .getSingleOrNull();
    return shared?.householdId;
  }

  Future<void> insertVehicle(VehiclesCompanion vehicle) {
    // Write and queue entry share a transaction: a change that lands locally
    // without a queue row would never sync, and nothing would ever notice.
    return transaction(() async {
      await into(vehicles).insert(vehicle);
      await attachedDatabase.enqueueVehicle(
        vehicle.id.value,
        SyncOperation.upsert,
        vehicle.updatedAt.value,
      );
      // A starting reading is the first point of the history.
      final readAt = vehicle.odometerUpdatedAt.present
          ? vehicle.odometerUpdatedAt.value
          : null;
      if (readAt != null && vehicle.odometer.present) {
        await recordReading(vehicle.id.value, vehicle.odometer.value, readAt);
      }
    });
  }

  /// Applies [changes] to the vehicle with [id]. Returns whether a row matched.
  Future<bool> updateVehicle(String id, VehiclesCompanion changes) {
    return transaction(() async {
      final updated = await (update(
        vehicles,
      )..where((v) => v.id.equals(id) & v.deletedAt.isNull())).write(changes);
      if (updated == 0) return false;

      await attachedDatabase.enqueueVehicle(
        id,
        SyncOperation.upsert,
        changes.updatedAt.present ? changes.updatedAt.value : DateTime.now(),
      );
      return true;
    });
  }

  /// Records an odometer reading of [value] at [now].
  ///
  /// A reading below the stored one is a confirmed typo fix (the UI asks
  /// first). Odometers only go up, so any live rule whose last-done reading
  /// sits above the corrected value was based on the typo, typically a
  /// service logged with the mistyped reading pre-filled. It is clamped to the
  /// corrected reading; otherwise its distance interval would count from a
  /// number the car hasn't reached and never come due. Inactive rules are
  /// included so they are right when switched back on. Service records are
  /// history and are left alone. A reading at or above the stored one never
  /// touches rules, except to give a distance rule that has nothing to count
  /// from (created before the car's first reading) this one as its start.
  /// The same clamp applies to a distance baseline above the corrected value.
  Future<bool> updateOdometer(String id, int value, DateTime now) {
    return transaction(() async {
      final existing = await getVehicle(id);
      if (existing == null) return false;

      await (update(vehicles)..where((v) => v.id.equals(id))).write(
        VehiclesCompanion(
          odometer: Value(value),
          odometerUpdatedAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      await attachedDatabase.enqueueVehicle(id, SyncOperation.upsert, now);
      await anchorDistanceRules(id, value, now);
      await recordReading(id, value, now);

      if (value >= existing.odometer) return true;

      final stranded =
          await (select(reminderRules)..where(
                (r) =>
                    r.vehicleId.equals(id) &
                    r.deletedAt.isNull() &
                    (r.lastDoneOdometer.isBiggerThanValue(value) |
                        r.distanceBaseline.isBiggerThanValue(value)),
              ))
              .get();
      for (final rule in stranded) {
        await (update(reminderRules)..where((r) => r.id.equals(rule.id))).write(
          ReminderRulesCompanion(
            lastDoneOdometer: (rule.lastDoneOdometer ?? 0) > value
                ? Value(value)
                : const Value.absent(),
            distanceBaseline: (rule.distanceBaseline ?? 0) > value
                ? Value(value)
                : const Value.absent(),
            updatedAt: Value(now),
          ),
        );
        // Same transaction as the vehicle, so peers get both or neither.
        await attachedDatabase.enqueueReminderRule(
          rule.id,
          SyncOperation.upsert,
          now,
        );
      }
      return true;
    });
  }

  /// Remembers that [vehicleId] read [odometer] at [at], once.
  Future<void> recordReading(String vehicleId, int odometer, DateTime at) {
    return into(odometerReadings).insert(
      OdometerReadingsCompanion.insert(
        vehicleId: vehicleId,
        odometer: odometer,
        readAt: at,
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Forgets the reading [recordReading] stored for these values, when the
  /// service it came from is deleted or its reading or date is corrected.
  Future<void> forgetReading(String vehicleId, int odometer, DateTime at) {
    return (delete(odometerReadings)..where(
          (r) =>
              r.vehicleId.equals(vehicleId) &
              r.odometer.equals(odometer) &
              r.readAt.equals(at),
        ))
        .go();
  }

  /// [vehicleId]'s readings taken at or after [since], oldest first.
  Future<List<OdometerReading>> readingsSince(
    String vehicleId,
    DateTime since,
  ) {
    return (select(odometerReadings)
          ..where(
            (r) =>
                r.vehicleId.equals(vehicleId) &
                r.readAt.isBiggerOrEqualValue(since),
          )
          ..orderBy([
            (r) => OrderingTerm.asc(r.readAt),
            (r) => OrderingTerm.asc(r.id),
          ]))
        .get();
  }

  /// Gives [vehicleId]'s distance rules that have nothing to count from
  /// (created before the car's first reading) [reading] as their start.
  ///
  /// Every path that records a reading calls this, inside its own
  /// transaction: typing one in, and logging a service with a higher one.
  Future<void> anchorDistanceRules(
    String vehicleId,
    int reading,
    DateTime now,
  ) async {
    final unanchored =
        await (select(reminderRules)..where(
              (r) =>
                  r.vehicleId.equals(vehicleId) &
                  r.deletedAt.isNull() &
                  r.intervalDistance.isNotNull() &
                  r.lastDoneOdometer.isNull() &
                  r.distanceBaseline.isNull(),
            ))
            .get();
    for (final rule in unanchored) {
      await (update(reminderRules)..where((r) => r.id.equals(rule.id))).write(
        ReminderRulesCompanion(
          distanceBaseline: Value(reading),
          updatedAt: Value(now),
        ),
      );
      await attachedDatabase.enqueueReminderRule(
        rule.id,
        SyncOperation.upsert,
        now,
      );
    }
  }

  /// Number of vehicles that count against the free-tier limit.
  Future<int> countActiveVehicles() async {
    final count = vehicles.id.count();
    final query = selectOnly(vehicles)
      ..addColumns([count])
      ..where(vehicles.deletedAt.isNull());
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Soft-deletes the vehicle and cascades the tombstone to everything hanging
  /// off it, so that child rows are not left dangling for the sync layer.
  ///
  /// Runs in a single transaction: either the whole subtree is tombstoned or
  /// none of it is. Children already carrying a [deletedAt] keep their original
  /// timestamp — retaining the earlier tombstone preserves when the deletion
  /// actually happened.
  Future<void> softDeleteVehicle(String id, DateTime deletedAt) {
    return transaction(() async {
      await (update(
        vehicles,
      )..where((v) => v.id.equals(id) & v.deletedAt.isNull())).write(
        VehiclesCompanion(
          deletedAt: Value(deletedAt),
          updatedAt: Value(deletedAt),
        ),
      );

      await (update(
        serviceRecords,
      )..where((r) => r.vehicleId.equals(id) & r.deletedAt.isNull())).write(
        ServiceRecordsCompanion(
          deletedAt: Value(deletedAt),
          updatedAt: Value(deletedAt),
        ),
      );

      await (update(
        reminderRules,
      )..where((r) => r.vehicleId.equals(id) & r.deletedAt.isNull())).write(
        ReminderRulesCompanion(
          deletedAt: Value(deletedAt),
          updatedAt: Value(deletedAt),
        ),
      );

      // The tombstone has to propagate to every row it touched, not just the
      // vehicle: a peer that only heard about the vehicle would keep showing
      // its history.
      await attachedDatabase.enqueueVehicle(
        id,
        SyncOperation.delete,
        deletedAt,
      );
      await attachedDatabase.enqueueChildrenOf(id, deletedAt);
    });
  }
}
