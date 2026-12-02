import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/household/household_migration_provider.dart';
import '../../features/household/join_household_service.dart';
import '../../features/reminders/odometer_nudge_provider.dart';
import '../../features/reminders/reminder_notification_scheduler.dart';
import '../../services/auth_service_provider.dart';
import '../repositories/database_holder.dart';
import 'outbox_sync_trigger.dart';
import 'sync_service.dart';

// Declared by hand rather than with `@riverpod` for the reason documented in
// `stream_providers.dart`: riverpod_generator 4.0.4 rejects any annotated
// function whose library graph pulls in drift row types, and SyncService is
// built from the database directly.

/// The app-wide sync engine.
final syncServiceProvider = Provider<SyncService>((ref) {
  final service = SyncService(
    db: DatabaseHolder.instance,
    remote: ref.watch(remoteGarageProvider),
    // Another member's change only reaches this phone's notifications once
    // they are re-planned from the merged rows.
    onRemoteChanges: () async {
      final scheduler = ref.read(reminderNotificationSchedulerProvider);
      final nudge = ref.read(odometerNudgeServiceProvider);
      await scheduler.rescheduleAll();
      // rescheduleAll cancels every pending notification, the nudge included.
      await nudge.refreshNudge();
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Syncs a few seconds after a local change is queued, when sharing.
///
/// Started by the app on launch and alive for the process lifetime.
final outboxSyncTriggerProvider = Provider<OutboxSyncTrigger>((ref) {
  final auth = ref.watch(authServiceProvider);
  final sync = ref.watch(syncServiceProvider);
  final trigger = OutboxSyncTrigger(
    enqueued: DatabaseHolder.instance.syncQueueDao.watchEnqueued(),
    householdId: auth.currentHouseholdId,
    sync: (householdId) => sync.sync(householdId: householdId),
  )..start();
  ref.onDispose(trigger.dispose);
  return trigger;
});

/// Sync state for the indicator. Never gates anything the user can do.
final syncStatusProvider = StreamProvider<SyncStatus>((ref) {
  return ref.watch(syncServiceProvider).statusStream;
});

/// How many local changes are still waiting to be pushed.
final pendingSyncCountProvider = StreamProvider<int>((ref) {
  return DatabaseHolder.instance.syncQueueDao.watchPendingCount();
});

/// Joining an existing household, and what happens to a local garage.
final joinHouseholdServiceProvider = Provider<JoinHouseholdService>((ref) {
  return JoinHouseholdService(
    households: ref.watch(householdServiceProvider),
    vehicleDao: DatabaseHolder.instance.vehicleDao,
    syncQueue: DatabaseHolder.instance.syncQueueDao,
    sync: ref.watch(syncServiceProvider),
  );
});
