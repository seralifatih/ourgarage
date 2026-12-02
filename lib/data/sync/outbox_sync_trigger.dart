import 'dart:async';

import 'package:flutter/foundation.dart';

/// Pushes local changes soon after they are made, rather than on the next
/// app resume.
///
/// Each change queued in the outbox restarts a short timer; when it runs out,
/// one sync runs for everything queued meanwhile. Someone adding three
/// reminders in a row therefore costs one round trip, not three.
///
/// There is no connectivity check up front: the sync itself is built for no
/// signal — the request fails, the outbox keeps the change, and the next run
/// sends it. Offline, that is one failed request per burst of edits.
class OutboxSyncTrigger {
  OutboxSyncTrigger({
    required Stream<void> enqueued,
    required Future<String?> Function() householdId,
    required Future<void> Function(String householdId) sync,
    this.debounce = const Duration(milliseconds: 2500),
  }) : _enqueued = enqueued,
       _householdId = householdId,
       _sync = sync;

  final Stream<void> _enqueued;

  /// The household to sync with, or null when this device shares nothing.
  final Future<String?> Function() _householdId;
  final Future<void> Function(String householdId) _sync;

  /// How long the outbox has to stay quiet before a sync runs.
  final Duration debounce;

  StreamSubscription<void>? _subscription;
  Timer? _timer;

  void start() {
    _subscription ??= _enqueued.listen((_) {
      _timer?.cancel();
      _timer = Timer(debounce, () => unawaited(_fire()));
    });
  }

  Future<void> _fire() async {
    _timer = null;
    try {
      final householdId = await _householdId();
      if (householdId == null) return;
      await _sync(householdId);
    } on Object catch (error) {
      // Offline, signed out mid-flight: the outbox still holds the change.
      debugPrint('Sync after a local change did not run: $error');
    }
  }

  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    await _subscription?.cancel();
    _subscription = null;
  }
}
