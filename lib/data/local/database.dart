import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'daos/household_entitlement_dao.dart';
import 'daos/reminder_rule_dao.dart';
import 'daos/service_record_dao.dart';
import 'daos/sync_queue_dao.dart';
import 'daos/vehicle_dao.dart';

part 'database.g.dart';

/// Vehicles owned or tracked by the user.
///
/// [householdId] is null while a vehicle is local-only; it gets populated once
/// household sharing lands. [deletedAt] is a soft delete so that deletions can
/// be replicated during sync rather than silently vanishing.
class Vehicles extends Table {
  TextColumn get id => text()();
  TextColumn get nickname => text()();
  TextColumn get make => text().nullable()();
  TextColumn get model => text().nullable()();
  IntColumn get year => integer().nullable()();
  TextColumn get plate => text().nullable()();
  IntColumn get odometer => integer().withDefault(const Constant(0))();

  /// Either `km` or `mi`.
  TextColumn get odometerUnit => text()();
  DateTimeColumn get odometerUpdatedAt => dateTime().nullable()();
  TextColumn get householdId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A single piece of work performed on a vehicle.
///
/// [type] holds a [ServiceType] name; [customTypeLabel] carries the
/// user-supplied label when the type is `custom`.
@TableIndex(
  name: 'service_records_vehicle_performed_at',
  columns: {
    #vehicleId,
    IndexedColumn(#performedAt, orderBy: OrderingMode.desc),
  },
)
class ServiceRecords extends Table {
  TextColumn get id => text()();
  TextColumn get vehicleId =>
      text().references(Vehicles, #id, onDelete: KeyAction.restrict)();
  DateTimeColumn get performedAt => dateTime()();
  IntColumn get odometer => integer().nullable()();
  TextColumn get type => text()();
  TextColumn get customTypeLabel => text().nullable()();
  TextColumn get notes => text().nullable()();
  RealColumn get cost => real().nullable()();
  TextColumn get currency => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A recurring maintenance rule that drives reminders.
///
/// At least one of [intervalMonths] / [intervalDistance] must be non-null. That
/// invariant is enforced in the repository layer, not by the schema, so the
/// error surfaces as a domain failure rather than a raw sqlite constraint.
/// [intervalDistance] is expressed in the owning vehicle's `odometerUnit`.
@TableIndex(
  name: 'reminder_rules_vehicle_active',
  columns: {#vehicleId, #isActive},
)
class ReminderRules extends Table {
  TextColumn get id => text()();
  TextColumn get vehicleId =>
      text().references(Vehicles, #id, onDelete: KeyAction.restrict)();
  TextColumn get type => text()();
  TextColumn get customTypeLabel => text().nullable()();
  IntColumn get intervalMonths => integer().nullable()();
  IntColumn get intervalDistance => integer().nullable()();
  DateTimeColumn get lastDoneAt => dateTime().nullable()();
  IntColumn get lastDoneOdometer => integer().nullable()();

  /// The odometer the distance interval counts from until the rule is first
  /// done: the vehicle's reading when the rule was created (or got a distance
  /// interval). [lastDoneOdometer] takes over once it is set. Without this a
  /// never-completed distance rule has nothing to count from and never comes
  /// due.
  IntColumn get distanceBaseline => integer().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cached household premium entitlement — **not** a security boundary.
///
/// One person in a household pays and everyone in it gets premium. Whether
/// that is true for the current user is decided **server-side**: Supabase RLS
/// gates the data, and a RevenueCat webhook writes the household's premium
/// flag when a member purchases or lapses. Phase 5 fills this table from that
/// source.
///
/// This local copy exists purely so the UI can answer "is this user premium?"
/// synchronously, without blocking a paywall or a gated field on a network
/// round trip. It is trivially editable by anyone with access to the device's
/// sqlite file, so it must never be the only thing standing between a user and
/// a paid feature — every server-side read has to re-check entitlement
/// independently. Treat a `true` here as "show the premium UI", never as
/// "this user is authorised".
///
/// Single-row by construction: [id] is always [HouseholdEntitlements.singleton]
/// so writes upsert over one another rather than accumulating.
class HouseholdEntitlements extends Table {
  /// Always [singleton]; see the class doc.
  IntColumn get id => integer()();

  /// Whether the household this user belongs to has premium.
  BoolColumn get isPremium => boolean().withDefault(const Constant(false))();

  /// The household the flag came from. Null while the user is in no household,
  /// which is every user until Phase 5.
  TextColumn get householdId => text().nullable()();

  /// When this cache was last refreshed from the server. Null means never.
  DateTimeColumn get cachedAt => dateTime().nullable()();

  /// The only primary key value this table ever holds.
  static const int singleton = 0;

  @override
  Set<Column> get primaryKey => {id};
}

/// Local writes that still have to reach the household's cloud copy.
///
/// The queue is what makes the app usable with no network at all. A service
/// record gets logged in a garage or a parking lot, where signal is worst, so
/// the write lands in sqlite and a row lands here; the two happen in the same
/// transaction, which is the only way to guarantee no change is silently lost.
///
/// Coalesced per entity by the unique index below: ten edits to one vehicle
/// before the next sync leave one row carrying the newest snapshot, not ten.
/// [payload] is that snapshot, already in the remote column shape.
@TableIndex(
  name: 'sync_queue_entity',
  columns: {#entityType, #entityId},
  unique: true,
)
class SyncQueue extends Table {
  TextColumn get id => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();

  /// `upsert` or `delete`. Both push as an upsert — a delete is a soft delete
  /// carrying `deleted_at`, so it travels as an ordinary row change and cannot
  /// be resurrected by a peer that never heard about it.
  TextColumn get operation => text()();

  /// The row when it was queued, JSON-encoded. Sync sends the row as it is at
  /// push time instead; see `SyncService`.
  TextColumn get payload => text()();

  DateTimeColumn get createdAt => dateTime()();

  /// Failed push attempts, for backoff and for spotting a poisoned row.
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Single-row bookkeeping for the pull side.
///
/// No longer read or written: pulls fetch the whole household (see
/// `SyncService`). Kept so dropping it doesn't need a schema migration.
class SyncStates extends Table {
  IntColumn get id => integer()();

  /// High-water mark: rows changed remotely after this have not been seen.
  /// Null means nothing has ever been pulled.
  DateTimeColumn get lastPulledAt => dateTime().nullable()();

  static const int singleton = 0;

  @override
  Set<Column> get primaryKey => {id};
}

/// Odometer readings this device has seen, kept to estimate how far each car
/// goes in a day.
///
/// Device-local and never synced: each phone records what it learns, from
/// readings typed in here, services logged with a reading, and readings that
/// arrive from household members. No foreign key, so nothing that removes a
/// vehicle has to know about this table; a stray row only feeds an estimate
/// for a car that no longer exists.
@TableIndex(
  name: 'odometer_readings_vehicle_read_at',
  columns: {#vehicleId, #readAt},
)
class OdometerReadings extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get vehicleId => text()();
  IntColumn get odometer => integer()();
  DateTimeColumn get readAt => dateTime()();

  // The same reading reaches a phone more than once (typed, then echoed
  // back by a sync), so it is stored once.
  @override
  List<Set<Column>> get uniqueKeys => [
    {vehicleId, odometer, readAt},
  ];
}

@DriftDatabase(
  tables: [
    Vehicles,
    ServiceRecords,
    ReminderRules,
    HouseholdEntitlements,
    SyncQueue,
    SyncStates,
    OdometerReadings,
  ],
  daos: [
    VehicleDao,
    ServiceRecordDao,
    ReminderRuleDao,
    HouseholdEntitlementDao,
    SyncQueueDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'ourgarage'));

  /// Visible for testing — lets tests supply an in-memory executor.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      // v2 added the household entitlement cache. Existing installs have every
      // other table already, so only the new one is created — `createAll`
      // would throw on the tables that are already there.
      if (from < 2) {
        await m.createTable(householdEntitlements);
      }
      if (from < 3) {
        // v3 added two-way sync. Existing rows are not back-filled into the
        // queue: an install upgrading to sync has never been in a household,
        // so there is nothing to push until it joins one — at which point the
        // one-time migration uploads everything in bulk.
        await m.createTable(syncQueue);
        await m.createTable(syncStates);
        await m.createIndex(syncQueueEntity);
      }
      if (from < 4) {
        // v4 added the distance baseline. Distance rules that were never done
        // had nothing to count from; they start from today's reading. That
        // is later than the truth, so they come due a little late rather
        // than never. updated_at is left alone and nothing is queued: each
        // device back-fills from its own synced odometer when it upgrades,
        // so two phones updating weeks apart can start from slightly
        // different readings until the next edit to the rule wins on both.
        // Pushing instead would make every upgrade look like a fresh edit
        // and overwrite each other's copies. A vehicle whose
        // odometer was never entered reads 0, which is not a reading: those
        // rules stay without one until the first real reading sets it (see
        // VehicleDao.updateOdometer).
        await m.addColumn(reminderRules, reminderRules.distanceBaseline);
        await customStatement('''
          UPDATE reminder_rules
          SET distance_baseline = (
            SELECT odometer FROM vehicles
            WHERE vehicles.id = vehicle_id
              AND vehicles.odometer_updated_at IS NOT NULL
          )
          WHERE interval_distance IS NOT NULL
            AND last_done_odometer IS NULL
            AND distance_baseline IS NULL
        ''');
      }
      if (from < 5) {
        // v5 added the reading history. It starts from what is already here:
        // every service logged with a reading, and each car's current
        // reading. Deleted services are skipped; their readings may have
        // been typos.
        await m.createTable(odometerReadings);
        await m.createIndex(odometerReadingsVehicleReadAt);
        await customStatement('''
          INSERT OR IGNORE INTO odometer_readings (vehicle_id, odometer, read_at)
          SELECT vehicle_id, odometer, performed_at FROM service_records
          WHERE odometer IS NOT NULL AND deleted_at IS NULL
        ''');
        await customStatement('''
          INSERT OR IGNORE INTO odometer_readings (vehicle_id, odometer, read_at)
          SELECT id, odometer, odometer_updated_at FROM vehicles
          WHERE odometer_updated_at IS NOT NULL AND deleted_at IS NULL
        ''');
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
