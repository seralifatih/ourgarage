import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/core/constants.dart';
import 'package:ourgarage/services/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

/// One scheduled notification, as the fake plugin saw it.
class _Scheduled {
  _Scheduled({
    required this.id,
    required this.scheduledDate,
    required this.title,
    required this.body,
    required this.payload,
  });

  final int id;
  final tz.TZDateTime scheduledDate;
  final String? title;
  final String? body;
  final String? payload;
}

class _FakePlugin implements NotificationPlugin {
  final scheduled = <_Scheduled>[];
  final cancelled = <int>[];
  int cancelAllCount = 0;
  int initializeCount = 0;
  int requestPermissionsCount = 0;

  /// Records call order, so "cancelAll happened first" is assertable.
  final callOrder = <String>[];

  InitializationSettings? lastSettings;
  DidReceiveNotificationResponseCallback? responseCallback;
  NotificationAppLaunchDetails? launchDetails;
  bool? permissionResult = true;

  @override
  Future<bool?> initialize(
    InitializationSettings settings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  }) async {
    initializeCount++;
    callOrder.add('initialize');
    lastSettings = settings;
    responseCallback = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? title,
    String? body,
    String? payload,
  }) async {
    callOrder.add('zonedSchedule');
    scheduled.add(
      _Scheduled(
        id: id,
        scheduledDate: scheduledDate,
        title: title,
        body: body,
        payload: payload,
      ),
    );
  }

  /// Notifications shown immediately; on screen until cancelled.
  final shown = <_Scheduled>[];

  @override
  Future<void> show({
    required int id,
    required NotificationDetails notificationDetails,
    String? title,
    String? body,
    String? payload,
  }) async {
    callOrder.add('show');
    shown.add(
      _Scheduled(
        id: id,
        scheduledDate: tz.TZDateTime.now(tz.UTC),
        title: title,
        body: body,
        payload: payload,
      ),
    );
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => [
    for (final s in shown) ActiveNotification(id: s.id),
  ];

  @override
  Future<void> cancel(int id) async {
    callOrder.add('cancel');
    cancelled.add(id);
    // Like the platforms: cancelling clears the pending request and anything
    // with that id already on screen.
    scheduled.removeWhere((s) => s.id == id);
    shown.removeWhere((s) => s.id == id);
  }

  @override
  Future<void> cancelAll() async {
    callOrder.add('cancelAll');
    cancelAllCount++;
    scheduled.clear();
    shown.clear();
  }

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async {
    return launchDetails;
  }

  @override
  Future<bool?> requestPermissions() async {
    requestPermissionsCount++;
    callOrder.add('requestPermissions');
    return permissionResult;
  }

  @override
  Future<bool?> areNotificationsEnabled() async => permissionResult;

  int openSettingsCount = 0;

  @override
  Future<bool> openNotificationSettings() async {
    openSettingsCount++;
    return true;
  }

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() {
    return Future.value([
      for (final s in scheduled)
        PendingNotificationRequest(s.id, s.title, s.body, s.payload),
    ]);
  }
}

