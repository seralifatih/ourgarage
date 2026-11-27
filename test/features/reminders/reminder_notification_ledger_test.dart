import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/reminder_notification_ledger.dart';
import 'package:ourgarage/features/reminders/reminder_notification_planner.dart';
import 'package:ourgarage/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ReminderNotificationLedger ledger;
  final due = DateTime(2026, 9, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ledger = ReminderNotificationLedger();
  });

  /// Reconciles, plans and records as the scheduler does, as of [now].
  Future<List<ReminderNotification>> cycle(DateTime now) async {
    final state = await ledger.reconcile('rule-1', dueDate: due, now: now);
    final plan = ReminderNotificationPlanner.plan(
      vehicleNickname: 'Blue Civic',
      typeLabel: 'Oil change',
      dueDate: due,
      distanceUnit: 'mi',
      unopenedStreak: state.unopenedStreak,
      muted: state.muted,
      now: now,
    );
    await ledger.recordScheduled('rule-1', plan);
    return plan;
  }

  test('a new rule starts with nothing unopened', () async {
    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 6, 15),
    );

    expect(state.unopenedStreak, 0);
    expect(state.muted, isFalse);
  });

  test('counts notifications whose time passed as unopened', () async {
    await cycle(DateTime(2026, 6, 15));

    // Due-soon (3 Sep) and due-today (10 Sep) have gone out.
    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 9, 12),
    );

    expect(state.unopenedStreak, 2);
    expect(state.muted, isFalse);
  });

  test(
    'three unopened in a row: the next one goes quiet, then nothing',
    () async {
      await cycle(DateTime(2026, 6, 15));

      // The user only opens the app (not a notification) after the third.
      final afterThree = await cycle(DateTime(2026, 9, 18));
      expect(afterThree.single.kind, ReminderNotificationKind.goingQuiet);
      expect(afterThree.single.date, DateTime(2026, 9, 24));

      // Once the quiet one has gone out, the rule stops planning anything.
      final afterQuiet = await cycle(DateTime(2026, 9, 25));
      expect(afterQuiet, isEmpty);
      expect(await ledger.isMuted('rule-1', dueDate: due), isTrue);
    },
  );

  test('opening one resets the streak', () async {
    await cycle(DateTime(2026, 6, 15));
    await ledger.recordOpened('rule-1', now: DateTime(2026, 9, 12));

    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 9, 12),
    );
    expect(state.unopenedStreak, 0);
  });

  test(
    'an open counts earlier deliveries first, so they cannot undo it',
    () async {
      await cycle(DateTime(2026, 6, 15));

      // Tapped on 10 Sep before any reconcile saw the 3 Sep and 10 Sep ones.
      await ledger.recordOpened('rule-1', now: DateTime(2026, 9, 10, 9, 5));
      final state = await ledger.reconcile(
        'rule-1',
        dueDate: due,
        now: DateTime(2026, 9, 11),
      );

      expect(state.unopenedStreak, 0);
    },
  );

  test('turning it back on plans a fresh run', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 9, 18));
    await cycle(DateTime(2026, 9, 25));
    expect(await ledger.isMuted('rule-1', dueDate: due), isTrue);

    await ledger.resume('rule-1');

    expect(await ledger.isMuted('rule-1', dueDate: due), isFalse);
    final plan = await cycle(DateTime(2026, 9, 25));
    expect(plan.map((n) => n.kind), [
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.goingQuiet,
    ]);
  });

  test('a new due date (service logged) starts the rule over', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 9, 18));
    await cycle(DateTime(2026, 9, 25));

    final nextDue = DateTime(2027, 3, 25);
    final state = await ledger.reconcile(
      'rule-1',
      dueDate: nextDue,
      now: DateTime(2026, 9, 26),
    );

    expect(state.unopenedStreak, 0);
    expect(state.muted, isFalse);
    expect(await ledger.isMuted('rule-1', dueDate: nextDue), isFalse);
  });

  test('nothing counts while notifications are switched off', () async {
    await cycle(DateTime(2026, 6, 15));

    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 9, 25),
      countDelivered: false,
    );

    expect(state.unopenedStreak, 0);
    expect(state.muted, isFalse);
  });

  test('reads as quiet as soon as the quiet one has gone out', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 9, 18)); // plans the quiet one for 24 Sep

    expect(
      await ledger.isMuted('rule-1', dueDate: due, now: DateTime(2026, 9, 23)),
      isFalse,
    );
    // No reconcile has run since it fired.
    expect(
      await ledger.isMuted(
        'rule-1',
        dueDate: due,
        now: DateTime(2026, 9, 24, 10),
      ),
      isTrue,
    );
  });

  test('clearing the pending set stops cancelled ones from counting', () async {
    await cycle(DateTime(2026, 6, 15));
    // The rule was cancelled (e.g. became distance-only) with nothing new.
    await ledger.recordScheduled('rule-1', const []);

    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 9, 25),
    );
    expect(state.unopenedStreak, 0);
  });

  test('forgetAllExcept drops deleted rules only', () async {
    await cycle(DateTime(2026, 6, 15));
    await ledger.reconcile('rule-2', dueDate: due, now: DateTime(2026, 6, 15));

    await ledger.forgetAllExcept({'rule-2'});

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'reminder_notifications.rule-2'});
  });

  test('never throws when storage is unavailable', () async {
    final broken = ReminderNotificationLedger(
      preferences: () => Future.error(StateError('no storage')),
    );

    final state = await broken.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 6, 15),
    );
    expect(state.unopenedStreak, 0);
    await broken.recordOpened('rule-1', now: DateTime(2026, 6, 15));
    expect(await broken.isMuted('rule-1', dueDate: due), isFalse);
  });
}
