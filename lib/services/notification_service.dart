import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../core/constants.dart';

/// Which point in a reminder's life a notification marks.
enum ReminderNotificationKind {
  /// A week before the due date.
  dueSoon,

  /// On the due date.
  dueToday,

  /// Weekly once the due date has passed.
  overdue,

  /// Sent instead of the next reminder after several went unopened; the rule
  /// then stops notifying until the user turns it back on.
  goingQuiet,

  /// When the car's recent pace says a distance reminder is probably close.
  /// An estimate: it asks for a fresh reading, and a tap opens that screen.
  distanceEstimate,
}

/// One OS notification planned for a reminder rule.
class ReminderNotification {
  const ReminderNotification({
    required this.kind,
    required this.date,
    required this.title,
    required this.body,
  });

  final ReminderNotificationKind kind;

  /// The day it fires. Only the date part is used; the notification always
  /// fires at [NotificationService.notificationHour].
  final DateTime date;

  final String title;
  final String body;

  /// The local wall-clock moment this fires at.
  DateTime get firesAt => NotificationService.fireTimeFor(date);
}

/// A reminder rule and the notifications planned for it, in firing order.
///
/// A plain value type so the service never touches drift rows directly.
class ScheduledReminder {
  const ScheduledReminder({
    required this.ruleId,
    required this.vehicleId,
    required this.notifications,
  });

  final String ruleId;
  final String vehicleId;
  final List<ReminderNotification> notifications;
}

/// What a tapped notification asks the app to do.
class NotificationTap {
  const NotificationTap.reminder({required String this.vehicleId, this.ruleId})
    : isOdometerNudge = false;

  /// A tap on the odometer nudge, which belongs to no single vehicle.
  const NotificationTap.odometerNudge()
    : vehicleId = null,
      ruleId = null,
      isOdometerNudge = true;

  /// The vehicle to open. Null for the odometer nudge, which opens the
  /// multi-vehicle update screen instead.
  final String? vehicleId;

  /// The rule that fired, when the tap came from a reminder.
  final String? ruleId;

  /// Whether this tap came from the odometer nudge.
  final bool isOdometerNudge;
}

/// The slice of `flutter_local_notifications` this app actually uses.
///
/// [NotificationService] depends on this rather than the plugin class so the
/// scheduling rules can be tested. The plugin dispatches on
/// `defaultTargetPlatform` before anything reaches a method channel, so under
/// the test runner — neither Android nor iOS — even a mocked channel is never
/// consulted. An interface is the only seam that works.
abstract interface class NotificationPlugin {
  Future<bool?> initialize(
    InitializationSettings settings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  });

  Future<void> zonedSchedule({
    required int id,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? title,
    String? body,
    String? payload,
  });

  /// Shows a notification now.
  Future<void> show({
    required int id,
    required NotificationDetails notificationDetails,
    String? title,
    String? body,
    String? payload,
  });

  Future<void> cancel(int id);

  Future<void> cancelAll();

  Future<NotificationAppLaunchDetails?> getNotificationAppLaunchDetails();

  /// Every notification currently scheduled with the OS.
  ///
  /// Ground truth for the platform's own bookkeeping — in particular, iOS
  /// caps this list at 64 entries, so it is the only reliable way to check
  /// whether that limit is close during multi-vehicle testing.
  Future<List<PendingNotificationRequest>> pendingNotificationRequests();

  /// Notifications delivered and still on screen.
  Future<List<ActiveNotification>> getActiveNotifications();

  /// Asks iOS (or Android 13+) for permission. Null where inapplicable.
  Future<bool?> requestPermissions();

  /// Whether notifications are already allowed, or null when unknowable.
  Future<bool?> areNotificationsEnabled();

  /// Opens this app's notification settings in the system Settings app.
  /// Returns whether anything opened.
  Future<bool> openNotificationSettings();
}

