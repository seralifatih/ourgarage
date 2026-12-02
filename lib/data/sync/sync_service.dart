import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/network_error.dart';
import '../../services/remote_garage.dart';
import '../local/database.dart';
import 'sync_payloads.dart';

/// What the sync indicator shows. Never blocks anything.
enum SyncStatus {
  /// Nothing pending, nothing running.
  idle,

  /// Pushing or pulling right now.
  syncing,

  /// Changes are queued but could not be sent — almost always no network.
  pendingOffline,
}

/// Two-way sync between the local Drift database and the household's cloud
/// copy.
///
/// The local database is the read path for the entire UI and stays that way.
/// Nothing here is ever awaited by a screen: a service record gets logged in a
/// garage or a parking lot, where signal is worst, and an app that blocks on
/// connectivity in that moment has failed at the one job it had.
///
/// **Pull** fetches the household's rows and merges them. It fetches all of
/// them every time rather than "changed since my last pull": `updated_at` is
/// the editing device's clock, so an edit made offline, or a garage uploaded
/// on joining, reaches the server with a timestamp other devices' cursors have
/// already passed, and would never be seen. A household's data is small.
///
/// **Push** drains the outbox, after the pull, so a row that went stale in the
/// queue can't overwrite a newer edit from someone else. A queue row only says
/// *which* row changed; what is sent is that row as it is now. The snapshot in
/// the queue may predate the household (no `household_id`, which the server
/// rejects) or the pull. Rows of vehicles that aren't in the household are
/// never sent: sharing one later uploads its current state in full. A failure
/// leaves the row queued for the next run and doesn't hold up the others.
///
/// **Conflicts resolve last-write-wins on `updatedAt`, per row.** This is a
/// maintenance log, not collaborative text: two people almost never touch the
/// same record, and when they do, the later edit being the survivor is what a
/// reasonable person expects. Anything stronger — CRDTs, operational
/// transforms, merge UI — costs far more than the problem is worth here.
///
/// Two consequences worth stating, because they are easy to get wrong:
///  * A pulled row is only applied if it is **strictly newer** than the local
///    one. A device with an unpushed local edit therefore keeps it rather than
///    having it silently reverted by an older remote copy.
///  * Deletes travel as ordinary rows carrying `deletedAt`, so a delete on one
///    device is not resurrected by a stale push from another — the resurrection
///    would have to carry a newer `updatedAt`, which by definition means the
///    user really did edit it afterwards.
class SyncService {
  SyncService({
    required AppDatabase db,
    required RemoteGarage remote,
    Future<void> Function()? onRemoteChanges,
  }) : _db = db,
       _remote = remote,
       _onRemoteChanges = onRemoteChanges;

  final AppDatabase _db;
  final RemoteGarage _remote;

  /// Called after a pull that changed something notifications are planned
  /// from: a reminder rule, or a vehicle's odometer, name or deletion.
  ///
  /// Notifications are scheduled on each device from its own database, so a
  /// rule another member added only gets a notification here once something
  /// re-plans after it lands. A failure is logged, never thrown: the pulled
  /// rows are already committed, and the next launch re-plans anyway.
  final Future<void> Function()? _onRemoteChanges;

  final _statusController = StreamController<SyncStatus>.broadcast();

  SyncStatus _status = SyncStatus.idle;
  SyncStatus get status => _status;

  /// Sync state for the indicator. Replays the current value to new listeners.
  Stream<SyncStatus> get statusStream async* {
    yield _status;
    yield* _statusController.stream;
  }

  /// The run in progress, if any. Resume and post-write can easily fire
  /// together, and two runs draining the same queue would double-push.
  Future<bool>? _inFlight;

  /// The one run queued behind [_inFlight], shared by every caller that asked
  /// while it was going.
  Future<bool>? _queued;
  String? _queuedHouseholdId;

