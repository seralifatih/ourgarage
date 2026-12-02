import '../../services/notification_service.dart';
import '../vehicles/widgets/odometer_format.dart';
import 'mileage_estimator.dart';
import 'reminder_engine.dart';

/// The words on a reminder notification.
///
/// Short, specific and addressed to the car by name — see docs/DESIGN.md.
abstract final class ReminderNotificationCopy {
  /// "Blue Civic: Oil change in 7 days".
  static String dueSoonTitle(String vehicle, String reminder, int days) =>
      '$vehicle: $reminder in ${_days(days)}';

  /// "Blue Civic: Oil change due today".
  static String dueTodayTitle(String vehicle, String reminder) =>
      '$vehicle: $reminder due today';

  /// "Blue Civic: Oil change overdue by 7 days", worded like
  /// `ReminderStatusLabel` and the garage card.
  static String overdueTitle(String vehicle, String reminder, int days) =>
      '$vehicle: $reminder overdue by ${_days(days)}';

  /// "Blue Civic: Oil change".
  static String goingQuietTitle(String vehicle, String reminder) =>
      '$vehicle: $reminder';

  static const String goingQuietBody =
      "We'll go quiet on this one. Turn it back on in the app any time.";

  /// "Blue Civic: Oil change in about 500 km", or "Blue Civic: Oil change
  /// may be due" once the estimate says it has been passed.
  static String estimateTitle(
    String vehicle,
    String reminder, {
    required int distanceRemaining,
    required String distanceUnit,
  }) {
    if (distanceRemaining <= 0) return '$vehicle: $reminder may be due';
    return '$vehicle: $reminder in about '
        '${formatOdometer(_roundAbout(distanceRemaining))} $distanceUnit';
  }

  /// One estimate for several of a car's reminders coming up the same day:
  /// "Blue Civic: Oil change and tire rotation coming up — about 500 km",
  /// with the distance of the nearest. [reminders] are (name, isCustom); a
  /// built-in name is lower case after the first, a custom one keeps its
  /// case (docs/DESIGN.md).
  static String combinedEstimateTitle(
    String vehicle,
    List<(String, bool)> reminders, {
    required int distanceRemaining,
    required String distanceUnit,
  }) {
    final names = [
      for (final (index, (name, isCustom)) in reminders.indexed)
        index == 0 || isCustom || name.isEmpty
            ? name
            : name[0].toLowerCase() + name.substring(1),
    ];
    final list = names.length == 1
        ? names.single
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    if (distanceRemaining <= 0) return '$vehicle: $list may be due';
    return '$vehicle: $list coming up — about '
        '${formatOdometer(_roundAbout(distanceRemaining))} $distanceUnit';
  }

  /// A projected distance in round figures: "about 487 km" would claim a
  /// precision it doesn't have.
  static int _roundAbout(int distance) {
    final nearest50 = (distance / 50).round() * 50;
    return nearest50 < 50 ? 50 : nearest50;
  }

  /// Says plainly that the figure is an estimate, and what would fix it.
  static const String estimateBody =
      'Estimated from your recent readings. Tap to update the odometer.';

  /// The body for a reminder notification of [kind], leading with the
  /// distance left when the rule also counts distance.
  ///
  /// The distance comes from the last odometer reading, which can be weeks old
  /// by the time the notification fires, so the copy says so.
  static String body(
    ReminderNotificationKind kind, {
    int? distanceRemaining,
    required String distanceUnit,
  }) {
    final action = switch (kind) {
      ReminderNotificationKind.dueSoon => 'Tap to plan it.',
      ReminderNotificationKind.dueToday => "Tap to log it once it's done.",
      ReminderNotificationKind.overdue => 'Already done? Tap to log it.',
      ReminderNotificationKind.goingQuiet => goingQuietBody,
      ReminderNotificationKind.distanceEstimate => estimateBody,
    };
    if (kind == ReminderNotificationKind.goingQuiet ||
        kind == ReminderNotificationKind.distanceEstimate) {
      return action;
    }

    final distance = distanceRemaining;
    if (distance == null || distance == 0) return action;

    final amount = '${formatOdometer(distance.abs())} $distanceUnit';
    final reading = distance > 0
        ? '$amount to go at the last reading.'
        : '$amount over at the last reading.';
    return '$reading $action';
  }

  static String _days(int count) => count == 1 ? '1 day' : '$count days';
}

/// Decides which notifications a reminder rule gets, and when.
///
/// A time-based rule notifies a week before it is due, on the day, then weekly
/// while overdue. Only the overdue ones count towards going quiet: after
/// [maxUnopened] of them in a row go unopened (about a month late), the next
/// one says "We'll go quiet on this one" and nothing more is planned until the
/// user turns the rule's notifications back on. Opening the app at all resets
/// the count (see `ReminderNotificationLedger.recordAppOpened`).
abstract final class ReminderNotificationPlanner {
  /// Unopened overdue notifications in a row before the rule goes quiet.
  static const int maxUnopened = 4;

  /// Days before the due date that the "due soon" notification fires.
  static const int dueSoonLeadDays = ReminderStatus.dueNowDays;

  /// Days between "overdue" notifications.
  static const int overdueRepeatDays = 7;

