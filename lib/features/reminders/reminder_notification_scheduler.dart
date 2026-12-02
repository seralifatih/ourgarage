import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/local/database.dart';
import '../../data/models/service_type.dart';
import '../../data/repositories/providers.dart';
import '../../services/notification_service.dart';
import '../../services/notification_service_provider.dart';
import 'distance_alert_planner.dart';
import 'reminder_engine.dart';
import 'reminder_engine_adapter.dart';
import 'reminder_notification_ledger.dart';
import 'reminder_notification_planner.dart';

part 'reminder_notification_scheduler.g.dart';

/// The device's record of opened and unopened reminder notifications.
final reminderNotificationLedgerProvider = Provider<ReminderNotificationLedger>(
  (ref) => ReminderNotificationLedger(),
);

/// Keeps OS notifications in step with the reminder rules in the database.
///
/// The [NotificationService] deals in plain values; this is the piece that
/// reads current state, asks [ReminderNotificationPlanner] what each rule
/// should get, and keeps [ReminderNotificationLedger] up to date.
class ReminderNotificationScheduler {
  ReminderNotificationScheduler(this._ref);

  final Ref _ref;

  /// Every operation runs after the previous one finishes. A tap and an app
  /// resume arrive together, and each reads, plans and writes per-rule state;
  /// interleaved, a stale plan could land last.
  Future<void> _queue = Future.value();

  Future<void> _serialized(Future<void> Function() operation) {
    final next = _queue.then((_) => operation());
    // A failed run must not wedge every later one.
    _queue = next.catchError((Object _) {});
    return next;
  }

  /// Re-schedules the notifications for the rule with [ruleId].
  ///
  /// Called whenever a rule's due date moves — most commonly because
  /// `ReminderRuleRepository.markRuleDone` just re-based it after a service
  /// was logged.
  Future<void> rescheduleForRule(String ruleId) {
    // Every provider is read up front: the reads that follow sit after awaits,
    // and the scope may be gone by then.
    final notifications = _ref.read(notificationServiceProvider);
    final ruleRepository = _ref.read(reminderRuleRepositoryProvider);
    final vehicleRepository = _ref.read(vehicleRepositoryProvider);
    final ledger = _ref.read(reminderNotificationLedgerProvider);

    return _serialized(() async {
      final rule = await ruleRepository.getRule(ruleId);

      // Gone or switched off: drop any pending notification rather than
      // leaving a stale one scheduled, and start over if it comes back.
      if (rule == null || !rule.isActive || rule.deletedAt != null) {
        await notifications.cancelReminder(ruleId);
        await ledger.forget(ruleId);
        return;
      }

      final vehicle = await vehicleRepository.getVehicle(rule.vehicleId);
      if (vehicle == null) {
        await ledger.recordScheduled(ruleId, const []);
        await notifications.cancelReminder(ruleId);
        return;
      }

      final now = DateTime.now();
      final countDelivered = await _canDeliver(notifications);
      final planned = await _plan(rule, vehicle, ledger, now, countDelivered);

      // Nothing of the old set survives the cancel, so the ledger must stop
      // expecting it before anything below can fail; otherwise it would later
      // count notifications that never fired as unopened.
      await ledger.recordScheduled(ruleId, const []);
      await notifications.cancelReminder(ruleId);
      if (planned == null) return;

      // Only rescheduleAll sees every rule, so here the iOS cap is respected
      // by filling just the room that is left.
      final room =
          NotificationService.maxPendingReminders -
          await notifications.pendingReminderCount();
      final scheduled = await notifications.scheduleReminder(
        planned,
        now: now,
        limit: room,
      );
      await ledger.recordScheduled(ruleId, scheduled);
    });
  }

