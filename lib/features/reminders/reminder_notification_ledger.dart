import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/notification_service.dart';
import 'distance_alert_planner.dart';

/// Where a rule's notifications stand: how many went unopened in a row, and
/// whether it has gone quiet.
class ReminderNotificationState {
  const ReminderNotificationState({
    required this.unopenedStreak,
    required this.muted,
  });

  static const fresh = ReminderNotificationState(
    unopenedStreak: 0,
    muted: false,
  );

  final int unopenedStreak;
  final bool muted;
}

/// Remembers, per reminder rule, which notifications were handed to the OS
/// and whether the user opened them.
///
/// Local notifications report no delivery, so delivery is inferred: a
/// notification that was scheduled and whose time has passed went out. Only
/// overdue ones count towards the streak. Opening the app in any way resets
/// every rule's streak ([recordAppOpened]), as does tapping a notification.
///
/// State belongs to one due-date cycle. Logging a service moves the due date,
/// which starts the rule over — a reminder that went quiet before the last oil
/// change shouldn't stay quiet for the next one.
///
/// Device-local on purpose: whether this phone's notifications get opened says
/// nothing about another household member's.
///
/// Never throws. If storage can't be reached, every rule reads as fresh and
/// writes are dropped: a reminder that never goes quiet is a far smaller
/// failure than one that never gets scheduled.
class ReminderNotificationLedger {
  ReminderNotificationLedger({
    Future<SharedPreferences> Function() preferences =
        SharedPreferences.getInstance,
  }) : _preferences = preferences;

  final Future<SharedPreferences> Function() _preferences;

  static const String _keyPrefix = 'reminder_notifications.';

  /// Distance alerts already given, per rule; see [claimDistanceAlert].
  static const String _distancePrefix = 'distance_alerts.';

  /// Distance estimate notifications, per rule; see [estimateSent].
  static const String _estimatePrefix = 'distance_estimates.';

  /// Runs [action] against storage, or returns [fallback] if that fails.
  Future<T> _guarded<T>(
    T fallback,
    Future<T> Function(SharedPreferences prefs) action,
  ) async {
    try {
      return await action(await _preferences());
    } on Object catch (error) {
      debugPrint('Reminder notification ledger unavailable: $error');
      return fallback;
    }
  }

  /// Counts what has gone out since the last call and returns the state for
  /// the cycle due on [dueDate].
  ///
  /// With [countDelivered] false (notifications are switched off), what has
  /// passed is dropped without counting: nobody could have opened it.
  Future<ReminderNotificationState> reconcile(
    String ruleId, {
    required DateTime dueDate,
    required DateTime now,
    bool countDelivered = true,
  }) {
    return _guarded(ReminderNotificationState.fresh, (prefs) async {
      var entry = _read(prefs, ruleId);
      if (entry == null || entry.cycle != _cycleKey(dueDate)) {
        entry = _Entry(cycle: _cycleKey(dueDate));
      }
      entry.consumeDelivered(now, count: countDelivered);
      await _write(prefs, ruleId, entry);
      return ReminderNotificationState(
        unopenedStreak: entry.streak,
        muted: entry.muted,
      );
    });
  }

  /// Records which notifications are now pending for [ruleId], replacing the
  /// previous set (rescheduling cancels it).
  Future<void> recordScheduled(
    String ruleId,
    List<ReminderNotification> scheduled,
  ) {
    return _guarded<void>(null, (prefs) async {
      final entry = _read(prefs, ruleId);
      if (entry == null) return;
      entry.pending = [
        for (final notification in scheduled)
          _Pending(
            firesAt: notification.firesAt,
            quiet: notification.kind == ReminderNotificationKind.goingQuiet,
            counts: notification.kind == ReminderNotificationKind.overdue,
          ),
      ];
      await _write(prefs, ruleId, entry);
    });
  }

  /// Records that the user opened one of [ruleId]'s notifications.
  ///
  /// Whatever went out before now is counted first, so a delivery processed
  /// late can't land after the reset and undo it.
  Future<void> recordOpened(String ruleId, {required DateTime now}) {
    return _guarded<void>(null, (prefs) async {
      final entry = _read(prefs, ruleId);
      if (entry == null) return;
      entry
        ..consumeDelivered(now)
        ..streak = 0;
      await _write(prefs, ruleId, entry);
    });
  }

