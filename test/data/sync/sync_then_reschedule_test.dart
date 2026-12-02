import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/sync/sync_then_reschedule.dart';

void main() {
  late List<String> calls;

  setUp(() => calls = []);

  Future<void> reschedule() async => calls.add('reschedule');

  test('re-plans only after the sync has finished', () async {
    final syncDone = Completer<void>();
    final run = syncThenReschedule(
      sync: () async {
        calls.add('sync start');
        await syncDone.future;
        calls.add('sync end');
      },
      reschedule: reschedule,
    );

    await pumpEventQueue();
    expect(calls, ['sync start'], reason: 'nothing planned from stale rows');

    syncDone.complete();
    await run;
    expect(calls, ['sync start', 'sync end', 'reschedule']);
  });

  test('a failed sync still re-plans, so offline keeps reminders', () async {
    await syncThenReschedule(
      sync: () async => throw StateError('offline'),
      reschedule: reschedule,
    );

    expect(calls, ['reschedule']);
  });

  test('a failed re-plan does not escape an unawaited caller', () async {
    await expectLater(
      syncThenReschedule(
        sync: () async {},
        reschedule: () async => throw StateError('plugin gone'),
      ),
      completes,
    );
  });

  test('a sync that hangs does not hold notifications back', () async {
    final never = Completer<void>();
    await syncThenReschedule(
      sync: () => never.future,
      reschedule: reschedule,
      syncTimeout: const Duration(milliseconds: 20),
    );

    expect(calls, ['reschedule']);
  });
}