void main() {
  late _FakePlugin plugin;
  late NotificationService service;

  /// Pinned so expected instants stay readable and the test doesn't depend on
  /// where it runs.
  const zone = 'UTC';

  setUp(() async {
    plugin = _FakePlugin();
    service = NotificationService(plugin, localTimeZoneName: zone);
    await service.init();
  });

  tearDown(() => service.dispose());

  group('init', () {
    test('does not request permission', () async {
      expect(
        plugin.requestPermissionsCount,
        0,
        reason: 'asking on cold start is what tanks the grant rate',
      );
    });

    test('switches off every iOS launch-time permission request', () async {
      // The plugin defaults these to true, so leaving them unset would prompt
      // on launch — the exact behaviour this design avoids.
      final darwin = plugin.lastSettings!.iOS!;
      expect(darwin.requestAlertPermission, isFalse);
      expect(darwin.requestBadgePermission, isFalse);
      expect(darwin.requestSoundPermission, isFalse);
    });

    test('is idempotent', () async {
      await service.init();
      expect(plugin.initializeCount, 1);
    });
  });

  group('scheduleReminder', () {
    ReminderNotification note(
      DateTime date, {
      ReminderNotificationKind kind = ReminderNotificationKind.dueToday,
      String title = 'Blue Civic: Oil change due today',
      String body = "Tap to log it once it's done.",
    }) {
      return ReminderNotification(
        kind: kind,
        date: date,
        title: title,
        body: body,
      );
    }

    Future<List<ReminderNotification>> schedule({
      String ruleId = 'rule-1',
      String vehicleId = 'vehicle-1',
      List<ReminderNotification>? notifications,
      DateTime? now,
      int? limit,
    }) {
      return service.scheduleReminder(
        ScheduledReminder(
          ruleId: ruleId,
          vehicleId: vehicleId,
          notifications: notifications ?? [note(DateTime(2026, 9, 10))],
        ),
        now: now ?? DateTime(2026, 6, 15),
        limit: limit,
      );
    }

    test('schedules at 09:00 local on the date', () async {
      await schedule(notifications: [note(DateTime(2026, 9, 10))]);

      final at = plugin.scheduled.single.scheduledDate;
      expect(at.year, 2026);
      expect(at.month, 9);
      expect(at.day, 10);
      expect(at.hour, 9);
      expect(at.minute, 0);
      expect(at.location.name, zone);
    });

    test('uses the planned title and body', () async {
      await schedule(
        notifications: [
          note(DateTime(2026, 9, 10), title: 'The title', body: 'The body'),
        ],
      );

      expect(plugin.scheduled.single.title, 'The title');
      expect(plugin.scheduled.single.body, 'The body');
    });

    test('gives each notification of a rule its own slot id', () async {
      await schedule(
        ruleId: 'rule-1',
        notifications: [
          note(DateTime(2026, 9, 3)),
          note(DateTime(2026, 9, 10)),
          note(DateTime(2026, 9, 17)),
        ],
      );

      expect(plugin.scheduled.map((s) => s.id), [
        NotificationService.reminderNotificationId('rule-1'),
        NotificationService.reminderNotificationId('rule-1', slot: 1),
        NotificationService.reminderNotificationId('rule-1', slot: 2),
      ]);
      expect(
        plugin.scheduled.first.id,
        greaterThanOrEqualTo(AppConstants.reminderNotificationBase),
      );
    });

    test(
      'fits a full plan: every slot up to the last has its own id',
      () async {
        await schedule(
          ruleId: 'rule-1',
          notifications: [
            for (var i = 0; i < NotificationService.maxSlotsPerRule; i++)
              note(DateTime(2026, 9, 3 + 7 * i)),
          ],
        );

        expect(plugin.scheduled.map((s) => s.id), [
          for (var slot = 0; slot < NotificationService.maxSlotsPerRule; slot++)
            NotificationService.reminderNotificationId('rule-1', slot: slot),
        ]);
      },
    );

    test('carries the vehicle and rule in the payload', () async {
      await schedule(ruleId: 'rule-1', vehicleId: 'vehicle-1');

      final payload =
          jsonDecode(plugin.scheduled.single.payload!) as Map<String, dynamic>;
      expect(payload['vehicleId'], 'vehicle-1');
      expect(payload['ruleId'], 'rule-1');
    });

    test(
      'skips dates already in the past and returns what it scheduled',
      () async {
        final future = note(DateTime(2026, 9, 10));
        final scheduled = await schedule(
          notifications: [note(DateTime(2026, 1, 10)), future],
          now: DateTime(2026, 6, 15),
        );

        expect(scheduled, [future]);
        expect(plugin.scheduled, hasLength(1));
      },
    );

    test('schedules no more than the limit, soonest first', () async {
      final scheduled = await schedule(
        notifications: [
          note(DateTime(2026, 9, 3)),
          note(DateTime(2026, 9, 10)),
          note(DateTime(2026, 9, 17)),
        ],
        limit: 2,
      );

      expect(scheduled.map((n) => n.date), [
        DateTime(2026, 9, 3),
        DateTime(2026, 9, 10),
      ]);
    });

    test('skips today once 09:00 has passed', () async {
      await schedule(
        notifications: [note(DateTime(2026, 6, 15))],
        now: DateTime(2026, 6, 15, 10),
      );

      expect(plugin.scheduled, isEmpty);
    });

    test('still schedules today before 09:00', () async {
      await schedule(
        notifications: [note(DateTime(2026, 6, 15))],
        now: DateTime(2026, 6, 15, 7),
      );

      expect(plugin.scheduled, hasLength(1));
    });
  });

  group('reminderNotificationId', () {
    test('is stable for the same rule id', () {
      expect(
        NotificationService.reminderNotificationId('rule-1'),
        NotificationService.reminderNotificationId('rule-1'),
      );
    });

    test('differs between rule ids', () {
      expect(
        NotificationService.reminderNotificationId('rule-1'),
        isNot(NotificationService.reminderNotificationId('rule-2')),
      );
    });

    test('sits above the base and inside 32 bits', () {
      // Realistic uuids, since that is what rule ids actually are.
      const ids = [
        '3f2504e0-4f89-11d3-9a0c-0305e82c3301',
        '7c9e6679-7425-40de-944b-e07fc1f90ae7',
        '550e8400-e29b-41d4-a716-446655440000',
      ];

      for (final id in ids) {
        final notificationId = NotificationService.reminderNotificationId(id);
        expect(
          notificationId,
          greaterThanOrEqualTo(AppConstants.reminderNotificationBase),
        );
        expect(notificationId, lessThan(1 << 31));
      }
    });

    test('never collides with the odometer nudge id', () {
      const ids = [
        'rule-1',
        'rule-2',
        '3f2504e0-4f89-11d3-9a0c-0305e82c3301',
        '7c9e6679-7425-40de-944b-e07fc1f90ae7',
      ];

      for (final id in ids) {
        expect(
          NotificationService.reminderNotificationId(id),
          isNot(AppConstants.odometerNudgeNotificationId),
        );
      }
    });

    test('spreads a realistic set of uuids without collisions', () {
      final ids = <int>{};
      for (var i = 0; i < 500; i++) {
        ids.add(
          NotificationService.reminderNotificationId(
            '3f2504e0-4f89-11d3-9a0c-0305e82c${i.toString().padLeft(4, '0')}',
          ),
        );
      }

      expect(ids, hasLength(500));
    });
  });

  group('cancelReminder', () {
    test('cancels every slot derived from the rule, and its alert', () async {
      await service.cancelReminder('rule-1');

      expect(plugin.cancelled, [
        for (var slot = 0; slot < NotificationService.maxSlotsPerRule; slot++)
          NotificationService.reminderNotificationId('rule-1', slot: slot),
        NotificationService.distanceAlertNotificationId('rule-1'),
      ]);
    });

    test('slot 0 keeps the id older builds used', () {
      // FNV-1a of "rule-1" folded into the id range, unchanged since 1.0.0,
      // so a notification scheduled before the update is still cancellable.
      expect(
        NotificationService.reminderNotificationId('rule-1', slot: 0),
        NotificationService.reminderNotificationId('rule-1'),
      );
      expect(
        NotificationService.reminderNotificationId('rule-1', slot: 1) -
            NotificationService.reminderNotificationId('rule-1'),
        1000000,
      );
    });
  });

  group('odometer nudge', () {
    test('uses the copy it is given', () async {
      await service.scheduleOdometerNudge(
        DateTime(2026, 7, 1),
        title: 'How many miles now?',
        body: 'Quick odometer update keeps your Blue Civic reminders accurate.',
        now: DateTime(2026, 6, 15),
      );

      final entry = plugin.scheduled.single;
      expect(entry.title, 'How many miles now?');
      expect(
        entry.body,
        'Quick odometer update keeps your Blue Civic reminders accurate.',
      );
    });

    test('schedules at 09:00 under the reserved id', () async {
      await service.scheduleOdometerNudge(
        DateTime(2026, 7, 1),
        now: DateTime(2026, 6, 15),
      );

      final entry = plugin.scheduled.single;
      expect(entry.id, AppConstants.odometerNudgeNotificationId);
      expect(entry.scheduledDate.hour, 9);
      expect(entry.scheduledDate.day, 1);
      expect(entry.scheduledDate.month, 7);
    });

    test('skips a date already past', () async {
      await service.scheduleOdometerNudge(
        DateTime(2026, 1, 1),
        now: DateTime(2026, 6, 15),
      );

      expect(plugin.scheduled, isEmpty);
    });

    test('cancel targets the reserved id', () async {
      await service.cancelOdometerNudge();

      expect(plugin.cancelled, [AppConstants.odometerNudgeNotificationId]);
    });
  });

  group('rescheduleAll', () {
    ScheduledReminder reminder(
      String ruleId,
      DateTime dueDate, {
      int count = 1,
    }) {
      return ScheduledReminder(
        ruleId: ruleId,
        vehicleId: 'vehicle-1',
        notifications: [
          for (var i = 0; i < count; i++)
            ReminderNotification(
              kind: ReminderNotificationKind.dueToday,
              date: dueDate.add(Duration(days: 7 * i)),
              title: 'Blue Civic: Oil change due today',
              body: "Tap to log it once it's done.",
            ),
        ],
      );
    }

    test('clears everything pending before re-scheduling', () async {
      // Left over from an earlier plan, under an id nothing plans any more.
      await plugin.zonedSchedule(
        id: 4242,
        scheduledDate: tz.TZDateTime.utc(2026, 7, 1, 9),
        notificationDetails: const NotificationDetails(),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      plugin.callOrder.clear();

      await service.rescheduleAll([
        reminder('rule-1', DateTime(2026, 9, 10)),
      ], now: DateTime(2026, 6, 15));

      expect(plugin.cancelled, contains(4242));
      expect(plugin.scheduled.map((s) => s.id), isNot(contains(4242)));
      expect(
        plugin.callOrder.indexOf('cancel'),
        lessThan(plugin.callOrder.indexOf('zonedSchedule')),
      );
    });

    Future<void> showAlert(String ruleId) => service.showDistanceAlert(
      ruleId: ruleId,
      vehicleId: 'vehicle-1',
      title: 'Blue Civic: Oil change in 320 km',
      body: 'Tap to plan it.',
    );

    test('keeps a distance alert on screen while it is still true', () async {
      // Shown by the re-plan after a sync; the next re-plan follows at once.
      await showAlert('rule-1');

      await service.rescheduleAll(
        [reminder('rule-1', DateTime(2026, 9, 10))],
        now: DateTime(2026, 6, 15),
        liveDistanceAlerts: {'rule-1'},
      );

      expect(plugin.cancelAllCount, 0);
      expect(plugin.shown.map((s) => s.id), [
        NotificationService.distanceAlertNotificationId('rule-1'),
      ]);
    });

    test('clears delivered notifications that are no longer true', () async {
      // A date reminder that has gone off, and the alert of a rule that has
      // since been serviced.
      await plugin.show(
        id: NotificationService.reminderNotificationId('rule-2'),
        notificationDetails: const NotificationDetails(),
      );
      await showAlert('rule-3');

      await service.rescheduleAll(const [], now: DateTime(2026, 6, 15));

      expect(plugin.shown, isEmpty);
    });

    test('cancelling a rule also clears its distance alert', () async {
      await showAlert('rule-1');

      await service.cancelReminder('rule-1');

      expect(plugin.shown, isEmpty);
    });

    test('schedules one notification per reminder', () async {
      await service.rescheduleAll([
        reminder('rule-1', DateTime(2026, 9, 10)),
        reminder('rule-2', DateTime(2026, 10, 1)),
      ], now: DateTime(2026, 6, 15));

      expect(plugin.scheduled.map((s) => s.id), [
        NotificationService.reminderNotificationId('rule-1'),
        NotificationService.reminderNotificationId('rule-2'),
      ]);
    });

    test('drops reminders whose date has passed', () async {
      await service.rescheduleAll([
        reminder('past', DateTime(2026, 1, 1)),
        reminder('future', DateTime(2026, 9, 10)),
      ], now: DateTime(2026, 6, 15));

      expect(plugin.scheduled.map((s) => s.id), [
        NotificationService.reminderNotificationId('future'),
      ]);
    });

    test('re-schedules the nudge that cancelAll just wiped', () async {
      await service.rescheduleAll(
        [reminder('rule-1', DateTime(2026, 9, 10))],
        odometerNudgeDate: DateTime(2026, 7, 1),
        now: DateTime(2026, 6, 15),
      );

      expect(
        plugin.scheduled.map((s) => s.id),
        contains(AppConstants.odometerNudgeNotificationId),
      );
    });

    test('leaves the nudge unscheduled when none is given', () async {
      await service.rescheduleAll([
        reminder('rule-1', DateTime(2026, 9, 10)),
      ], now: DateTime(2026, 6, 15));

      expect(
        plugin.scheduled.map((s) => s.id),
        isNot(contains(AppConstants.odometerNudgeNotificationId)),
      );
    });

    test('keeps only the soonest notifications under the iOS cap', () async {
      // 20 rules x 4 notifications = 80, well over the cap.
      final scheduled = await service.rescheduleAll([
        for (var i = 0; i < 20; i++)
          reminder('rule-$i', DateTime(2026, 7, 1 + i), count: 4),
      ], now: DateTime(2026, 6, 15));

      expect(
        plugin.scheduled,
        hasLength(NotificationService.maxPendingReminders),
      );
      // The first rule keeps all four; the last loses its latest ones first.
      expect(scheduled['rule-0'], hasLength(4));
      final last = scheduled['rule-19']!;
      expect(last.length, lessThan(4));
      if (last.isNotEmpty) expect(last.first.date, DateTime(2026, 7, 20));
    });

    test('an empty set leaves nothing scheduled', () async {
      await service.rescheduleAll([
        reminder('rule-1', DateTime(2026, 9, 10)),
      ], now: DateTime(2026, 6, 15));

      await service.rescheduleAll(const [], now: DateTime(2026, 6, 15));

      expect(plugin.scheduled, isEmpty);
    });
  });

  group('permissions', () {
    test('are requested only when asked for explicitly', () async {
      expect(plugin.requestPermissionsCount, 0);

      await service.requestPermissions();

      expect(plugin.requestPermissionsCount, 1);
    });

    test('return whatever the platform answered', () async {
      plugin.permissionResult = false;
      expect(await service.requestPermissions(), isFalse);

      plugin.permissionResult = true;
      expect(await service.requestPermissions(), isTrue);
    });

    test('hasPermission reports the platform status, null included', () async {
      plugin.permissionResult = false;
      expect(await service.hasPermission(), isFalse);

      plugin.permissionResult = null;
      expect(await service.hasPermission(), isNull);
    });

    test('openSettings hands off to the platform', () async {
      expect(await service.openSettings(), isTrue);
      expect(plugin.openSettingsCount, 1);
    });
  });

  group('taps', () {
    test('a reminder tap emits its vehicle and rule', () async {
      final tapped = expectLater(
        service.taps,
        emits(
          isA<NotificationTap>()
              .having((t) => t.vehicleId, 'vehicleId', 'vehicle-1')
              .having((t) => t.ruleId, 'ruleId', 'rule-1'),
        ),
      );

      plugin.responseCallback!(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: '{"vehicleId":"vehicle-1","ruleId":"rule-1"}',
        ),
      );

      await tapped;
    });

    test('a nudge tap is recognised and targets no vehicle', () async {
      final tapped = expectLater(
        service.taps,
        emits(
          isA<NotificationTap>()
              .having((t) => t.isOdometerNudge, 'isOdometerNudge', isTrue)
              .having((t) => t.vehicleId, 'vehicleId', isNull),
        ),
      );

      plugin.responseCallback!(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: '{"nudge":true}',
        ),
      );

      await tapped;
    });

    test('a distance estimate opens the odometer screen', () async {
      // Scheduled with its own payload...
      await service.scheduleReminder(
        ScheduledReminder(
          ruleId: 'rule-1',
          vehicleId: 'vehicle-1',
          notifications: [
            ReminderNotification(
              kind: ReminderNotificationKind.distanceEstimate,
              date: DateTime(2026, 9, 10),
              title: 'Blue Civic: Oil change in about 500 km',
              body: 'Estimated from your recent readings.',
            ),
          ],
        ),
        now: DateTime(2026, 6, 15),
      );
      final payload = plugin.scheduled.single.payload!;
      expect(payload, contains('"odometerEstimate":true'));

      // ...which a tap reads as "update the odometer".
      final tapped = expectLater(
        service.taps,
        emits(
          isA<NotificationTap>().having(
            (t) => t.isOdometerNudge,
            'isOdometerNudge',
            isTrue,
          ),
        ),
      );
      plugin.responseCallback!(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: payload,
        ),
      );
      await tapped;
    });

    test('an unreadable payload emits nothing rather than throwing', () async {
      final emitted = <NotificationTap>[];
      final subscription = service.taps.listen(emitted.add);

      plugin.responseCallback!(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: 'not json',
        ),
      );
      plugin.responseCallback!(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: '{"ruleId":"rule-1"}',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(emitted, isEmpty);
      await subscription.cancel();
    });
  });

  group('initialTap', () {
    test('is null when the app did not launch from a notification', () async {
      plugin.launchDetails = const NotificationAppLaunchDetails(false);

      expect(await service.initialTap(), isNull);
    });

    test('returns the tap that launched the app', () async {
      plugin.launchDetails = const NotificationAppLaunchDetails(
        true,
        notificationResponse: NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: '{"vehicleId":"vehicle-9","ruleId":"rule-9"}',
        ),
      );

      final tap = await service.initialTap();
      expect(tap!.vehicleId, 'vehicle-9');
      expect(tap.ruleId, 'rule-9');
    });
  });
}
