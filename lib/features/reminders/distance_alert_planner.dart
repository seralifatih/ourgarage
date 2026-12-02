import 'dart:math';

import '../vehicles/widgets/odometer_format.dart';

/// How far along a distance reminder is, as far as alerts go.
///
/// Declaration order matters: a later stage outranks an earlier one, so a
/// rule already alerted as [approaching] can still be alerted as [passed].
enum DistanceAlertStage { approaching, passed }

/// A distance reminder that a fresh odometer reading has just brought close
/// to due, or past it.
class DistanceAlert {
  const DistanceAlert({
    required this.ruleId,
    required this.vehicleId,
    required this.vehicleNickname,
    required this.reminderLabel,
    required this.isCustomLabel,
    required this.distanceUnit,
    required this.stage,
    required this.distanceRemaining,
    required this.dueOdometer,
  });

  final String ruleId;
  final String vehicleId;
  final String vehicleNickname;

  /// The reminder's name, as `ServiceType.label` or the user's own words.
  final String reminderLabel;

  /// A user-written name keeps its case everywhere (docs/DESIGN.md).
  final bool isCustomLabel;

  final String distanceUnit;
  final DistanceAlertStage stage;

  /// Distance left at the reading; negative once past due.
  final int distanceRemaining;

  /// The reading the rule falls due at. Identifies the cycle: logging the
  /// service moves it, and alerts start over.
  final int dueOdometer;

  String get _amount =>
      '${formatOdometer(distanceRemaining.abs())} $distanceUnit';

  /// Mid-sentence form: built-in names lower case, custom ones untouched.
  String get _reminderMidSentence {
    if (isCustomLabel || reminderLabel.isEmpty) return reminderLabel;
    return reminderLabel[0].toLowerCase() + reminderLabel.substring(1);
  }

  /// "Blue Civic: Oil change in 320 km" / "Blue Civic: Oil change overdue by
  /// 120 km", worded like the date-based reminder notifications.
  String get notificationTitle => switch (stage) {
    DistanceAlertStage.approaching =>
      '$vehicleNickname: $reminderLabel in $_amount',
    DistanceAlertStage.passed =>
      '$vehicleNickname: $reminderLabel overdue by $_amount',
  };

  String get notificationBody => switch (stage) {
    DistanceAlertStage.approaching => 'Tap to plan it.',
    DistanceAlertStage.passed => 'Already done? Tap to log it.',
  };

  /// For the person who just entered the reading: "Blue Civic: 320 km to oil
  /// change".
  String get message => switch (stage) {
    DistanceAlertStage.approaching =>
      '$vehicleNickname: $_amount to $_reminderMidSentence',
    DistanceAlertStage.passed =>
      '$vehicleNickname: $reminderLabel overdue by $_amount',
  };
}

/// Decides when a distance reminder is worth an alert.
///
/// Pure Dart. Distance can only be judged from a reading someone entered, so
/// these alerts fire when a reading arrives, never on a schedule: on the
/// phone it was typed on as an in-app message, and on other household
/// members' phones as a notification once the reading syncs there.
abstract final class DistanceAlertPlanner {
  /// "Approaching" never starts further out than this.
  static const int maxApproachDistance = 500;

  /// ...nor further out than this share of the interval, so a short interval
  /// isn't flagged most of the way through.
  static const double approachFraction = 0.1;

  /// A reading older than this is no news: someone else's phone catching up
  /// after weeks offline mustn't announce it as if it just happened.
  static const int freshReadingDays = 3;

  /// The distance left at which [intervalDistance] counts as approaching.
  static int approachThreshold(int intervalDistance) =>
      min(maxApproachDistance, (intervalDistance * approachFraction).round());

  /// The stage a rule with [intervalDistance] is at with [distanceRemaining]
  /// to go, or null when it is not close yet (or counts no distance).
  static DistanceAlertStage? stageFor({
    required int? intervalDistance,
    required int? distanceRemaining,
  }) {
    if (intervalDistance == null || distanceRemaining == null) return null;
    // Matches ReminderEngine: overdue is strictly past the due reading.
    if (distanceRemaining < 0) return DistanceAlertStage.passed;
    if (distanceRemaining <= approachThreshold(intervalDistance)) {
      return DistanceAlertStage.approaching;
    }
    return null;
  }

  /// Whether a reading taken at [odometerUpdatedAt] is recent enough to
  /// alert on at [now]. A reading stamped slightly ahead (another phone's
  /// clock) counts as fresh.
  static bool isFresh(DateTime? odometerUpdatedAt, DateTime now) {
    if (odometerUpdatedAt == null) return false;
    return now.difference(odometerUpdatedAt) <=
        const Duration(days: freshReadingDays);
  }
}
