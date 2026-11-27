import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Runs before every test file.
///
/// Gives each test an empty in-memory SharedPreferences, so code that keeps
/// small bits of device state there (review prompts, reminder notification
/// history) works under the test runner instead of hitting a platform channel
/// that has no implementation. Tests that care about stored values still set
/// their own with `SharedPreferences.setMockInitialValues`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SharedPreferences.setMockInitialValues({});
  await testMain();
}
