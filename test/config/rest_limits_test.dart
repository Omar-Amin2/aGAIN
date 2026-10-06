import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/common.dart';

import '../support/harness.dart';

void main() {
  test('clamp: 0 or less is Off, the rest is held between min and max', () {
    expect(RestLimits.clamp(-5), RestLimits.off);
    expect(RestLimits.clamp(0), RestLimits.off);
    expect(RestLimits.clamp(7), 15);
    expect(RestLimits.clamp(15), 15);
    expect(RestLimits.clamp(100), 100);
    expect(RestLimits.clamp(900), 900);
    expect(RestLimits.clamp(901), 900);
  });

  test('overtime counts up for 5 minutes', () {
    expect(RestLimits.overtimeCap, const Duration(minutes: 5));
  });

  test('every default and preset is a valid, stepped rest', () {
    bool valid(int s) => s >= RestLimits.min && s <= RestLimits.max && s % RestLimits.step == 0;
    expect([RestLimits.fallback, RestLimits.warmup, ...RestLimits.presets].every(valid), isTrue);
    expect(RestLimits.presets, orderedEquals([...RestLimits.presets]..sort()));
    expect(RoutineExercise.defaultRestSeconds, RestLimits.fallback);
  });

  test('the range is the database CHECK, so the UI can never save a rejected rest', () {
    expect(DatabaseHelper.schema.join(),
        contains('CHECK (rest_seconds BETWEEN ${RestLimits.off} AND ${RestLimits.max})'));
  });

  test('the rest timer stays within the limits', () {
    FakeClock().run(() {
      final rest = RestTimerController(defaultSeconds: RestLimits.min);
      addTearDown(rest.dispose);
      expect(rest.defaultSeconds, 15);
      rest.adjust(-RestLimits.step);
      expect((rest.defaultSeconds, rest.isActive), (RestLimits.min, false), reason: 'idle: no ±15 (H7)');

      rest.start(RestLimits.max - 5);
      rest.adjust(RestLimits.step);
      expect(rest.remainingSeconds, RestLimits.max, reason: 'running: no longer than the maximum');
    });
  });

  testWidgets('RestStepper stops at the limits, up to 15:00', (tester) async {
    /// Whether − and + are enabled.
    Future<(bool, bool)> buttonsAt(int seconds) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        home: Scaffold(body: Center(child: RestStepper(seconds: seconds, onChanged: (_) {}))),
      ));
      bool enabled(IconData icon) =>
          tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon)).onPressed != null;
      return (enabled(Icons.remove_rounded), enabled(Icons.add_rounded));
    }

    expect(await buttonsAt(RestLimits.min), (false, true));
    expect(await buttonsAt(600), (true, true), reason: 'the old 10 min cap is gone');
    expect(await buttonsAt(RestLimits.max), (true, false));
    expect(find.text('15:00'), findsOneWidget);
  });
}
