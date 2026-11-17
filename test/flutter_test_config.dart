import 'dart:async';

import 'package:workout_tracker/state/settings_controller.dart';

/// Runs before every test under `test/`. The workout screen's tests were
/// written for its list of every exercise, so they keep it; the focus
/// view's own tests set `WorkoutView.focus` in their preferences.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  WorkoutView.fallback = WorkoutView.list;
  await testMain();
}