  void _setStatus(SyncStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_statusController.isClosed) _statusController.add(status);
  }

  /// Pulls, then pushes the outbox. Safe to call at any time from anywhere.
  ///
  /// Only one run happens at a time. A call that arrives mid-run waits for a
  /// fresh run after it rather than being dropped: the running one may have
  /// read the outbox before the caller's change landed in it. Every call that
  /// arrives during the same run shares that single follow-up.
  ///
  /// Never throws: sync failing is an ordinary condition, not an error the
  /// caller has to handle. Failures leave work queued and update [status].
  /// Returns whether everything got through.
  Future<bool> sync({required String householdId}) {
    final inFlight = _inFlight;
    if (inFlight == null) return _start(householdId);

    _queuedHouseholdId = householdId;
    return _queued ??= () async {
      try {
        await inFlight;
      } on Object {
        // That run's own caller hears about it; this one still gets a run.
      }
      _queued = null;
      // Through sync() rather than _start(): something else may have started
      // a run in the gap, and this must queue behind it, not run alongside.
      return sync(householdId: _queuedHouseholdId!);
    }();
  }

  Future<bool> _start(String householdId) async {
    final run = _run(householdId);
    _inFlight = run;
    try {
      return await run;
    } finally {
      if (identical(_inFlight, run)) _inFlight = null;
    }
  }

  Future<bool> _run(String householdId) async {
    _setStatus(SyncStatus.syncing);

    _MergeResult? merge;
    try {
      final rows = await _fetch(householdId);
      // Without the household's rows there is no telling whether a queued one
      // has gone stale, so nothing is sent until the next run.
      merge = rows == null ? null : await _merge(rows);
      final merged = merge != null && merge.allMerged;
      final pushed = rows != null && await _push(householdId);
      await refreshHouseholdPremium(householdId);

      final pending = await _db.syncQueueDao.pending(limit: 1);
      _setStatus(pending.isEmpty ? SyncStatus.idle : SyncStatus.pendingOffline);
      return pushed && merged;
    } on Object catch (error) {
      // A local database failure: keep the promise of never throwing, and
      // don't leave the indicator spinning.
      debugPrint('Sync failed: $error');
      _setStatus(SyncStatus.pendingOffline);
      return false;
    } finally {
      // Even after a later failure, whatever merged is committed and needs
      // planning from. Awaited callers (joining a household) wait for this
      // too, which is what puts the household's reminders on the phone.
      if (merge != null && merge.affectsNotifications) {
        await _notifyRemoteChanges();
      }
    }
  }

  Future<void> _notifyRemoteChanges() async {
    final hook = _onRemoteChanges;
    if (hook == null) return;
    try {
      await hook();
    } on Object catch (error) {
      debugPrint('Re-planning after sync failed: $error');
    }
  }

  /// Caches whether the household has premium, so every member — not only
  /// the one who paid — gets premium UI. The cache only decides what to draw;
  /// the server re-checks anything that matters. A failed read keeps the
  /// previous value rather than flipping premium off on a bad connection.
  Future<void> refreshHouseholdPremium(String householdId) async {
    try {
      final isPremium = await _remote.fetchHouseholdPremium(householdId);
      await _db.householdEntitlementDao.cacheEntitlement(
        isPremium: isPremium,
        householdId: householdId,
      );
    } on Object catch (error) {
      debugPrint('Household premium refresh failed: $error');
    }
  }

  /// Drains the outbox.
  Future<bool> _push(String householdId) async {
    var allSent = true;

    for (final item in await _db.syncQueueDao.pending()) {
      final entity = SyncEntity.fromName(item.entityType);

      try {
        final payload = await _currentPayload(
          entity,
          item.entityId,
          householdId,
        );
        if (payload != null) {
          switch (entity) {
            case SyncEntity.vehicle:
              await _remote.upsertVehicles([payload]);
            case SyncEntity.serviceRecord:
              await _remote.upsertServiceRecords([payload]);
            case SyncEntity.reminderRule:
              await _remote.upsertReminderRules([payload]);
          }
        }
        await _db.syncQueueDao.remove(item.id);
      } on Object catch (error) {
        // Left queued: the next run tries again, and `attempts` makes a row
        // the server keeps rejecting visible.
        await _db.syncQueueDao.recordAttempt(item.id);
        debugPrint(
          'Sync push failed for ${item.entityType} ${item.entityId}: '
          '$error',
        );
        // No connection: the rest would fail the same way. Anything else is
        // about this row, and must not hold up the ones behind it.
        if (isNetworkError(error)) return false;
        allSent = false;
      }
    }

    return allSent;
  }

  /// The row to send for a queued change, as it is now, tombstones included.
  ///
  /// Null when there is nothing to send: the row is gone, or its vehicle isn't
  /// in [householdId] (a car kept on this device only).
  Future<Map<String, dynamic>?> _currentPayload(
    SyncEntity entity,
    String id,
    String householdId,
  ) async {
    Future<Vehicle?> vehicle(String id) => (_db.select(
      _db.vehicles,
    )..where((v) => v.id.equals(id))).getSingleOrNull();

    Future<bool> isShared(String vehicleId) async =>
        (await vehicle(vehicleId))?.householdId == householdId;

    switch (entity) {
      case SyncEntity.vehicle:
        final row = await vehicle(id);
        if (row == null || row.householdId != householdId) return null;
        return SyncPayloads.vehicleToRemote(row);
      case SyncEntity.serviceRecord:
        final row = await (_db.select(
          _db.serviceRecords,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        if (row == null || !await isShared(row.vehicleId)) return null;
        return SyncPayloads.serviceRecordToRemote(row);
      case SyncEntity.reminderRule:
        final row = await (_db.select(
          _db.reminderRules,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        if (row == null || !await isShared(row.vehicleId)) return null;
        return SyncPayloads.reminderRuleToRemote(row);
    }
  }

  /// The household's rows, or null if they couldn't be fetched.
  Future<List<Map<String, dynamic>>?> _fetch(String householdId) async {
    try {
      return await _remote.fetchHousehold(householdId);
    } on Object catch (error) {
      debugPrint('Sync pull failed: $error');
      return null;
    }
  }

  /// Merges [rows] under last-write-wins.
  Future<_MergeResult> _merge(List<Map<String, dynamic>> rows) async {
    var allMerged = true;
    var affectsNotifications = false;

    // Vehicles first: a service record arriving before its vehicle would
    // violate the local foreign key.
    final ordered = [
      ...rows.where((r) => r['_entity'] == SyncEntity.vehicle.name),
      ...rows.where((r) => r['_entity'] != SyncEntity.vehicle.name),
    ];

    await _db.transaction(() async {
      for (final row in ordered) {
        // One unreadable row must not cost the household the others.
        try {
          if (await _applyRemoteRow(row)) affectsNotifications = true;
        } on Object catch (error) {
          debugPrint(
            'Sync could not merge ${row['_entity']} ${row['id']}: $error',
          );
          allMerged = false;
        }
      }
    });

    return (allMerged: allMerged, affectsNotifications: affectsNotifications);
  }

  /// Applies one remote row, if it is newer than what is already here.
  ///
  /// Returns whether the change bears on notification planning.
  Future<bool> _applyRemoteRow(Map<String, dynamic> row) async {
    final entity = SyncEntity.fromName(row['_entity'] as String);
    final id = row['id'] as String;
    final remoteUpdatedAt = SyncPayloads.remoteUpdatedAt(row);

    // Written straight to the tables rather than through the DAOs, and that is
    // load-bearing: the DAO write methods enqueue a sync row, so applying a
    // pulled change through them would queue it straight back for pushing —
    // two devices bouncing the same row between them forever.
    switch (entity) {
      case SyncEntity.vehicle:
        final local = await (_db.select(
          _db.vehicles,
        )..where((v) => v.id.equals(id))).getSingleOrNull();
        if (!_isNewer(remoteUpdatedAt, local?.updatedAt)) return false;
        await _db
            .into(_db.vehicles)
            .insertOnConflictUpdate(SyncPayloads.vehicleFromRemote(row));
        final applied = await (_db.select(
          _db.vehicles,
        )..where((v) => v.id.equals(id))).getSingle();
        // Another member's reading feeds this phone's mileage estimate.
        // Local-only table, so recording it queues nothing.
        final readAt = applied.odometerUpdatedAt;
        if (readAt != null && applied.deletedAt == null) {
          await _db.vehicleDao.recordReading(id, applied.odometer, readAt);
        }
        if (local == null) return true;
        return applied.odometer != local.odometer ||
            applied.odometerUnit != local.odometerUnit ||
            applied.odometerUpdatedAt != local.odometerUpdatedAt ||
            applied.nickname != local.nickname ||
            applied.deletedAt != local.deletedAt;
      case SyncEntity.serviceRecord:
        final local = await (_db.select(
          _db.serviceRecords,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        if (!_isNewer(remoteUpdatedAt, local?.updatedAt)) return false;
        await _db
            .into(_db.serviceRecords)
            .insertOnConflictUpdate(SyncPayloads.serviceRecordFromRemote(row));
        // Its reading joins this phone's history, or leaves it when the
        // record was deleted or its reading corrected elsewhere.
        await _db.serviceRecordDao.followReading(
          local,
          await (_db.select(
            _db.serviceRecords,
          )..where((r) => r.id.equals(id))).getSingleOrNull(),
        );
        // Logging a service re-bases its rule, which arrives as its own row.
        return false;
      case SyncEntity.reminderRule:
        final local = await (_db.select(
          _db.reminderRules,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        if (!_isNewer(remoteUpdatedAt, local?.updatedAt)) return false;
        await _db
            .into(_db.reminderRules)
            .insertOnConflictUpdate(SyncPayloads.reminderRuleFromRemote(row));
        return true;
    }
  }

  /// Strictly newer, so an equal timestamp is a no-op rather than a pointless
  /// rewrite — and, more importantly, a local edit made at the same instant
  /// is not thrown away on a coin flip.
  static bool _isNewer(DateTime remoteUpdatedAt, DateTime? localUpdatedAt) {
    return localUpdatedAt == null ||
        remoteUpdatedAt.isAfter(localUpdatedAt.toUtc());
  }

  Future<void> dispose() => _statusController.close();
}

typedef _MergeResult = ({bool allMerged, bool affectsNotifications});
