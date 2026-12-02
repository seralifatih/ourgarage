import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/database_holder.dart';
import 'package:ourgarage/data/repositories/providers.dart';
import 'package:ourgarage/features/reminders/distance_alert_planner.dart';
import 'package:ourgarage/features/reminders/reminder_notification_scheduler.dart';
import 'package:ourgarage/services/notification_service.dart';

import '../../support/fake_notification_plugin.dart';

/// Distance alerts end to end through the scheduler, with a real database.
///
/// A reading arriving from another household member looks, to this phone,
/// like the vehicle row changing under it with a fresh `odometer_updated_at`
/// — which is what these tests write directly, as the sync merge does.
void main() {
  late AppDatabase db;
  late FakeNotificationPlugin plugin;
  late ProviderContainer container;
  late ReminderNotificationScheduler scheduler;
  late String ruleId;

  final alertId = NotificationService.distanceAlertNotificationId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    DatabaseHolder.overrideWith(db);
    plugin = FakeNotificationPlugin();
    container = ProviderContainer(
      overrides: [fakeNotificationServiceOverride(plugin)],
    );
    scheduler = container.read(reminderNotificationSchedulerProvider);

    final now = DateTime.now();
    await db.vehicleDao.insertVehicle(
      VehiclesCompanion.insert(
        id: 'v1',
        nickname: 'Blue Civic',
        odometerUnit: 'km',
        odometer: const Value(40000),
        odometerUpdatedAt: Value(now.subtract(const Duration(days: 20))),
        createdAt: now,
        updatedAt: now,
      ),
    );
    // Created by this app, so it counts from today's 40,000: due at 50,000.
    ruleId = await container
        .read(reminderRuleRepositoryProvider)
        .createRule(
          vehicleId: 'v1',
          type: ServiceType.oilChange,
          intervalDistance: 10000,
        );
  });

  tearDown(() async {
    container.dispose();
    DatabaseHolder.overrideWith(null);
    await db.close();
  });

  /// The vehicle's reading changes as a pulled row would change it.
  Future<void> readingArrives(int odometer, {DateTime? at}) async {
    final stamp = at ?? DateTime.now();
    await (db.update(db.vehicles)..where((v) => v.id.equals('v1'))).write(
      VehiclesCompanion(
        odometer: Value(odometer),
        odometerUpdatedAt: Value(stamp),
        updatedAt: Value(stamp),
      ),
    );
  }

  test('another member\'s reading near due raises one notification', () async {
    await readingArrives(49600);

    await scheduler.rescheduleAll();

    expect(plugin.shown[alertId(ruleId)], (
      'Blue Civic: Oil change in 400 km',
      'Tap to plan it.',
    ));

    // Every later re-plan (resume, another sync) stays quiet.
    plugin.shown.clear();
    await scheduler.rescheduleAll();
    await scheduler.rescheduleAll();
    expect(plugin.shown, isEmpty);
  });

  test('passing due after the approaching alert raises one more', () async {
    await readingArrives(49600);
    await scheduler.rescheduleAll();
    plugin.shown.clear();

    await readingArrives(50150);
    await scheduler.rescheduleAll();

    expect(plugin.shown[alertId(ruleId)], (
      'Blue Civic: Oil change overdue by 150 km',
      'Already done? Tap to log it.',
    ));
  });

  test('a reading older than three days raises nothing', () async {
    await readingArrives(
      49600,
      at: DateTime.now().subtract(const Duration(days: 4)),
    );

    await scheduler.rescheduleAll();

    expect(plugin.shown, isEmpty);
  });

  test('nothing while the reading is still far from due', () async {
    await readingArrives(45000);

    await scheduler.rescheduleAll();

    expect(plugin.shown, isEmpty);
  });

  test('the phone the reading was typed on gets no notification', () async {
    await db.vehicleDao.updateOdometer('v1', 49600, DateTime.now());

    final claimed = await scheduler.claimDistanceAlerts({'v1'});
    await scheduler.rescheduleAll();

    expect(claimed.map((a) => a.stage), [DistanceAlertStage.approaching]);
    expect(claimed.single.message, 'Blue Civic: 400 km to oil change');
    expect(plugin.shown, isEmpty);
  });

  test('claiming looks only at the vehicles just updated', () async {
    await readingArrives(49600);

    expect(await scheduler.claimDistanceAlerts({'another-car'}), isEmpty);

    // Still news for this phone's next re-plan.
    await scheduler.rescheduleAll();
    expect(plugin.shown, contains(alertId(ruleId)));
  });

  test('an alert goes once someone logs the service', () async {
    await readingArrives(50150);
    await scheduler.rescheduleAll();
    expect(plugin.shown, contains(alertId(ruleId)));

    // Logged on another phone; this one hears of it in the next sync.
    await container
        .read(reminderRuleRepositoryProvider)
        .markRuleDone(ruleId, DateTime.now(), 50150);
    await scheduler.rescheduleAll();

    expect(plugin.shown, isEmpty);
  });

  test('an alert stays while still true, even as the reading ages', () async {
    await readingArrives(49600);
    await scheduler.rescheduleAll();

    await readingArrives(
      49600,
      at: DateTime.now().subtract(const Duration(days: 5)),
    );
    await scheduler.rescheduleAll();

    expect(plugin.shown, contains(alertId(ruleId)));
  });

  test('logging the service starts the rule over', () async {
    await readingArrives(50150);
    await scheduler.rescheduleAll();
    plugin.shown.clear();

    await container
        .read(reminderRuleRepositoryProvider)
        .markRuleDone(ruleId, DateTime.now(), 50150);
    await readingArrives(59700);
    await scheduler.rescheduleAll();

    expect(
      plugin.shown[alertId(ruleId)]?.$1,
      'Blue Civic: Oil change in 450 km',
    );
  });
}