  /// Rebuilds every scheduled notification from current database state.
  ///
  /// Call on app resume — see [NotificationService.rescheduleAll] for why the
  /// app has to be self-healing here.
  Future<void> rescheduleAll({DateTime? odometerNudgeDate}) {
    // Every provider is read up front: this runs from app startup and on
    // resume, so the scope can be torn down while it is still in flight, and
    // reading Ref after an await would throw.
    final ruleRepository = _ref.read(reminderRuleRepositoryProvider);
    final vehicleRepository = _ref.read(vehicleRepositoryProvider);
    final notifications = _ref.read(notificationServiceProvider);
    final ledger = _ref.read(reminderNotificationLedgerProvider);

    return _serialized(() async {
      // These streams close without emitting if the database is torn down
      // while startup is still in flight, and `first` throws on an empty
      // stream. There is nothing to schedule in that case, so bail rather
      // than blow up.
      final rules = await _firstOrNull(ruleRepository.watchAllActiveRules());
      final vehicles = await _firstOrNull(vehicleRepository.watchAllVehicles());
      if (rules == null || vehicles == null) return;

      final byId = {for (final vehicle in vehicles) vehicle.id: vehicle};

      final now = DateTime.now();
      final countDelivered = await _canDeliver(notifications);
      final reminders = <ScheduledReminder>[];

      for (final rule in rules) {
        final vehicle = byId[rule.vehicleId];
        if (vehicle == null) continue;

        final planned = await _plan(rule, vehicle, ledger, now, countDelivered);
        if (planned != null) reminders.add(planned);
      }

      // Re-planning cancels every pending set, including rules that get nothing
      // new; clear the ledger first so a failure below can't leave it
      // expecting notifications that no longer exist.
      for (final rule in rules) {
        await ledger.recordScheduled(rule.id, const []);
      }
      final scheduled = await notifications.rescheduleAll(
        reminders,
        odometerNudgeDate: odometerNudgeDate,
        now: now,
        // An alert on screen stays while it is still true, however old the
        // reading; one whose rule was serviced or deleted goes.
        liveDistanceAlerts: {
          for (final alert in _distanceAlerts(
            rules,
            byId,
            now,
            requireFresh: false,
          ))
            alert.ruleId,
        },
      );
      for (final reminder in reminders) {
        await ledger.recordScheduled(
          reminder.ruleId,
          scheduled[reminder.ruleId] ?? const [],
        );
      }
      await ledger.forgetAllExcept({for (final rule in rules) rule.id});

      // After the re-plan, so nothing above can clear an alert just shown.
      await _showDistanceAlerts(rules, byId, ledger, notifications, now);
    });
  }

  /// Distance alerts that readings just saved for [vehicleIds] brought on,
  /// claimed so this phone shows no notification for them later.
  ///
  /// The phone a reading is typed on says so in the app; call this right
  /// after saving and before any re-plan. Other members' phones get a
  /// notification instead, when the reading reaches them (see
  /// [rescheduleAll]).
  Future<List<DistanceAlert>> claimDistanceAlerts(Set<String> vehicleIds) {
    final ruleRepository = _ref.read(reminderRuleRepositoryProvider);
    final vehicleRepository = _ref.read(vehicleRepositoryProvider);
    final ledger = _ref.read(reminderNotificationLedgerProvider);

    final claimed = <DistanceAlert>[];
    return _serialized(() async {
      final rules = await _firstOrNull(ruleRepository.watchAllActiveRules());
      final vehicles = await _firstOrNull(vehicleRepository.watchAllVehicles());
      if (rules == null || vehicles == null) return;

      final byId = {
        for (final vehicle in vehicles)
          if (vehicleIds.contains(vehicle.id)) vehicle.id: vehicle,
      };
      for (final alert in _distanceAlerts(rules, byId, DateTime.now())) {
        if (await _claim(ledger, alert)) claimed.add(alert);
      }
    }).then((_) => claimed);
  }

  Future<void> _showDistanceAlerts(
    List<ReminderRule> rules,
    Map<String, Vehicle> byId,
    ReminderNotificationLedger ledger,
    NotificationService notifications,
    DateTime now,
  ) async {
    for (final alert in _distanceAlerts(rules, byId, now)) {
      if (!await _claim(ledger, alert)) continue;
      try {
        await notifications.showDistanceAlert(
          ruleId: alert.ruleId,
          vehicleId: alert.vehicleId,
          title: alert.notificationTitle,
          body: alert.notificationBody,
        );
      } on Object catch (error) {
        // Claimed regardless: retrying on every re-plan would be worse than
        // one alert lost to a platform error.
        debugPrint('Distance alert for ${alert.ruleId} failed: $error');
      }
    }
  }

  static Future<bool> _claim(
    ReminderNotificationLedger ledger,
    DistanceAlert alert,
  ) {
    return ledger.claimDistanceAlert(
      alert.ruleId,
      dueOdometer: alert.dueOdometer,
      stage: alert.stage,
    );
  }

  /// Every rule close to or past due by distance; with [requireFresh], only
  /// on a reading recent enough to announce.
  static Iterable<DistanceAlert> _distanceAlerts(
    List<ReminderRule> rules,
    Map<String, Vehicle> byId,
    DateTime now, {
    bool requireFresh = true,
  }) sync* {
    for (final rule in rules) {
      final vehicle = byId[rule.vehicleId];
      if (vehicle == null) continue;
      if (requireFresh &&
          !DistanceAlertPlanner.isFresh(vehicle.odometerUpdatedAt, now)) {
        continue;
      }

      final status = ReminderEngine.compute(
        rule: rule.toEngineInput(),
        vehicle: vehicle.toEngineContext(),
        now: now,
      );
      final remaining = status.distanceRemaining;
      final dueOdometer = status.dueOdometer;
      final stage = DistanceAlertPlanner.stageFor(
        intervalDistance: rule.intervalDistance,
        distanceRemaining: remaining,
      );
      if (stage == null || remaining == null || dueOdometer == null) continue;

      yield DistanceAlert(
        ruleId: rule.id,
        vehicleId: vehicle.id,
        vehicleNickname: vehicle.nickname,
        reminderLabel: _labelFor(rule.type, rule.customTypeLabel),
        isCustomLabel: ServiceType.fromName(rule.type) == ServiceType.custom,
        distanceUnit: vehicle.odometerUnit,
        stage: stage,
        distanceRemaining: remaining,
        dueOdometer: dueOdometer,
      );
    }
  }

