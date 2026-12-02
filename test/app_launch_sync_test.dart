import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/app.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/data/models/service_type.dart';
import 'package:ourgarage/data/repositories/database_holder.dart';
import 'package:ourgarage/services/notification_service.dart';

import 'support/fake_auth_backend.dart';
import 'support/fake_notification_plugin.dart';
import 'support/fake_purchases_api.dart';
import 'support/fake_remote_garage.dart';

const _householdId = 'household-1';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    DatabaseHolder.overrideWith(db);
  });

  tearDown(() async {
    DatabaseHolder.overrideWith(null);
    await db.close();
  });

  testWidgets('a cold launch pulls a rule another member added and schedules '
      'its notification', (tester) async {
    // Created just now on another phone: due in six months, so the
    // notifications it gets are all still ahead.
    final now = DateTime.now().toUtc();
    final remote = FakeRemoteGarage()
      ..seedRemote('vehicle', {
        'id': 'peer-vehicle',
        'household_id': _householdId,
        'nickname': 'Family Wagon',
        'make': null,
        'model': null,
        'year': null,
        'plate': null,
        'odometer': 40000,
        'odometer_unit': 'km',
        'odometer_updated_at': now.toIso8601String(),
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
      })
      ..seedRemote('reminderRule', {
        'id': 'peer-rule',
        'vehicle_id': 'peer-vehicle',
        'type': ServiceType.oilChange.name,
        'custom_type_label': null,
        'interval_months': 6,
        'interval_distance': null,
        'last_done_at': null,
        'last_done_odometer': null,
        'is_active': true,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
      });
    final auth = FakeAuthBackend(alreadySignedIn: true)
      ..householdAlreadyExists = true
      ..existingHouseholdId = _householdId;
    final plugin = FakeNotificationPlugin();

    final ruleIds = {
      for (var slot = 0; slot < NotificationService.maxSlotsPerRule; slot++)
        NotificationService.reminderNotificationId('peer-rule', slot: slot),
    };
    bool scheduled() => plugin.scheduledIds.any(ruleIds.contains);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fakeNotificationServiceOverride(plugin),
          fakePurchaseServiceOverride(),
          fakeAuthServiceOverride(auth),
          fakeRemoteGarageOverride(remote),
        ],
        child: const OurGarageApp(),
      ),
    );

    // No resume event: the launch alone has to sync and then plan.
    for (var i = 0; i < 40 && !scheduled(); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(await db.reminderRuleDao.getRule('peer-rule'), isNotNull);
    expect(scheduled(), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('a reading another member just entered near a distance '
      'reminder raises a notification here', (tester) async {
    final now = DateTime.now().toUtc();
    final remote = FakeRemoteGarage()
      ..seedRemote('vehicle', {
        'id': 'peer-vehicle',
        'household_id': _householdId,
        'nickname': 'Family Wagon',
        'make': null,
        'model': null,
        'year': null,
        'plate': null,
        // Entered on the other phone a moment ago: 400 km to go.
        'odometer': 49600,
        'odometer_unit': 'km',
        'odometer_updated_at': now.toIso8601String(),
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
      })
      ..seedRemote('reminderRule', {
        'id': 'peer-rule',
        'vehicle_id': 'peer-vehicle',
        'type': ServiceType.oilChange.name,
        'custom_type_label': null,
        'interval_months': null,
        'interval_distance': 10000,
        'last_done_at': null,
        'last_done_odometer': null,
        // Never done: counts from the reading when it was created.
        'distance_baseline': 40000,
        'is_active': true,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
      });
    final auth = FakeAuthBackend(alreadySignedIn: true)
      ..householdAlreadyExists = true
      ..existingHouseholdId = _householdId;
    final plugin = FakeNotificationPlugin();
    final alertId = NotificationService.distanceAlertNotificationId(
      'peer-rule',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fakeNotificationServiceOverride(plugin),
          fakePurchaseServiceOverride(),
          fakeAuthServiceOverride(auth),
          fakeRemoteGarageOverride(remote),
        ],
        child: const OurGarageApp(),
      ),
    );

    for (var i = 0; i < 40 && !plugin.shown.containsKey(alertId); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(plugin.shown[alertId]?.$1, 'Family Wagon: Oil change in 400 km');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });
}