/// [NotificationPlugin] backed by the real plugin.
class FlutterLocalNotificationPlugin implements NotificationPlugin {
  FlutterLocalNotificationPlugin(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;

  @override
  Future<bool?> initialize(
    InitializationSettings settings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  }) {
    return _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: onDidReceiveNotificationResponse,
    );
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
  }) {
    return _plugin.zonedSchedule(
      id: id,
      scheduledDate: scheduledDate,
      notificationDetails: notificationDetails,
      androidScheduleMode: androidScheduleMode,
      title: title,
      body: body,
      payload: payload,
    );
  }

  @override
  Future<void> show({
    required int id,
    required NotificationDetails notificationDetails,
    String? title,
    String? body,
    String? payload,
  }) {
    return _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: notificationDetails,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  @override
  Future<NotificationAppLaunchDetails?> getNotificationAppLaunchDetails() =>
      _plugin.getNotificationAppLaunchDetails();

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() =>
      _plugin.pendingNotificationRequests();

  @override
  Future<List<ActiveNotification>> getActiveNotifications() =>
      _plugin.getActiveNotifications();

  @override
  Future<bool?> requestPermissions() {
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      return ios.requestPermissions(alert: true, badge: true, sound: true);
    }

    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return android?.requestNotificationsPermission() ?? Future.value();
  }

  @override
  Future<bool?> areNotificationsEnabled() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) return android.areNotificationsEnabled();

    // UNUserNotificationCenter.getNotificationSettings, available since
    // iOS 10, so fine on the iOS 15 test iPad. Not-yet-asked reads as false,
    // like denied: either way nothing will be shown.
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      final options = await ios.checkPermissions();
      if (options == null) return null;
      return options.isEnabled || options.isProvisionalEnabled;
    }
    return null;
  }

  @override
  Future<bool> openNotificationSettings() async {
    // iOS 15.4+ lands on the app's Notifications page; 15.0–15.3 fall back,
    // inside the plugin, to the app's own Settings page, which lists
    // Notifications as its first row.
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) return await ios.openAppNotificationSettings() ?? false;

    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.openAppNotificationSettings() ?? false;
    }
    return false;
  }
}

/// Wraps `flutter_local_notifications` for reminder and nudge scheduling.
///
/// Deliberately knows nothing about Riverpod, go_router or the database:
/// callers hand it plain values and listen to [taps] for routing. That keeps
/// the scheduling rules testable without a widget tree.
class NotificationService {
  NotificationService(this._plugin, {String? localTimeZoneName})
    : _localTimeZoneName = localTimeZoneName;

  final NotificationPlugin _plugin;

  /// Overrides the device time zone. Tests pin this; production resolves it
  /// from the device's UTC offset (see [_resolveLocalLocation]).
  final String? _localTimeZoneName;

  final _tapController = StreamController<NotificationTap>.broadcast();

  /// Taps on reminder or nudge notifications, for the app to route on.
  Stream<NotificationTap> get taps => _tapController.stream;

  bool _initialized = false;
  bool _timeZonesReady = false;

  /// The hour of day, in local time, that reminders fire at.
  static const int notificationHour = 9;

  static const AndroidNotificationDetails _androidReminderDetails =
      AndroidNotificationDetails(
        'reminders',
        'Service reminders',
        channelDescription: 'Reminders that a service is coming due.',
        importance: Importance.high,
        priority: Priority.high,
      );

  static const AndroidNotificationDetails _androidNudgeDetails =
      AndroidNotificationDetails(
        'odometer_nudge',
        'Odometer check-ins',
        channelDescription:
            'Occasional prompts to update your odometer so distance-based '
            'reminders stay accurate.',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );

  /// Notification payload/presentation shared by both kinds.
  static const NotificationDetails _reminderDetails = NotificationDetails(
    android: _androidReminderDetails,
    iOS: DarwinNotificationDetails(),
  );

  static const NotificationDetails _nudgeDetails = NotificationDetails(
    android: _androidNudgeDetails,
    iOS: DarwinNotificationDetails(),
  );

  /// Initialises the plugin and the timezone database.
  ///
  /// Deliberately does **not** request iOS permission: every
  /// `request*Permission` flag is off, so calling this on launch shows the user
  /// nothing. The prompt happens in [requestPermissions], called the first time
  /// someone creates a reminder rule and only after an explanatory sheet —
  /// asking cold, before the user knows what notifications are for, tanks the
  /// grant rate and iOS only ever lets you ask once.
  Future<void> init() async {
    if (_initialized) return;

    _ensureTimeZonesReady();

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _plugin.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );

