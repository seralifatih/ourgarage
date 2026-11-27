import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/reminder_notification_planner.dart';
import 'package:ourgarage/services/notification_service.dart';

List<ReminderNotification> _plan({
  DateTime? dueDate,
  DateTime? now,
  int streak = 0,
  bool muted = false,
  int? distanceRemaining,
  String unit = 'mi',
}) {
  return ReminderNotificationPlanner.plan(
    vehicleNickname: 'Blue Civic',
    typeLabel: 'Oil change',
    dueDate: dueDate ?? DateTime(2026, 9, 10),
    distanceUnit: unit,
    unopenedStreak: streak,
    muted: muted,
    now: now ?? DateTime(2026, 6, 15),
    distanceRemaining: distanceRemaining,
  );
}

void main() {
  group('copy', () {
    test('due soon names the car, the reminder and the days left', () {
      expect(
        ReminderNotificationCopy.dueSoonTitle('Blue Civic', 'Oil change', 7),
        'Blue Civic: Oil change in 7 days',
      );
      expect(
        ReminderNotificationCopy.dueSoonTitle('Blue Civic', 'Oil change', 1),
        'Blue Civic: Oil change in 1 day',
      );
    });

    test('due today', () {
      expect(
        ReminderNotificationCopy.dueTodayTitle('Blue Civic', 'Oil change'),
        'Blue Civic: Oil change due today',
      );
    });

    test('overdue counts the days past', () {
      expect(
        ReminderNotificationCopy.overdueTitle('Blue Civic', 'Oil change', 14),
        'Blue Civic: Oil change overdue by 14 days',
      );
    });

    test('leads with the distance left, from the last reading', () {
      expect(
        ReminderNotificationCopy.body(
          ReminderNotificationKind.dueSoon,
          distanceRemaining: 1320,
          distanceUnit: 'mi',
        ),
        '1,320 mi to go at the last reading. Tap to plan it.',
      );
    });

    test('says how far over when the distance has lapsed', () {
      expect(
        ReminderNotificationCopy.body(
          ReminderNotificationKind.overdue,
          distanceRemaining: -40,
          distanceUnit: 'km',
        ),
        '40 km over at the last reading. Already done? Tap to log it.',
      );
    });

    test('a time-only rule gets just the action', () {
      expect(
        ReminderNotificationCopy.body(
          ReminderNotificationKind.dueToday,
          distanceUnit: 'mi',
        ),
        "Tap to log it once it's done.",
      );
    });

    test('going quiet says so', () {
      expect(
        ReminderNotificationCopy.goingQuietBody,
        startsWith("We'll go quiet on this one"),
      );
    });
  });

  group('plan', () {
    test('a week before, on the day, four overdue weeks, then going quiet', () {
      final plan = _plan(dueDate: DateTime(2026, 9, 10));

      expect(plan.map((n) => n.kind), [
        ReminderNotificationKind.dueSoon,
        ReminderNotificationKind.dueToday,
        ReminderNotificationKind.overdue,
        ReminderNotificationKind.overdue,
        ReminderNotificationKind.overdue,
        ReminderNotificationKind.overdue,
        ReminderNotificationKind.goingQuiet,
      ]);
      expect(plan.map((n) => n.date), [
        DateTime(2026, 9, 3),
        DateTime(2026, 9, 10),
        DateTime(2026, 9, 17),
        DateTime(2026, 9, 24),
        DateTime(2026, 10, 1),
        DateTime(2026, 10, 8),
        DateTime(2026, 10, 15),
      ]);
      expect(plan.map((n) => n.title), [
        'Blue Civic: Oil change in 7 days',
        'Blue Civic: Oil change due today',
        'Blue Civic: Oil change overdue by 7 days',
        'Blue Civic: Oil change overdue by 14 days',
        'Blue Civic: Oil change overdue by 21 days',
        'Blue Civic: Oil change overdue by 28 days',
        'Blue Civic: Oil change',
      ]);
      expect(plan.last.body, ReminderNotificationCopy.goingQuietBody);
      expect(
        plan.length,
        lessThanOrEqualTo(NotificationService.maxSlotsPerRule),
      );
    });

    test('skips slots already past and keeps counting overdue weeks', () {
      final plan = _plan(
        dueDate: DateTime(2026, 6, 1),
        now: DateTime(2026, 6, 15, 10),
      );

      expect(plan.map((n) => n.date), [
        DateTime(2026, 6, 22),
        DateTime(2026, 6, 29),
        DateTime(2026, 7, 6),
        DateTime(2026, 7, 13),
        DateTime(2026, 7, 20),
      ]);
      expect(plan.map((n) => n.title).take(4), [
        'Blue Civic: Oil change overdue by 21 days',
        'Blue Civic: Oil change overdue by 28 days',
        'Blue Civic: Oil change overdue by 35 days',
        'Blue Civic: Oil change overdue by 42 days',
      ]);
      expect(plan.last.kind, ReminderNotificationKind.goingQuiet);
    });

    test('a streak shortens only the overdue run, never due soon or today', () {
      final plan = _plan(dueDate: DateTime(2026, 9, 10), streak: 3);

      expect(plan.map((n) => n.kind), [
        ReminderNotificationKind.dueSoon,
        ReminderNotificationKind.dueToday,
        ReminderNotificationKind.overdue,
        ReminderNotificationKind.goingQuiet,
      ]);
    });

    test('after four unopened overdue, the very next one is the quiet one', () {
      final plan = _plan(
        dueDate: DateTime(2026, 6, 10),
        now: DateTime(2026, 7, 8, 10),
        streak: 4,
      );

      expect(plan.single.kind, ReminderNotificationKind.goingQuiet);
      expect(plan.single.date, DateTime(2026, 7, 15));
    });

    test('a muted rule gets nothing', () {
      expect(_plan(muted: true), isEmpty);
    });

    test('carries the distance into every reminder body', () {
      final plan = _plan(distanceRemaining: 320);

      for (final notification in plan.take(6)) {
        expect(notification.body, startsWith('320 mi to go'));
      }
    });
  });
}
