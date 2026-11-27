import '../../services/notification_service.dart';
import '../vehicles/widgets/odometer_format.dart';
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
    };
    if (kind == ReminderNotificationKind.goingQuiet) return action;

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
