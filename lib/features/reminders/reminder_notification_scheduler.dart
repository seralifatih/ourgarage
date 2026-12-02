import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/local/database.dart';
import '../../data/models/service_type.dart';
import '../../data/repositories/providers.dart';
import '../../services/notification_service.dart';
import '../../services/notification_service_provider.dart';
import '../../data/repositories/reminder_rule_repository.dart';
import '../../data/repositories/vehicle_repository.dart';
import 'distance_alert_planner.dart';
import 'mileage_estimator.dart';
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
        // It may have been named in another rule's estimate, which its
        // car's re-plan rewrites. A deleted rule can't say whether it counted
        // distance, so its car is re-planned whenever unsure.
        if (rule == null || rule.intervalDistance != null) {
          final vehicleId =
              rule?.vehicleId ?? await ruleRepository.vehicleIdOf(ruleId);
          if (vehicleId != null) {
            await _rescheduleVehicle(
              vehicleId,
              ruleRepository,
              vehicleRepository,
              notifications,
              ledger,
            );
          }
        }
        return;
      }

      // A distance rule's estimate may share a notification with its car's
      // other rules, so the whole car is re-planned. Its own set goes first,
      // as for any rule, whatever ids it was scheduled under.
      if (rule.intervalDistance != null) {
        await notifications.cancelReminder(ruleId);
        await _rescheduleVehicle(
          rule.vehicleId,
          ruleRepository,
          vehicleRepository,
          notifications,
          ledger,
        );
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
      final plan = await _plan(
        rule,
        vehicle,
        ledger,
        now,
        countDelivered,
        _paceOf(vehicleRepository, now),
      );

      // Nothing of the old set survives the cancel, so the ledger must stop
      // expecting it before anything below can fail; otherwise it would later
      // count notifications that never fired as unopened.
      await ledger.recordScheduled(ruleId, const []);
      await notifications.cancelReminder(ruleId);
      final planned = plan.reminder;
      if (planned == null) {
        await _recordEstimate(ledger, ruleId, plan, const [], now);
        return;
      }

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
      await _recordEstimate(ledger, ruleId, plan, scheduled, now);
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

    return _serialized(
      () => _rescheduleEverything(
        ruleRepository,
        vehicleRepository,
        notifications,
        ledger,
        odometerNudgeDate: odometerNudgeDate,
      ),
    );
  }

  /// [rescheduleAll]'s work, run inside [_serialized].
  Future<void> _rescheduleEverything(
    ReminderRuleRepository ruleRepository,
    VehicleRepository vehicleRepository,
    NotificationService notifications,
    ReminderNotificationLedger ledger, {
    DateTime? odometerNudgeDate,
  }) async {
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
    final paceOf = _paceOf(vehicleRepository, now);
    var plans = <String, _RulePlan>{};

    for (final rule in rules) {
      final vehicle = byId[rule.vehicleId];
      if (vehicle == null) continue;

      plans[rule.id] = await _plan(
        rule,
        vehicle,
        ledger,
        now,
        countDelivered,
        paceOf,
      );
    }
    final combined = _combineEstimates(plans, byId);
    plans = combined.plans;
    final reminders = [for (final plan in plans.values) ?plan.reminder];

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
    for (final MapEntry(key: ruleId, value: plan) in plans.entries) {
      // A rule folded into another's estimate went out with that one.
      final carrier = combined.carriers[ruleId] ?? ruleId;
      await _recordEstimate(
        ledger,
        ruleId,
        plan,
        scheduled[carrier] ?? const [],
        now,
      );
    }
    await ledger.forgetAllExcept({for (final rule in rules) rule.id});

    // After the re-plan, so nothing above can clear an alert just shown.
    await _showDistanceAlerts(rules, byId, ledger, notifications, now);
  }

  /// Re-plans every rule of one car, for a change to one of them.
  ///
  /// Enough for estimates, which are only ever folded within a car, and
  /// unlike [rescheduleAll] it leaves alone what isn't this car's: the
  /// odometer nudge, and notifications already on screen.
  Future<void> _rescheduleVehicle(
    String vehicleId,
    ReminderRuleRepository ruleRepository,
    VehicleRepository vehicleRepository,
    NotificationService notifications,
    ReminderNotificationLedger ledger,
  ) async {
    final vehicle = await vehicleRepository.getVehicle(vehicleId);
    final allRules = await _firstOrNull(ruleRepository.watchAllActiveRules());
    if (allRules == null) return;
    final rules = [
      for (final rule in allRules)
        if (rule.vehicleId == vehicleId) rule,
    ];

    final now = DateTime.now();
    final plans = <String, _RulePlan>{};
    if (vehicle != null) {
      final countDelivered = await _canDeliver(notifications);
      final paceOf = _paceOf(vehicleRepository, now);
      for (final rule in rules) {
        plans[rule.id] = await _plan(
          rule,
          vehicle,
          ledger,
          now,
          countDelivered,
          paceOf,
        );
      }
    }
    final combined = _combineEstimates(plans, {vehicleId: ?vehicle});

    // Cleared before anything below can fail, as in rescheduleForRule.
    for (final rule in rules) {
      await ledger.recordScheduled(rule.id, const []);
      await notifications.cancelScheduled(rule.id);
    }

    // Only rescheduleAll sees every rule, so here the iOS cap is respected
    // by filling just the room that is left.
    var room =
        NotificationService.maxPendingReminders -
        await notifications.pendingReminderCount();
    final scheduled = <String, List<ReminderNotification>>{};
    for (final MapEntry(key: ruleId, value: plan) in combined.plans.entries) {
      final reminder = plan.reminder;
      if (reminder == null) continue;
      final sent = await notifications.scheduleReminder(
        reminder,
        now: now,
        limit: room < 0 ? 0 : room,
      );
      room -= sent.length;
      scheduled[ruleId] = sent;
      await ledger.recordScheduled(ruleId, sent);
    }
    for (final MapEntry(key: ruleId, value: plan) in combined.plans.entries) {
      final carrier = combined.carriers[ruleId] ?? ruleId;
      await _recordEstimate(
        ledger,
        ruleId,
        plan,
        scheduled[carrier] ?? const [],
        now,
      );
    }
  }

  /// Folds estimates for the same car on the same day into one.
  ///
  /// Each of them would send the person to the same screen for the same
  /// reading, so they get one notification naming every reminder, carried by
  /// the first rule. [carriers] maps each folded rule to the rule carrying it.
  static ({Map<String, _RulePlan> plans, Map<String, String> carriers})
  _combineEstimates(Map<String, _RulePlan> plans, Map<String, Vehicle> byId) {
    final groups = <(String, DateTime), List<String>>{};
    for (final MapEntry(key: ruleId, value: plan) in plans.entries) {
      final estimate = plan.estimateNotification;
      final reminder = plan.reminder;
      if (estimate == null || reminder == null) continue;
      groups
          .putIfAbsent((reminder.vehicleId, estimate.date), () => [])
          .add(ruleId);
    }

    final result = Map.of(plans);
    final carriers = <String, String>{};
    for (final MapEntry(key: (vehicleId, date), value: ruleIds)
        in groups.entries) {
      final vehicle = byId[vehicleId];
      if (ruleIds.length < 2 || vehicle == null) continue;

      final members = [for (final id in ruleIds) plans[id]!];
      final carrier = ruleIds.first;
      final notification = ReminderNotification(
        kind: ReminderNotificationKind.distanceEstimate,
        date: date,
        title: ReminderNotificationCopy.combinedEstimateTitle(
          vehicle.nickname,
          [
            for (final member in members)
              (member.estimate!.label, member.estimate!.isCustom),
          ],
          distanceRemaining: members
              .map((m) => m.estimate!.remaining)
              .reduce((a, b) => a < b ? a : b),
          distanceUnit: vehicle.odometerUnit,
        ),
        body: ReminderNotificationCopy.estimateBody,
      );

      for (final ruleId in ruleIds) {
        final plan = plans[ruleId]!;
        final dated = plan.reminder!.notifications
            .where((n) => n.kind != ReminderNotificationKind.distanceEstimate)
            .toList();
        final notifications = ruleId == carrier
            ? [notification, ...dated]
            : dated;
        result[ruleId] = plan.withNotifications(notifications);
        if (ruleId != carrier) carriers[ruleId] = carrier;
      }
    }
    return (plans: result, carriers: carriers);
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
  Future<_RulePlan> _plan(
    ReminderRule rule,
    Vehicle vehicle,
    ReminderNotificationLedger ledger,
    DateTime now,
    bool countDelivered,
    Future<MileageEstimate?> Function(Vehicle vehicle) paceOf,
  ) async {
    final status = ReminderEngine.compute(
      rule: rule.toEngineInput(),
      vehicle: vehicle.toEngineContext(),
      now: now,
    );
    final typeLabel = _labelFor(rule.type, rule.customTypeLabel);

    // The dated series, for a rule that counts months.
    final dueDate = status.dueDate;
    var dated = const <ReminderNotification>[];
    var muted = false;
    if (dueDate != null) {
      final state = await ledger.reconcile(
        rule.id,
        dueDate: dueDate,
        now: now,
        countDelivered: countDelivered,
      );
      muted = state.muted;
      dated = ReminderNotificationPlanner.plan(
        vehicleNickname: vehicle.nickname,
        typeLabel: typeLabel,
        dueDate: dueDate,
        distanceRemaining: status.distanceRemaining,
        distanceUnit: vehicle.odometerUnit,
        unopenedStreak: state.unopenedStreak,
        muted: muted,
        now: now,
      );
    }

    // Distance can't come due on a schedule: the app only knows the reading
    // someone entered. With enough history, the car's pace gives a day worth
    // asking for a fresh one (alerts from fresh readings cover the rest).
    // Not for a rule that has gone quiet, and once per cycle.
    final interval = rule.intervalDistance;
    final dueOdometer = status.dueOdometer;
    ReminderNotification? estimate;
    ({String label, bool isCustom, int remaining})? estimateInfo;
    if (!muted &&
        interval != null &&
        dueOdometer != null &&
        !await ledger.estimateSent(
          rule.id,
          dueOdometer: dueOdometer,
          now: now,
        )) {
      final pace = await paceOf(vehicle);
      if (pace != null) {
        estimate = ReminderNotificationPlanner.planEstimate(
          vehicleNickname: vehicle.nickname,
          typeLabel: typeLabel,
          distanceUnit: vehicle.odometerUnit,
          estimate: pace,
          dueOdometer: dueOdometer,
          approachDistance: DistanceAlertPlanner.approachThreshold(interval),
          now: now,
          dateSeriesStart: dueDate == null
              ? null
              : DateTime(
                  dueDate.year,
                  dueDate.month,
                  dueDate.day - ReminderNotificationPlanner.dueSoonLeadDays,
                ),
        );
        if (estimate != null) {
          estimateInfo = (
            label: typeLabel,
            isCustom: ServiceType.fromName(rule.type) == ServiceType.custom,
            remaining:
                dueOdometer -
                pace.odometerAt(NotificationService.fireTimeFor(estimate.date)),
          );
        }
      }
    }

    if (dueDate == null && estimate == null) {
      return _RulePlan(reminder: null, dueOdometer: dueOdometer);
    }
    return _RulePlan(
      // Firing order: an estimate is only planned when it comes first.
      reminder: ScheduledReminder(
        ruleId: rule.id,
        vehicleId: rule.vehicleId,
        notifications: [?estimate, ...dated],
      ),
      dueOdometer: dueOdometer,
      estimate: estimateInfo,
    );
  }

  /// The pace of each vehicle, read at most once per re-plan.
  static Future<MileageEstimate?> Function(Vehicle) _paceOf(
    VehicleRepository vehicles,
    DateTime now,
  ) {
    final cache = <String, Future<MileageEstimate?>>{};
    return (vehicle) => cache.putIfAbsent(vehicle.id, () async {
      final readings = await vehicles.readingsSince(
        vehicle.id,
        now.subtract(const Duration(days: MileageEstimator.windowDays)),
      );
      final known = vehicle.odometerUpdatedAt;
      final current = known == null
          ? null
          : OdometerSample(odometer: vehicle.odometer, at: known);
      final pace = MileageEstimator.estimate([
        for (final reading in readings)
          OdometerSample(odometer: reading.odometer, at: reading.readAt),
        // The row's own reading, in case it predates the history. Not when
        // the history has it already: a service logged late stamps the row
        // with today, and the same figure dated today would pass for a
        // reading the car never showed today.
        if (current != null &&
            !readings.any((r) => r.odometer == current.odometer))
          current,
      ], now: now);
      if (pace == null || current == null) return pace;
      // Projected from what the car is known to read now, never from a lower
      // figure the history happens to end on.
      return current.odometer > pace.latest.odometer
          ? MileageEstimate(perDay: pace.perDay, latest: current)
          : pace;
    });
  }

  /// Notes whether [ruleId]'s estimate made it into [scheduled], so it is
  /// given once per cycle; see `ReminderNotificationLedger.estimateSent`.
  static Future<void> _recordEstimate(
    ReminderNotificationLedger ledger,
    String ruleId,
    _RulePlan plan,
    List<ReminderNotification> scheduled,
    DateTime now,
  ) {
    final estimate = scheduled
        .where((n) => n.kind == ReminderNotificationKind.distanceEstimate)
        .firstOrNull;
    return ledger.recordEstimate(
      ruleId,
      dueOdometer: plan.dueOdometer,
      firesAt: estimate?.firesAt,
      now: now,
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

/// What one rule gets from a re-plan.
class _RulePlan {
  const _RulePlan({
    required this.reminder,
    required this.dueOdometer,
    this.estimate,
  });

  /// Its notifications, or null when it gets none.
  final ScheduledReminder? reminder;

  /// The reading it falls due at, for distance rules.
  final int? dueOdometer;

  /// What its estimate says, when it has one, for folding several into one.
  final ({String label, bool isCustom, int remaining})? estimate;

  ReminderNotification? get estimateNotification => reminder?.notifications
      .where((n) => n.kind == ReminderNotificationKind.distanceEstimate)
      .firstOrNull;

  /// The same plan with [notifications] instead; none at all means no
  /// reminder.
  _RulePlan withNotifications(List<ReminderNotification> notifications) {
    final current = reminder!;
    return _RulePlan(
      reminder: notifications.isEmpty
          ? null
          : ScheduledReminder(
              ruleId: current.ruleId,
              vehicleId: current.vehicleId,
              notifications: notifications,
            ),
      dueOdometer: dueOdometer,
      estimate: estimate,
    );
  }
}

@Riverpod(keepAlive: true)
ReminderNotificationScheduler reminderNotificationScheduler(Ref ref) {
  return ReminderNotificationScheduler(ref);
}