    _initialized = true;
  }

  /// Asks iOS for alert, badge and sound permission.
  ///
  /// Call this only from an explicit user action that has just been explained.
  /// Returns whether permission was granted; null when the platform doesn't
  /// gate notifications this way (Android below 13 grants implicitly).
  Future<bool?> requestPermissions() => _plugin.requestPermissions();

  /// Whether the app may show notifications right now.
  ///
  /// False both when the user declined and when they were never asked. Null
  /// only where the platform can't say.
  Future<bool?> hasPermission() => _plugin.areNotificationsEnabled();

  /// Opens the system Settings page where notifications are switched on.
  Future<bool> openSettings() => _plugin.openNotificationSettings();

  /// Most notifications one rule ever has pending: a distance estimate, due
  /// soon, due today, `ReminderNotificationPlanner.maxUnopened` overdue ones
  /// and the "going quiet" one.
  static const int maxSlotsPerRule = 8;

  /// How many reminder notifications may be pending at once.
  ///
  /// iOS keeps only the 64 soonest; staying under that leaves room for the
  /// odometer nudge. Later ones get scheduled on a future app open.
  static const int maxPendingReminders = 60;

  /// Schedules [reminder]'s notifications at 09:00 local on their dates.
  ///
  /// Anything already in the past is skipped rather than fired immediately.
  /// At most [limit] are scheduled, soonest first. Returns the notifications
  /// actually handed to the OS.
  Future<List<ReminderNotification>> scheduleReminder(
    ScheduledReminder reminder, {
    DateTime? now,
    int? limit,
  }) async {
    _ensureTimeZonesReady();
    final localNow = _localNow(now);
    final scheduled = <ReminderNotification>[];

    final notifications = reminder.notifications.take(maxSlotsPerRule);
    var slot = 0;
    for (final notification in notifications) {
      if (limit != null && scheduled.length >= limit) break;
      final scheduledAt = _atNotificationHour(notification.date);
      if (scheduledAt.isAfter(localNow)) {
        await _plugin.zonedSchedule(
          id: reminderNotificationId(reminder.ruleId, slot: slot),
          scheduledDate: scheduledAt,
          title: notification.title,
          body: notification.body,
          notificationDetails: _reminderDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: jsonEncode(
            notification.kind == ReminderNotificationKind.distanceEstimate
                ? {'odometerEstimate': true, 'vehicleId': reminder.vehicleId}
                : {'vehicleId': reminder.vehicleId, 'ruleId': reminder.ruleId},
          ),
        );
        scheduled.add(notification);
      }
      slot++;
    }

    return scheduled;
  }

  /// Debug-only: schedules a real notification at an exact instant, bypassing
  /// the 09:00 rounding [scheduleReminder] always applies.
  ///
  /// A 6-month or 8000-mile interval can't be waited out by hand, so this
  /// exercises the same plugin call and channel configuration as a normal
  /// reminder while letting a developer pick a fire time seconds away. Guarded
  /// by [kDebugMode] so the call site can never reach a release build; asserts
  /// as a second guard in case that check is ever bypassed.
  Future<int> scheduleDebugTestReminder({
    required String ruleId,
    required String vehicleId,
    required String vehicleNickname,
    required String typeLabel,
    required DateTime fireAt,
  }) async {
    assert(kDebugMode, 'scheduleDebugTestReminder must not run in release');
    _ensureTimeZonesReady();

    final id = reminderNotificationId(ruleId);
    final scheduledAt = tz.TZDateTime.from(fireAt, tz.local);

    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: scheduledAt,
      title: '$vehicleNickname: $typeLabel due',
      body: 'Debug test reminder.',
      notificationDetails: _reminderDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: jsonEncode({'vehicleId': vehicleId, 'ruleId': ruleId}),
    );

    return id;
  }

  /// Cancels every notification pending for [ruleId].
  Future<void> cancelReminder(String ruleId) async {
    await cancelScheduled(ruleId);
    // A distance alert still on screen is out of date once the rule is
    // re-planned (a service logged, the rule deleted or switched off).
    await _plugin.cancel(distanceAlertNotificationId(ruleId));
  }

  /// Cancels [ruleId]'s scheduled notifications only, leaving anything of
  /// its already on screen: for re-planning a rule nobody acted on.
  Future<void> cancelScheduled(String ruleId) async {
    for (var slot = 0; slot < maxSlotsPerRule; slot++) {
      await _plugin.cancel(reminderNotificationId(ruleId, slot: slot));
    }
  }

  /// Cancels everything pending and re-schedules from [reminders].
  ///
  /// Worth calling on app resume: iOS can silently drop pending notifications
  /// after a restore or a forced restart, and there is no event telling us it
  /// happened. Rebuilding the whole set from current state is cheap and makes
  /// the app self-healing rather than quietly stopping reminding anyone.
  ///
  /// Only the [maxPendingReminders] soonest notifications are kept; since a
  /// rule's notifications are in date order, a rule loses its latest ones
  /// first, never one from the middle.
  ///
  /// [odometerNudgeDate] is re-scheduled in the same pass, since cancelling
  /// would otherwise drop it too.
  ///
  /// Returns what was actually scheduled, by rule id.
  Future<Map<String, List<ReminderNotification>>> rescheduleAll(
    Iterable<ScheduledReminder> reminders, {
    DateTime? odometerNudgeDate,
    DateTime? now,
    Set<String> liveDistanceAlerts = const {},
  }) async {
    // Not cancelAll, which would also clear a distance alert shown a moment
    // ago (by the re-plan after a sync, say) before anyone saw it. Every
    // pending id is listed, including ones an older build scheduled.
    // Delivered ones are cleared as cancelAll used to, so opening the app
    // still tidies away what it has answered, except the distance alerts of
    // [liveDistanceAlerts]: rules still close to or past due by distance.
    final keep = {
      for (final ruleId in liveDistanceAlerts)
        distanceAlertNotificationId(ruleId),
    };
    final ids = <int>{
      for (final pending in await _plugin.pendingNotificationRequests())
        pending.id,
      for (final active in await _activeNotifications())
        if (active.id case final id? when !keep.contains(id)) id,
    };
    for (final id in ids) {
      await _plugin.cancel(id);
    }

    final localNow = now ?? DateTime.now();
    final upcoming = [
      for (final reminder in reminders)
        for (final notification in reminder.notifications.take(maxSlotsPerRule))
          if (notification.firesAt.isAfter(localNow)) notification,
    ]..sort((a, b) => a.firesAt.compareTo(b.firesAt));
    final kept = upcoming.take(maxPendingReminders).toSet();

    final scheduled = <String, List<ReminderNotification>>{};
    for (final reminder in reminders) {
      scheduled[reminder.ruleId] = await scheduleReminder(
        ScheduledReminder(
          ruleId: reminder.ruleId,
          vehicleId: reminder.vehicleId,
          notifications: [
            for (final notification in reminder.notifications)
              if (kept.contains(notification)) notification,
          ],
        ),
        now: now,
      );
    }

    if (odometerNudgeDate != null) {
      await scheduleOdometerNudge(odometerNudgeDate, now: now);
    }

    return scheduled;
  }

  /// Shows [alert] for [ruleId] right away.
  ///
  /// Its id sits in a band of its own, so re-planning the rule's scheduled
  /// notifications never touches it. A later alert for the same rule replaces
  /// it on screen rather than stacking.
  Future<void> showDistanceAlert({
    required String ruleId,
    required String vehicleId,
    required String title,
    required String body,
  }) {
    return _plugin.show(
      id: distanceAlertNotificationId(ruleId),
      title: title,
      body: body,
      notificationDetails: _reminderDetails,
      payload: jsonEncode({'vehicleId': vehicleId, 'ruleId': ruleId}),
    );
  }

  /// The id of [ruleId]'s distance alert: above every scheduled slot's band.
  static int distanceAlertNotificationId(String ruleId) {
    return AppConstants.reminderNotificationBase +
        _distanceAlertBand * 1000000 +
        _stableHash(ruleId);
  }

  /// Leaves room for scheduled slots to grow before reaching this band.
  static const int _distanceAlertBand = 20;

  /// What is on screen, or nothing where the platform can't say: clearing
  /// delivered notifications is tidying, never worth failing a re-plan over.
  Future<List<ActiveNotification>> _activeNotifications() async {
    try {
      return await _plugin.getActiveNotifications();
    } on Object catch (error) {
      debugPrint('Could not list delivered notifications: $error');
      return const [];
    }
  }

  /// Schedules the odometer check-in prompt for [nextDate] at 09:00 local.
  ///
  /// This nudge is what makes distance-based reminders work at all: the app
  /// only learns the odometer when the user types it in, so a distance rule
  /// can never fire on its own. Bringing the user back to enter a reading is
  /// the moment those rules get re-evaluated.
  Future<void> scheduleOdometerNudge(
    DateTime nextDate, {
    String title = 'How far have you driven?',
    String body = 'Update your odometer to keep reminders accurate.',
    DateTime? now,
  }) async {
    _ensureTimeZonesReady();
    final scheduledAt = _atNotificationHour(nextDate);
    if (!scheduledAt.isAfter(_localNow(now))) return;

    await _plugin.zonedSchedule(
      id: AppConstants.odometerNudgeNotificationId,
      scheduledDate: scheduledAt,
      title: title,
      body: body,
      notificationDetails: _nudgeDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: jsonEncode({'nudge': true}),
    );
  }

  Future<void> cancelOdometerNudge() {
    return _plugin.cancel(AppConstants.odometerNudgeNotificationId);
  }

  /// How many reminder notifications (not the nudge) are pending with the OS.
  Future<int> pendingReminderCount() async {
    final pending = await _plugin.pendingNotificationRequests();
    return pending
        .where((p) => p.id >= AppConstants.reminderNotificationBase)
        .length;
  }

  /// Every notification currently scheduled with the OS. See
  /// [NotificationPlugin.pendingNotificationRequests].
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() {
    return _plugin.pendingNotificationRequests();
  }

  /// The tap that launched the app from a terminated state, if any.
  ///
  /// Cold-start taps never reach [taps] — the plugin surfaces them here
  /// instead, so the app must check this once during startup routing.
  Future<NotificationTap?> initialTap() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;

    return _decodePayload(details.notificationResponse?.payload);
  }

  /// The notification id for [ruleId]'s notification in [slot].
  ///
  /// Rule ids are uuids but notification ids must be 32-bit ints, so the id is
  /// derived from a stable hash. [String.hashCode] is deliberately avoided:
  /// it is not guaranteed stable across runs, which would strand notifications
  /// scheduled under a previous id. Each slot gets its own million-wide band,
  /// so slots never collide; slot 0 is the id builds before 1.0.10 used.
  static int reminderNotificationId(String ruleId, {int slot = 0}) {
    assert(slot >= 0 && slot < maxSlotsPerRule);
    return AppConstants.reminderNotificationBase +
        slot * 1000000 +
        _stableHash(ruleId);
  }

  /// The local wall-clock moment a notification for [date] fires at.
  static DateTime fireTimeFor(DateTime date) =>
      DateTime(date.year, date.month, date.day, notificationHour);

  /// FNV-1a, folded into a range that leaves room above the base without
  /// overflowing a 32-bit notification id.
  static int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash % 1000000;
  }

  /// Loads the timezone database and pins [tz.local].
  ///
  /// `tz.local` is a late field that throws when read before it is set, so
  /// every entry point that computes a time calls this rather than assuming
  /// [init] ran first — a scheduling call that beats initialisation should not
  /// crash.
  void _ensureTimeZonesReady() {
    if (_timeZonesReady) return;

    tz_data.initializeTimeZones();
    tz.setLocalLocation(_resolveLocalLocation());
    _timeZonesReady = true;
  }

  /// [now] as a wall-clock time in the scheduling zone.
  ///
  /// Compares by wall clock rather than instant: callers pass a plain
  /// [DateTime] meaning "09:00 where the user is", and converting that by
  /// instant would shift the hour by the machine's own UTC offset — making a
  /// reminder that has already passed today look like it is still to come.
  static tz.TZDateTime _localNow(DateTime? now) {
    final value = now ?? DateTime.now();
    return tz.TZDateTime(
      tz.local,
      value.year,
      value.month,
      value.day,
      value.hour,
      value.minute,
      value.second,
    );
  }

  /// [date] at [notificationHour] local time.
  static tz.TZDateTime _atNotificationHour(DateTime date) {
    return tz.TZDateTime(
      tz.local,
      date.year,
      date.month,
      date.day,
      notificationHour,
    );
  }

  void _onNotificationResponse(NotificationResponse response) {
    final tap = _decodePayload(response.payload);
    if (tap != null) _tapController.add(tap);
  }

  static NotificationTap? _decodePayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;

    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) return null;

      // A distance estimate asks for a fresh reading, as the nudge does, so
      // it opens the same screen.
      if (decoded['nudge'] == true || decoded['odometerEstimate'] == true) {
        return const NotificationTap.odometerNudge();
      }

      final vehicleId = decoded['vehicleId'];
      if (vehicleId is! String) return null;

      final ruleId = decoded['ruleId'];
      return NotificationTap.reminder(
        vehicleId: vehicleId,
        ruleId: ruleId is String ? ruleId : null,
      );
    } on FormatException {
      // A payload we can't read shouldn't crash the tap handler; the user just
      // gets the app opened on its default screen.
      return null;
    }
  }

  /// Resolves the device's timezone.
  ///
  /// `timezone` defaults [tz.local] to UTC, which would schedule everything at
  /// 09:00 UTC — wrong for most of the world. There is no IANA zone name
  /// available without an extra plugin, so this picks a zone matching the
  /// device's current UTC offset. That gets the hour right; it can pick a
  /// neighbouring zone with different DST rules, so a caller that knows the
  /// real zone name should pass it to the constructor.
  tz.Location _resolveLocalLocation() {
    final name = _localTimeZoneName;
    if (name != null) return tz.getLocation(name);

    final offset = DateTime.now().timeZoneOffset;
    for (final location in tz.timeZoneDatabase.locations.values) {
      final now = tz.TZDateTime.now(location);
      if (now.timeZoneOffset == offset) return location;
    }

    return tz.UTC;
  }

  Future<void> dispose() => _tapController.close();
}