  /// Records that the user opened the app, by any route: every rule's
  /// streak starts over.
  ///
  /// What already went out is settled first, so a quiet notification that
  /// has fired still mutes its rule, and nothing delivered before this open
  /// can be counted after it. With [countDelivered] false (notifications are
  /// switched off), passed ones are dropped instead.
  Future<void> recordAppOpened({
    required DateTime now,
    bool countDelivered = true,
  }) {
    return _guarded<void>(null, (prefs) async {
      for (final key in prefs.getKeys().toList()) {
        if (!key.startsWith(_keyPrefix)) continue;
        final ruleId = key.substring(_keyPrefix.length);
        final entry = _read(prefs, ruleId);
        if (entry == null) continue;
        entry
          ..consumeDelivered(now, count: countDelivered)
          ..streak = 0;
        await _write(prefs, ruleId, entry);
      }
    });
  }

  /// Turns notifications for [ruleId] back on after it went quiet.
  Future<void> resume(String ruleId) {
    return _guarded<void>(null, (prefs) async {
      final entry = _read(prefs, ruleId);
      if (entry == null) return;
      entry
        ..muted = false
        ..streak = 0
        ..pending = [];
      await _write(prefs, ruleId, entry);
    });
  }

  /// Whether [ruleId] has gone quiet for the cycle due on [dueDate].
  ///
  /// Also true once the going-quiet notification's time has passed, even if
  /// no reschedule has counted it yet, so the app never lags behind what the
  /// user was just told.
  Future<bool> isMuted(
    String ruleId, {
    required DateTime dueDate,
    DateTime? now,
  }) {
    return _guarded(false, (prefs) async {
      final entry = _read(prefs, ruleId);
      if (entry == null || entry.cycle != _cycleKey(dueDate)) return false;
      final asOf = now ?? DateTime.now();
      return entry.muted ||
          entry.pending.any((p) => p.quiet && !p.firesAt.isAfter(asOf));
    });
  }

  /// Records that [ruleId] reached [stage] in the cycle due at [dueOdometer],
  /// and returns whether that is news on this device.
  ///
  /// True the first time a stage is reached in a cycle, and for passed
  /// after approaching; false for anything already recorded, including an
  /// earlier stage after a later one. A new [dueOdometer] (the service was
  /// logged) starts over. When storage can't be reached this answers false:
  /// a missed alert beats one repeated on every re-plan.
  Future<bool> claimDistanceAlert(
    String ruleId, {
    required int dueOdometer,
    required DistanceAlertStage stage,
  }) {
    return _guarded(false, (prefs) async {
      final key = '$_distancePrefix$ruleId';
      final raw = prefs.getString(key);
      if (raw != null) {
        try {
          final stored = jsonDecode(raw) as Map<String, dynamic>;
          if (stored['due'] == dueOdometer &&
              (stored['stage'] as int) >= stage.index) {
            return false;
          }
        } on Object {
          // Unreadable: treat as nothing recorded.
        }
      }
      await prefs.setString(
        key,
        jsonEncode({'due': dueOdometer, 'stage': stage.index}),
      );
      return true;
    });
  }

  /// Whether [ruleId]'s estimate notification for the cycle due at
  /// [dueOdometer] has already gone out by [now].
  ///
  /// One per cycle: an estimate whose day has passed without a fresh reading
  /// would otherwise be planned again for the next morning, every morning.
  /// When storage can't be reached this answers true, for the same reason.
  Future<bool> estimateSent(
    String ruleId, {
    required int dueOdometer,
    required DateTime now,
  }) {
    return _guarded(true, (prefs) async {
      final stored = _readEstimate(prefs, ruleId);
      return stored != null &&
          stored.due == dueOdometer &&
          !stored.firesAt.isAfter(now);
    });
  }

  /// Records what became of [ruleId]'s estimate in this re-plan: scheduled
  /// for [firesAt], or (null) not scheduled. A record of one that has
  /// already gone out is kept either way; only a pending one that is no
  /// longer scheduled is dropped.
  Future<void> recordEstimate(
    String ruleId, {
    required int? dueOdometer,
    required DateTime? firesAt,
    required DateTime now,
  }) {
    return _guarded<void>(null, (prefs) async {
      final key = '$_estimatePrefix$ruleId';
      if (firesAt != null && dueOdometer != null) {
        await prefs.setString(
          key,
          jsonEncode({
            'due': dueOdometer,
            'firesAt': firesAt.toIso8601String(),
          }),
        );
        return;
      }
      final stored = _readEstimate(prefs, ruleId);
      if (stored != null && stored.firesAt.isAfter(now)) {
        await prefs.remove(key);
      }
    });
  }

