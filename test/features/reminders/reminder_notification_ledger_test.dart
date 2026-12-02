import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/distance_alert_planner.dart';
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
  Future<List<ReminderNotification>> cycle(
    DateTime now, {
    String ruleId = 'rule-1',
  }) async {
    final state = await ledger.reconcile(ruleId, dueDate: due, now: now);
    final plan = ReminderNotificationPlanner.plan(
      vehicleNickname: 'Blue Civic',
      typeLabel: 'Oil change',
      dueDate: due,
      distanceUnit: 'mi',
      unopenedStreak: state.unopenedStreak,
      muted: state.muted,
      now: now,
    );
    await ledger.recordScheduled(ruleId, plan);
    return plan;
  }

  Future<int> streakAt(DateTime now, {String ruleId = 'rule-1'}) async {
    final state = await ledger.reconcile(ruleId, dueDate: due, now: now);
    return state.unopenedStreak;
  }

  // With `due` on 10 Sep, a fresh plan made on 15 Jun is: due soon 3 Sep,
  // due today 10 Sep, overdue 17 Sep, 24 Sep, 1 Oct, 8 Oct, quiet 15 Oct.

  test('a new rule starts with nothing unopened', () async {
    final state = await ledger.reconcile(
      'rule-1',
      dueDate: due,
      now: DateTime(2026, 6, 15),
    );

    expect(state.unopenedStreak, 0);
    expect(state.muted, isFalse);
  });

  test('counts only overdue notifications as unopened', () async {
    await cycle(DateTime(2026, 6, 15));

    // Due soon and due today have gone out: neither counts.
    expect(await streakAt(DateTime(2026, 9, 12)), 0);
    // Plus the first two overdue ones.
    expect(await streakAt(DateTime(2026, 9, 25)), 2);
  });

  test(
    'four unopened overdue in a row: the next one goes quiet, then nothing',
    () async {
      await cycle(DateTime(2026, 6, 15));

      // The app wasn't opened at all until after the fourth overdue one.
      final afterFour = await cycle(DateTime(2026, 10, 9));
      expect(afterFour.single.kind, ReminderNotificationKind.goingQuiet);
      expect(afterFour.single.date, DateTime(2026, 10, 15));

      // Once the quiet one has gone out, the rule stops planning anything.
      final afterQuiet = await cycle(DateTime(2026, 10, 16));
      expect(afterQuiet, isEmpty);
      expect(await ledger.isMuted('rule-1', dueDate: due), isTrue);
    },
  );

  group('recordAppOpened', () {
    test('resets every rule\'s streak', () async {
      await cycle(DateTime(2026, 6, 15));
      await cycle(DateTime(2026, 6, 15), ruleId: 'rule-2');
      expect(await streakAt(DateTime(2026, 9, 25)), 2);
      expect(await streakAt(DateTime(2026, 9, 25), ruleId: 'rule-2'), 2);

      await ledger.recordAppOpened(now: DateTime(2026, 9, 25));

      expect(await streakAt(DateTime(2026, 9, 26)), 0);
      expect(await streakAt(DateTime(2026, 9, 26), ruleId: 'rule-2'), 0);
    });

    test('settles earlier deliveries first, so they cannot undo it', () async {
      await cycle(DateTime(2026, 6, 15));

      // Opened on 25 Sep before any reconcile saw the 17 and 24 Sep ones.
      await ledger.recordAppOpened(now: DateTime(2026, 9, 25));

      expect(await streakAt(DateTime(2026, 9, 26)), 0);
    });

    test('an open part-way starts a fresh run of four', () async {
      await cycle(DateTime(2026, 6, 15));
      await ledger.recordAppOpened(now: DateTime(2026, 9, 25));
      final plan = await cycle(DateTime(2026, 9, 25));

      expect(
        plan.where((n) => n.kind == ReminderNotificationKind.overdue),
        hasLength(4),
      );
      expect(plan.last.kind, ReminderNotificationKind.goingQuiet);
      expect(plan.last.date, DateTime(2026, 10, 29));
    });

    test('still mutes a rule whose quiet one has already gone out', () async {
      await cycle(DateTime(2026, 6, 15));
      await cycle(DateTime(2026, 10, 9)); // plans the quiet one for 15 Oct

      await ledger.recordAppOpened(now: DateTime(2026, 10, 16));

      expect(await ledger.isMuted('rule-1', dueDate: due), isTrue);
    });

    test(
      'drops, without counting, what passed with notifications off',
      () async {
        await cycle(DateTime(2026, 6, 15));
        await cycle(DateTime(2026, 10, 9));

        await ledger.recordAppOpened(
          now: DateTime(2026, 10, 16),
          countDelivered: false,
        );

        expect(await ledger.isMuted('rule-1', dueDate: due), isFalse);
      },
    );
  });

  test('tapping one resets the streak', () async {
    await cycle(DateTime(2026, 6, 15));
    await ledger.recordOpened('rule-1', now: DateTime(2026, 9, 25));

    expect(await streakAt(DateTime(2026, 9, 25)), 0);
  });

  test(
    'a tap counts earlier deliveries first, so they cannot undo it',
    () async {
      await cycle(DateTime(2026, 6, 15));

      // Tapped on 24 Sep before any reconcile saw the 17 and 24 Sep ones.
      await ledger.recordOpened('rule-1', now: DateTime(2026, 9, 24, 9, 5));

      expect(await streakAt(DateTime(2026, 9, 25)), 0);
    },
  );

  test('turning it back on plans a fresh run', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 10, 9));
    await cycle(DateTime(2026, 10, 16));
    expect(await ledger.isMuted('rule-1', dueDate: due), isTrue);

    await ledger.resume('rule-1');

    expect(await ledger.isMuted('rule-1', dueDate: due), isFalse);
    final plan = await cycle(DateTime(2026, 10, 16));
    expect(plan.map((n) => n.kind), [
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.overdue,
      ReminderNotificationKind.goingQuiet,
    ]);
  });

  test('a new due date (service logged) starts the rule over', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 10, 9));
    await cycle(DateTime(2026, 10, 16));

    final nextDue = DateTime(2027, 4, 16);
    final state = await ledger.reconcile(
      'rule-1',
      dueDate: nextDue,
      now: DateTime(2026, 10, 17),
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
      now: DateTime(2026, 10, 16),
      countDelivered: false,
    );

    expect(state.unopenedStreak, 0);
    expect(state.muted, isFalse);
  });

  test('reads as quiet as soon as the quiet one has gone out', () async {
    await cycle(DateTime(2026, 6, 15));
    await cycle(DateTime(2026, 10, 9)); // plans the quiet one for 15 Oct

    expect(
      await ledger.isMuted('rule-1', dueDate: due, now: DateTime(2026, 10, 14)),
      isFalse,
    );
    // No reconcile has run since it fired.
    expect(
      await ledger.isMuted(
        'rule-1',
        dueDate: due,
        now: DateTime(2026, 10, 15, 10),
      ),
      isTrue,
    );
  });

  test('clearing the pending set stops cancelled ones from counting', () async {
    await cycle(DateTime(2026, 6, 15));
    // The rule was cancelled (e.g. became distance-only) with nothing new.
    await ledger.recordScheduled('rule-1', const []);

    expect(await streakAt(DateTime(2026, 10, 16)), 0);
  });

  test('entries stored before only overdue counted still read', () async {
    SharedPreferences.setMockInitialValues({
      'reminder_notifications.rule-1':
          '{"cycle":"2026-09-10","streak":0,"muted":false,"pending":'
          '[{"firesAt":"2026-09-17T09:00:00.000","quiet":false}]}',
    });
    ledger = ReminderNotificationLedger();

    expect(await streakAt(DateTime(2026, 9, 18)), 1);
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
    await broken.recordAppOpened(now: DateTime(2026, 6, 15));
    expect(await broken.isMuted('rule-1', dueDate: due), isFalse);
  });

  group('distance alerts', () {
    Future<bool> claim(
      DistanceAlertStage stage, {
      int dueOdometer = 50000,
      String ruleId = 'rule-1',
    }) => ledger.claimDistanceAlert(
      ruleId,
      dueOdometer: dueOdometer,
      stage: stage,
    );

    test('each stage is news once per cycle', () async {
      expect(await claim(DistanceAlertStage.approaching), isTrue);
      expect(await claim(DistanceAlertStage.approaching), isFalse);

      expect(await claim(DistanceAlertStage.passed), isTrue);
      expect(await claim(DistanceAlertStage.passed), isFalse);
    });

    test('an earlier stage after a later one is not news', () async {
      // Straight past due, then a downward correction.
      expect(await claim(DistanceAlertStage.passed), isTrue);
      expect(await claim(DistanceAlertStage.approaching), isFalse);
    });

    test('logging the service starts the cycle over', () async {
      await claim(DistanceAlertStage.passed);

      expect(
        await claim(DistanceAlertStage.approaching, dueOdometer: 60000),
        isTrue,
      );
    });

    test('forgetting a rule drops its alerts too', () async {
      await claim(DistanceAlertStage.approaching);
      await claim(DistanceAlertStage.approaching, ruleId: 'rule-2');

      await ledger.forgetAllExcept({'rule-2'});

      expect(await claim(DistanceAlertStage.approaching), isTrue);
      expect(
        await claim(DistanceAlertStage.approaching, ruleId: 'rule-2'),
        isFalse,
      );
    });

    test('unreachable storage never says news', () async {
      final broken = ReminderNotificationLedger(
        preferences: () async => throw StateError('no storage'),
      );

      expect(
        await broken.claimDistanceAlert(
          'rule-1',
          dueOdometer: 50000,
          stage: DistanceAlertStage.passed,
        ),
        isFalse,
      );
    });
  });
}
