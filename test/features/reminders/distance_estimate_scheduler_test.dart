import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/core/constants.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/database_holder.dart';
import 'package:ourgarage/data/repositories/providers.dart';
import 'package:ourgarage/features/reminders/odometer_nudge_provider.dart';
import 'package:ourgarage/features/reminders/reminder_notification_scheduler.dart';
import 'package:ourgarage/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_notification_plugin.dart';

/// Estimated-date notifications for distance reminders, end to end through
/// the scheduler with a real database.
///
/// The car reads 40,000 a hundred days ago and 43,000 today: 30 km a day.
void main() {
  late AppDatabase db;
  late FakeNotificationPlugin plugin;
  late ProviderContainer container;
  late ReminderNotificationScheduler scheduler;
  late DateTime now;

  int slot(String ruleId, int slot) =>
      NotificationService.reminderNotificationId(ruleId, slot: slot);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    DatabaseHolder.overrideWith(db);
    plugin = FakeNotificationPlugin();
    container = ProviderContainer(
      overrides: [fakeNotificationServiceOverride(plugin)],
    );
    scheduler = container.read(reminderNotificationSchedulerProvider);

    now = DateTime.now();
    final earlier = now.subtract(const Duration(days: 100));
    await db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: 'v1',
        nickname: 'Blue Civic',
        odometerUnit: 'km',
        odometer: const Value(40000),
        odometerUpdatedAt: Value(earlier),
        createdAt: earlier,
        updatedAt: earlier,
      ),
    );
    await db.vehicleDao.recordReading('v1', 40000, earlier);
  });

  tearDown(() async {
    container.dispose();
    DatabaseHolder.overrideWith(null);
    await db.close();
  });

  /// A rule created a hundred days ago, at 40,000.
  Future<String> rule({int? months, int distance = 10000}) {
    return container
        .read(reminderRuleRepositoryProvider)
        .createRule(
          vehicleId: 'v1',
          type: ServiceType.oilChange,
          intervalMonths: months,
          intervalDistance: distance,
        );
  }

  Future<void> readToday() =>
      db.vehicleDao.updateOdometer('v1', 43000, DateTime.now());

  int daysUntil(int id) {
    final at = plugin.scheduledDates[id]!;
    return DateTime(
      at.year,
      at.month,
      at.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  test(
    'a distance-only rule gets a notification on the estimated day',
    () async {
      final id = await rule();
      await readToday();

      await scheduler.rescheduleAll();

      // Due at 50,000; within 500 of it at 49,500: 6,500 km away, 217 days.
      expect(plugin.scheduledIds, contains(slot(id, 0)));
      expect(daysUntil(slot(id, 0)), inInclusiveRange(216, 217));
    },
  );

  test('one reading is not enough to estimate from', () async {
    // The only reading is the one the car was added with.
    final id = await rule();

    await scheduler.rescheduleAll();

    expect(plugin.scheduledIds, isNot(contains(slot(id, 0))));
  });

  test('once its day has passed it is not planned again', () async {
    final id = await rule();
    await readToday();
    await scheduler.rescheduleAll();
    expect(plugin.scheduledIds, contains(slot(id, 0)));

    // It went out this morning and nobody entered a reading since.
    await container
        .read(reminderNotificationLedgerProvider)
        .recordEstimate(
          id,
          dueOdometer: 50000,
          firesAt: DateTime.now().subtract(const Duration(hours: 1)),
          now: DateTime.now(),
        );
    plugin.scheduledIds.clear();
    await scheduler.rescheduleAll();

    expect(plugin.scheduledIds, isNot(contains(slot(id, 0))));
  });

  group('several reminders on one car', () {
    Future<String> ruleOf(ServiceType type, int distance) {
      return container
          .read(reminderRuleRepositoryProvider)
          .createRule(vehicleId: 'v1', type: type, intervalDistance: distance);
    }

    test('estimates on the same day become one notification', () async {
      final oil = await ruleOf(ServiceType.oilChange, 10000);
      final tyres = await ruleOf(ServiceType.tireRotation, 10000);
      await readToday();

      await scheduler.rescheduleAll();

      expect(plugin.scheduledIds, contains(slot(oil, 0)));
      expect(plugin.scheduledIds, isNot(contains(slot(tyres, 0))));
      expect(
        plugin.scheduledTitles[slot(oil, 0)],
        'Blue Civic: Oil change and tire rotation coming up — about 500 km',
      );

      // Both count as told once it goes out.
      final ledger = container.read(reminderNotificationLedgerProvider);
      final after = plugin.scheduledDates[slot(oil, 0)]!.add(
        const Duration(minutes: 1),
      );
      for (final id in [oil, tyres]) {
        expect(
          await ledger.estimateSent(id, dueOdometer: 50000, now: after),
          isTrue,
        );
      }
    });

    test(
      'a folded rule still gets its estimate once its own day comes',
      () async {
        // Re-planning after a service on the other rule keeps the folded one.
        final oil = await ruleOf(ServiceType.oilChange, 10000);
        final tyres = await ruleOf(ServiceType.tireRotation, 10000);
        await readToday();
        await scheduler.rescheduleAll();

        await container
            .read(reminderRuleRepositoryProvider)
            .markRuleDone(oil, DateTime.now(), 43000);
        await scheduler.rescheduleForRule(oil);

        expect(
          plugin.scheduledTitles[slot(tyres, 0)],
          'Blue Civic: Tire rotation in about 500 km',
        );
      },
    );

    test('estimates on different days stay apart', () async {
      final oil = await ruleOf(ServiceType.oilChange, 10000);
      final tyres = await ruleOf(ServiceType.tireRotation, 8000);
      await readToday();

      await scheduler.rescheduleAll();

      expect(
        plugin.scheduledTitles[slot(oil, 0)],
        'Blue Civic: Oil change in about 500 km',
      );
      expect(
        plugin.scheduledTitles[slot(tyres, 0)],
        'Blue Civic: Tire rotation in about 500 km',
      );
      expect(daysUntil(slot(tyres, 0)), lessThan(daysUntil(slot(oil, 0))));
    });

    test('the monthly nudge skips a day that has an estimate', () async {
      await rule();
      await readToday();
      // Lands the estimate on the nudge's own day: 30 days after today's
      // reading.
      final nudgeDay = DateTime(
        now.year,
        now.month,
        now.day + AppConstants.odometerNudgeIntervalDays,
      );
      await container
          .read(reminderNotificationLedgerProvider)
          .recordEstimate(
            'some-rule',
            dueOdometer: 1,
            firesAt: NotificationService.fireTimeFor(nudgeDay),
            now: DateTime.now(),
          );

      await container.read(odometerNudgeServiceProvider).refreshNudge();

      final nudge =
          plugin.scheduledDates[AppConstants.odometerNudgeNotificationId]!;
      expect(
        DateTime(nudge.year, nudge.month, nudge.day),
        DateTime(
          now.year,
          now.month,
          now.day + 2 * AppConstants.odometerNudgeIntervalDays,
        ),
      );
    });

    test('the nudge keeps its day when no estimate shares it', () async {
      await rule();
      await readToday();

      await container.read(odometerNudgeServiceProvider).refreshNudge();

      final nudge =
          plugin.scheduledDates[AppConstants.odometerNudgeNotificationId]!;
      expect(
        DateTime(nudge.year, nudge.month, nudge.day),
        DateTime(
          now.year,
          now.month,
          now.day + AppConstants.odometerNudgeIntervalDays,
        ),
      );
    });
  });

  test('editing a distance rule leaves the nudge and the tray alone', () async {
    final id = await rule();
    await readToday();
    await scheduler.rescheduleAll();
    await container.read(odometerNudgeServiceProvider).refreshNudge();
    // Something already on screen, from another rule.
    plugin.shown[NotificationService.distanceAlertNotificationId('other')] = (
      'Blue Civic: Tire rotation in 300 km',
      'Tap to plan it.',
    );

    // refreshNudge cancels before it schedules; only what follows counts.
    plugin.cancelledIds.clear();

    await scheduler.rescheduleForRule(id);

    expect(
      plugin.cancelledIds,
      isNot(contains(AppConstants.odometerNudgeNotificationId)),
    );
    expect(
      plugin.shown,
      contains(NotificationService.distanceAlertNotificationId('other')),
    );
    expect(plugin.scheduledIds, contains(slot(id, 0)));
  });

  group('a rule that also counts months', () {
    test('the estimate comes first when it is earlier', () async {
      // Twelve months from today: the dated series starts in about 358 days.
      final id = await rule(months: 12);
      await readToday();

      await scheduler.rescheduleAll();

      expect(daysUntil(slot(id, 0)), inInclusiveRange(216, 217));
      expect(
        daysUntil(slot(id, 1)),
        greaterThan(217),
        reason: 'the dated series keeps its own days',
      );
    });

    test('only the dated series when it comes first', () async {
      // Six months from today: "due soon" in about 175 days, before 217.
      final id = await rule(months: 6);
      await readToday();

      await scheduler.rescheduleAll();

      expect(daysUntil(slot(id, 0)), inInclusiveRange(170, 180));
      // The dated series fills seven slots; an estimate would need an
      // eighth.
      expect(plugin.scheduledIds, contains(slot(id, 6)));
      expect(plugin.scheduledIds, isNot(contains(slot(id, 7))));
    });
  });
}
