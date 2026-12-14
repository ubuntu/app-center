import 'dart:async';

import 'test_utils.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // Load the font before any test builds widgets, so the `fontsChange`
  // message it causes doesn't schedule a frame during a test. No binding is
  // initialized here because some tests set up their own.
  await loadUbuntuFont();
  await testMain();
}