  /// The days an estimate is scheduled for after [now], across all rules.
  ///
  /// The odometer nudge steps aside on these: the estimate already asks for
  /// a reading and opens the same screen. Empty when storage can't be
  /// reached, which at worst means one extra prompt.
  Future<Set<DateTime>> estimateDays({required DateTime now}) {
    return _guarded(const <DateTime>{}, (prefs) async {
      return {
        for (final key in prefs.getKeys())
          if (key.startsWith(_estimatePrefix))
            if (_readEstimate(prefs, key.substring(_estimatePrefix.length))
                case final stored? when stored.firesAt.isAfter(now))
              DateTime(
                stored.firesAt.year,
                stored.firesAt.month,
                stored.firesAt.day,
              ),
      };
    });
  }

  static ({int due, DateTime firesAt})? _readEstimate(
    SharedPreferences prefs,
    String ruleId,
  ) {
    final raw = prefs.getString('$_estimatePrefix$ruleId');
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return (
        due: json['due'] as int,
        firesAt: DateTime.parse(json['firesAt'] as String),
      );
    } on Object {
      return null;
    }
  }

  /// Drops everything kept for [ruleId].
  Future<void> forget(String ruleId) {
    return _guarded<void>(null, (prefs) async {
      await prefs.remove('$_keyPrefix$ruleId');
      await prefs.remove('$_distancePrefix$ruleId');
      await prefs.remove('$_estimatePrefix$ruleId');
    });
  }

  /// Drops state for every rule not in [ruleIds], e.g. deleted ones.
  Future<void> forgetAllExcept(Set<String> ruleIds) {
    return _guarded<void>(null, (prefs) async {
      for (final key in prefs.getKeys().toList()) {
        final prefix = [
          _keyPrefix,
          _distancePrefix,
          _estimatePrefix,
        ].where(key.startsWith).firstOrNull;
        if (prefix == null) continue;
        if (ruleIds.contains(key.substring(prefix.length))) continue;
        await prefs.remove(key);
      }
    });
  }

  static String _cycleKey(DateTime dueDate) => DateTime.utc(
    dueDate.year,
    dueDate.month,
    dueDate.day,
  ).toIso8601String().substring(0, 10);

  static _Entry? _read(SharedPreferences prefs, String ruleId) {
    final raw = prefs.getString('$_keyPrefix$ruleId');
    if (raw == null) return null;
    try {
      return _Entry.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      // Unreadable state just starts the rule over.
      return null;
    }
  }

  static Future<void> _write(
    SharedPreferences prefs,
    String ruleId,
    _Entry entry,
  ) {
    return prefs.setString('$_keyPrefix$ruleId', jsonEncode(entry.toJson()));
  }
}

class _Entry {
  _Entry({
    required this.cycle,
    this.streak = 0,
    this.muted = false,
    List<_Pending>? pending,
  }) : pending = pending ?? [];

  factory _Entry.fromJson(Map<String, dynamic> json) => _Entry(
    cycle: json['cycle'] as String,
    streak: json['streak'] as int,
    muted: json['muted'] as bool,
    pending: [
      for (final item in json['pending'] as List<dynamic>)
        _Pending.fromJson(item as Map<String, dynamic>),
    ],
  );

  final String cycle;
  int streak;
  bool muted;
  List<_Pending> pending;

  /// Moves every pending notification whose time has passed into the counts,
  /// or just drops them when [count] is false.
  void consumeDelivered(DateTime now, {bool count = true}) {
    final delivered = pending.where((p) => !p.firesAt.isAfter(now)).toList()
      ..sort((a, b) => a.firesAt.compareTo(b.firesAt));
    for (final notification in count ? delivered : const <_Pending>[]) {
      if (notification.quiet) {
        muted = true;
      } else if (notification.counts) {
        streak++;
      }
    }
    pending.removeWhere(delivered.contains);
  }

  Map<String, dynamic> toJson() => {
    'cycle': cycle,
    'streak': streak,
    'muted': muted,
    'pending': [for (final p in pending) p.toJson()],
  };
}

class _Pending {
  const _Pending({
    required this.firesAt,
    required this.quiet,
    required this.counts,
  });

  factory _Pending.fromJson(Map<String, dynamic> json) => _Pending(
    firesAt: DateTime.parse(json['firesAt'] as String),
    quiet: json['quiet'] as bool,
    // Absent in entries written before only overdue ones counted.
    counts: json['counts'] as bool? ?? !(json['quiet'] as bool),
  );

  /// Local wall-clock time, stored without a zone like the [DateTime] it came
  /// from.
  final DateTime firesAt;
  final bool quiet;

  /// Whether going out unopened adds to the streak (overdue ones only).
  final bool counts;

  Map<String, dynamic> toJson() => {
    'firesAt': firesAt.toIso8601String(),
    'quiet': quiet,
    'counts': counts,
  };
}
