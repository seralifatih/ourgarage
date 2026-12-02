import 'package:flutter/foundation.dart';

/// Runs the household sync, then rebuilds notifications from what it left.
///
/// Notifications are planned from the local database, so planning before the
/// pull lands schedules from stale rows — another member's new reminder would
/// only get a notification on the open after next. Hence the order.
///
/// The sync never gets to hold notifications hostage: if it fails, or takes
/// longer than [syncTimeout] on a poor connection, notifications are rebuilt
/// from what is here. A sync that finishes after the timeout still re-plans
/// through `SyncService`'s remote-changes hook.
Future<void> syncThenReschedule({
  required Future<void> Function() sync,
  required Future<void> Function() reschedule,
  Duration syncTimeout = const Duration(seconds: 15),
}) async {
  try {
    await sync().timeout(syncTimeout);
  } on Object catch (error) {
    debugPrint('Sync before re-planning notifications did not finish: $error');
  }
  // Callers fire this unawaited from lifecycle events, so nothing above would
  // catch a failure here; the next launch or resume tries again.
  try {
    await reschedule();
  } on Object catch (error) {
    debugPrint('Re-planning notifications failed: $error');
  }
}