  /// Records that the user opened a notification for [ruleId], then
  /// re-plans that rule from a clean streak.
  Future<void> recordOpened(String ruleId) async {
    final ledger = _ref.read(reminderNotificationLedgerProvider);
    await _serialized(() => ledger.recordOpened(ruleId, now: DateTime.now()));
    await rescheduleForRule(ruleId);
  }

  /// Records that the app was opened, which resets every rule's unopened
  /// streak. Call before [rescheduleAll] on launch and on resume, so the
  /// plans it builds start from the reset.
  Future<void> recordAppOpened() {
    final notifications = _ref.read(notificationServiceProvider);
    final ledger = _ref.read(reminderNotificationLedgerProvider);
    return _serialized(() async {
      await ledger.recordAppOpened(
        now: DateTime.now(),
        countDelivered: await _canDeliver(notifications),
      );
    });
  }

  /// Turns notifications back on for a rule that went quiet.
  Future<void> resumeNotifications(String ruleId) async {
    final ledger = _ref.read(reminderNotificationLedgerProvider);
    await _serialized(() => ledger.resume(ruleId));
    await rescheduleForRule(ruleId);
  }

  /// Whether notifications can currently be shown at all.
  ///
  /// When they can't, nothing that "went out" was ever seen, so it must not
  /// count towards going quiet; otherwise switching notifications back on
  /// would find every rule already paused. Unknown counts as yes.
  static Future<bool> _canDeliver(NotificationService notifications) async {
    try {
      return await notifications.hasPermission() != false;
    } on Object {
      return true;
    }
  }

  /// What [rule] should get from now on, or null when it gets nothing.
  Future<ScheduledReminder?> _plan(
    ReminderRule rule,
    Vehicle vehicle,
    ReminderNotificationLedger ledger,
    DateTime now,
    bool countDelivered,
  ) async {
    final status = ReminderEngine.compute(
      rule: rule.toEngineInput(),
      vehicle: vehicle.toEngineContext(),
      now: now,
    );

    // A distance-only rule has no due date, and must not fire on its own: the
    // app only learns the odometer when the user enters it. Those rules rely
    // on the odometer nudge bringing the user back instead.
    final dueDate = status.dueDate;
    if (dueDate == null) return null;

    final state = await ledger.reconcile(
      rule.id,
      dueDate: dueDate,
      now: now,
      countDelivered: countDelivered,
    );

    return ScheduledReminder(
      ruleId: rule.id,
      vehicleId: rule.vehicleId,
      notifications: ReminderNotificationPlanner.plan(
        vehicleNickname: vehicle.nickname,
        typeLabel: _labelFor(rule.type, rule.customTypeLabel),
        dueDate: dueDate,
        distanceRemaining: status.distanceRemaining,
        distanceUnit: vehicle.odometerUnit,
        unopenedStreak: state.unopenedStreak,
        muted: state.muted,
        now: now,
      ),
    );
  }

  /// The stream's first value, or null if it closes without emitting.
  ///
  /// `Stream.first` throws on an empty stream — which a drift query stream
  /// does when the database is disposed mid-flight — and `package:async` isn't
  /// a direct dependency, so this is the dependency-free equivalent. The
  /// subscription is cancelled as soon as a value arrives, so the caller never
  /// holds a live query open.
  static Future<T?> _firstOrNull<T>(Stream<T> stream) {
    final completer = Completer<T?>();
    late final StreamSubscription<T> subscription;

    void complete(T? value) {
      if (completer.isCompleted) return;
      completer.complete(value);
      unawaited(subscription.cancel());
    }

    subscription = stream.listen(
      complete,
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      },
      onDone: () => complete(null),
    );

    return completer.future;
  }

  static String _labelFor(String storedType, String? customLabel) {
    final type = ServiceType.fromName(storedType);
    return type == ServiceType.custom
        ? (customLabel ?? type.label)
        : type.label;
  }
}

@Riverpod(keepAlive: true)
ReminderNotificationScheduler reminderNotificationScheduler(Ref ref) {
  return ReminderNotificationScheduler(ref);
}