  /// The notifications still to come for a rule due on [dueDate].
  ///
  /// [unopenedStreak] counts overdue notifications already delivered and not
  /// opened; [muted] means the "going quiet" one has already gone out.
  static List<ReminderNotification> plan({
    required String vehicleNickname,
    required String typeLabel,
    required DateTime dueDate,
    required String distanceUnit,
    required int unopenedStreak,
    required bool muted,
    required DateTime now,
    int? distanceRemaining,
  }) {
    if (muted) return const [];

    final due = DateTime(dueDate.year, dueDate.month, dueDate.day);
    final budget = (maxUnopened - unopenedStreak).clamp(0, maxUnopened);
    final planned = <ReminderNotification>[];
    var overduePlanned = 0;

    // Candidate dates in order; the overdue series is open-ended, so walk it
    // until the overdue budget plus the going-quiet slot is filled. Due-soon
    // and due-today never use up the budget.
    for (var index = 0; ; index++) {
      final (kind, date) = _slot(due, index);
      if (!NotificationService.fireTimeFor(date).isAfter(now)) continue;

      final isOverdue = kind == ReminderNotificationKind.overdue;
      if (isOverdue && overduePlanned == budget) {
        planned.add(
          ReminderNotification(
            kind: ReminderNotificationKind.goingQuiet,
            date: date,
            title: ReminderNotificationCopy.goingQuietTitle(
              vehicleNickname,
              typeLabel,
            ),
            body: ReminderNotificationCopy.goingQuietBody,
          ),
        );
        break;
      }

      planned.add(
        ReminderNotification(
          kind: kind,
          date: date,
          title: switch (kind) {
            ReminderNotificationKind.dueSoon =>
              ReminderNotificationCopy.dueSoonTitle(
                vehicleNickname,
                typeLabel,
                dueSoonLeadDays,
              ),
            ReminderNotificationKind.dueToday =>
              ReminderNotificationCopy.dueTodayTitle(
                vehicleNickname,
                typeLabel,
              ),
            _ => ReminderNotificationCopy.overdueTitle(
              vehicleNickname,
              typeLabel,
              // Not date.difference(due): a DST change in between makes
              // that 6 days and 23 hours.
              (index - 1) * overdueRepeatDays,
            ),
          },
          body: ReminderNotificationCopy.body(
            kind,
            distanceRemaining: distanceRemaining,
            distanceUnit: distanceUnit,
          ),
        ),
      );
      if (isOverdue) overduePlanned++;
    }

    return planned;
  }

  /// The estimate notification for a distance rule, or null when there is
  /// none to give.
  ///
  /// It fires on the day [estimate] says the car comes within
  /// [approachDistance] of [dueOdometer], at the notification hour; on the
  /// next one if that has passed. Only when the latest reading is still
  /// short of that point (closer than that, the alerts from fresh readings
  /// cover it), the date is within `MileageEstimator.maxHorizonMonths`, and,
  /// for a rule that also counts months, it comes before that series'
  /// first notification at [dateSeriesStart]: the earlier threshold gets
  /// the first word, and the dated series is not moved onto a guess.
  static ReminderNotification? planEstimate({
    required String vehicleNickname,
    required String typeLabel,
    required String distanceUnit,
    required MileageEstimate estimate,
    required int dueOdometer,
    required int approachDistance,
    required DateTime now,
    DateTime? dateSeriesStart,
  }) {
    final target = dueOdometer - approachDistance;
    if (estimate.latest.odometer >= target) return null;

    final estimated = estimate.dateAt(target);
    if (!MileageEstimator.withinHorizon(estimated, now)) return null;

    var day = DateTime(estimated.year, estimated.month, estimated.day);
    if (!NotificationService.fireTimeFor(day).isAfter(now)) {
      day = DateTime(now.year, now.month, now.day);
      if (!NotificationService.fireTimeFor(day).isAfter(now)) {
        day = DateTime(now.year, now.month, now.day + 1);
      }
    }

    if (dateSeriesStart != null) {
      final start = DateTime(
        dateSeriesStart.year,
        dateSeriesStart.month,
        dateSeriesStart.day,
      );
      if (!day.isBefore(start)) return null;
    }

    final remaining =
        dueOdometer - estimate.odometerAt(NotificationService.fireTimeFor(day));
    return ReminderNotification(
      kind: ReminderNotificationKind.distanceEstimate,
      date: day,
      title: ReminderNotificationCopy.estimateTitle(
        vehicleNickname,
        typeLabel,
        distanceRemaining: remaining,
        distanceUnit: distanceUnit,
      ),
      body: ReminderNotificationCopy.estimateBody,
    );
  }

  /// The [index]th notification date for a rule due on [due].
  static (ReminderNotificationKind, DateTime) _slot(DateTime due, int index) {
    return switch (index) {
      0 => (
        ReminderNotificationKind.dueSoon,
        DateTime(due.year, due.month, due.day - dueSoonLeadDays),
      ),
      1 => (ReminderNotificationKind.dueToday, due),
      _ => (
        ReminderNotificationKind.overdue,
        DateTime(
          due.year,
          due.month,
          due.day + (index - 1) * overdueRepeatDays,
        ),
      ),
    };
  }
}
