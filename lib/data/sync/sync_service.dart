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
  SyncService({required AppDatabase db, required RemoteGarage remote})
    : _db = db,
      _remote = remote;

  final AppDatabase _db;
  final RemoteGarage _remote;

  final _statusController = StreamController<SyncStatus>.broadcast();

  SyncStatus _status = SyncStatus.idle;
  SyncStatus get status => _status;

  /// Sync state for the indicator. Replays the current value to new listeners.
  Stream<SyncStatus> get statusStream async* {
    yield _status;
    yield* _statusController.stream;
  }

  /// Guards against two runs overlapping — resume and post-write can easily
  /// fire together, and both draining the same queue would double-push.
  bool _running = false;

  void _setStatus(SyncStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_statusController.isClosed) _statusController.add(status);
  }

  /// Pulls, then pushes the outbox. Safe to call at any time from anywhere.
  ///
  /// Never throws: sync failing is an ordinary condition, not an error the
  /// caller has to handle. Failures leave work queued and update [status].
  /// Returns whether everything got through.
  Future<bool> sync({required String householdId}) async {
    if (_running) return false;
    _running = true;
    _setStatus(SyncStatus.syncing);

    try {
      final rows = await _fetch(householdId);
      // Without the household's rows there is no telling whether a queued one
      // has gone stale, so nothing is sent until the next run.
      final merged = rows != null && await _merge(rows);
      final pushed = rows != null && await _push(householdId);
      await refreshHouseholdPremium(householdId);

      final pending = await _db.syncQueueDao.pending(limit: 1);
      _setStatus(pending.isEmpty ? SyncStatus.idle : SyncStatus.pendingOffline);
      return pushed && merged;
    } finally {
      _running = false;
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

  /// Merges [rows] under last-write-wins. Returns whether all were readable.
  Future<bool> _merge(List<Map<String, dynamic>> rows) async {
    var allMerged = true;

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
          await _applyRemoteRow(row);
        } on Object catch (error) {
          debugPrint(
            'Sync could not merge ${row['_entity']} ${row['id']}: $error',
          );
          allMerged = false;
        }
      }
    });

    return allMerged;
  }

  /// Applies one remote row, if it is newer than what is already here.
  Future<void> _applyRemoteRow(Map<String, dynamic> row) async {
    final entity = SyncEntity.fromName(row['_entity'] as String);
    final id = row['id'] as String;
    final remoteUpdatedAt = SyncPayloads.remoteUpdatedAt(row);

    final localUpdatedAt = await _localUpdatedAt(entity, id);

    // Strictly newer, so an equal timestamp is a no-op rather than a pointless
    // rewrite — and, more importantly, a local edit made at the same instant
    // is not thrown away on a coin flip.
    if (localUpdatedAt != null &&
        !remoteUpdatedAt.isAfter(localUpdatedAt.toUtc())) {
      return;
    }

    // Written straight to the tables rather than through the DAOs, and that is
    // load-bearing: the DAO write methods enqueue a sync row, so applying a
    // pulled change through them would queue it straight back for pushing —
    // two devices bouncing the same row between them forever.
    switch (entity) {
      case SyncEntity.vehicle:
        await _db
            .into(_db.vehicles)
            .insertOnConflictUpdate(SyncPayloads.vehicleFromRemote(row));
      case SyncEntity.serviceRecord:
        await _db
            .into(_db.serviceRecords)
            .insertOnConflictUpdate(SyncPayloads.serviceRecordFromRemote(row));
      case SyncEntity.reminderRule:
        await _db
            .into(_db.reminderRules)
            .insertOnConflictUpdate(SyncPayloads.reminderRuleFromRemote(row));
    }
  }

  Future<DateTime?> _localUpdatedAt(SyncEntity entity, String id) async {
    switch (entity) {
      case SyncEntity.vehicle:
        final row = await (_db.select(
          _db.vehicles,
        )..where((v) => v.id.equals(id))).getSingleOrNull();
        return row?.updatedAt;
      case SyncEntity.serviceRecord:
        final row = await (_db.select(
          _db.serviceRecords,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        return row?.updatedAt;
      case SyncEntity.reminderRule:
        final row = await (_db.select(
          _db.reminderRules,
        )..where((r) => r.id.equals(id))).getSingleOrNull();
        return row?.updatedAt;
    }
  }

  Future<void> dispose() => _statusController.close();
}
