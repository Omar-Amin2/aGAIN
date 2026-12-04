// Bodyweight volume where the app shows volume (logging.md §17.4): Home's
// week, a workout's tile in History and its week's line, and Trends' total
// all count the body weight of the workout's day; correcting the weigh-in
// moves them at once, and Settings' "Count body weight in volume" turns it
// off (and travels in a backup, as every `settings.` key does).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/common.dart';
import '../support/harness.dart';

import '../support/history.dart';
import '../support/navigation.dart';
import '../support/workouts.dart';
import '../support/workout_menu.dart';

/// Pull-ups at 1.0 of the body weight, 10 reps today, and an 80 kg
/// weigh-in two days ago.
Future<AppHarness> _pullUps(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  final app = await pumpApp(tester, prefs: prefs, seed: (db) => db.insert('exercises', {
        'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
        'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
      }));
  await app.body.add(
      kind: MeasurementKind.weight, value: 80, measuredAt: DateTime.now().subtract(const Duration(days: 2)));
  final start = DateTime.now().subtract(thisWeeksAgo(app, const Duration(minutes: 70)));
  await app.sessions.insertSession(WorkoutSession(id: 'w', date: start, durationSeconds: 0));
  await app.sessions.insertSet(const SetEntry(
      id: 'w-1', sessionId: 'w', exerciseId: 'pullup', actualReps: 10, actualWeight: 0, setNumber: 1,
    ),
  );
  await app.sessions.finishSession('w', 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
  await tester.pumpAndSettle();
  return app;
}

Finder _stat(String label) => find.ancestor(of: find.text(label), matching: find.byType(StatTile));

/// Home's week line where Home is showing (workout-ui), else the tile.
String _statValue(WidgetTester tester, String label) =>
    homeWeekLifted(tester) ?? tester.widget<StatTile>(_stat(label).first).value;

Future<void> _goTo(WidgetTester tester, AppTab tab) async {
  MainShell.goTo(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first), tab);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home, History and Trends count the body weight of the day; a corrected weigh-in moves them',
      (tester) async {
    final app = await _pullUps(tester);
    expect(_statValue(tester, 'kg lifted'), '800', reason: "Home's week: 80 kg × 10");
    await openProgress(tester, ProgressSegment.history);
      await tapCalendarWorkoutDay(tester, app.history.sessions.single.date);
      expect(
        find.textContaining('800 kg'), findsOneWidget, reason: "the workout's detail total",
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    await openProgress(tester, ProgressSegment.trends);
    expect(_statValue(tester, 'kg lifted'), '800');

    final weighIn = app.body.latest(MeasurementKind.weight)!;
    await app.body.update(weighIn.copyWith(value: 82.5));
    await tester.pumpAndSettle();
    expect(_statValue(tester, 'kg lifted'), '825', reason: 'worked out when read');
    await _goTo(tester, AppTab.home);
    expect(_statValue(tester, 'kg lifted'), '825');
  });

  testWidgets(
    "at 200% on a 360 dp phone History's calendar and Trends fit without overflow", (tester) async {
    tester.view.physicalSize = const Size(360, 640) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _pullUps(tester);
    await openProgress(tester, ProgressSegment.history);
      expect(tester.takeException(), isNull);
      await tapCalendarWorkoutDay(tester, app.history.sessions.single.date);
      expect(find.textContaining('800 kg'), findsOneWidget);
    expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await openProgress(tester, ProgressSegment.trends);
      expect(
        tester.takeException(),
        isNull,
        reason: "the weekly chart's \"800 kg\" and \"this week\"",
      );
    },
  );

  testWidgets('without a weigh-in a pull-up adds only its added weight', (tester,
  ) async {
    final app = await _pullUps(tester);
    await app.body.delete(app.body.latest(MeasurementKind.weight)!.id);
    await tester.pumpAndSettle();
    expect(_statValue(tester, 'kg lifted'), '0');
  });

  testWidgets("Settings' switch turns the body weight off, and is kept", (tester) async {
    final app = await _pullUps(tester);
    await openSettingsGroup(tester, SettingsGroup.body);
    final tile = find.widgetWithText(SwitchListTile, 'Count body weight in volume');
    await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).value, isTrue, reason: 'on by default');
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(app.settings.bodyweightInVolume, isFalse);
    expect(app.prefs.getBool(SettingsController.bodyweightInVolumeKey), isFalse);
    Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false))).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    expect(_statValue(tester, 'kg lifted'), '0');

    // Read again (an erase or a restore reloads it).
    app.settings.reload();
    expect(app.settings.bodyweightInVolume, isFalse);
  });

  testWidgets("Trends' volume captions say whether the body weight is counted, as the switch is", (tester) async {
    final app = await _pullUps(tester);
    await openProgress(tester, ProgressSegment.trends);
    // In the weekly card's (?) sheet, beside how Duration and Sets count.
    Future<void> explain() async {
      await tester.tap(find.byTooltip('How weekly totals are counted'));
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
    }

    await explain();
    expect(find.textContaining('your body weight counted where it is the load'), findsOneWidget);
    expect(find.textContaining('body weight not counted'), findsNothing);
    await close();

    await app.settings.setBodyweightInVolume(false);
    await tester.pumpAndSettle();
    expect(_statValue(tester, 'kg lifted'), '0');
    await explain();
    expect(find.textContaining('body weight not counted, as set in Settings › Body & health'), findsOneWidget);
    expect(find.textContaining('your body weight counted'), findsNothing);
    await close();
  });

  testWidgets('starts off when the preference says so', (tester) async {
    await _pullUps(tester, prefs: {SettingsController.bodyweightInVolumeKey: false});
    expect(_statValue(tester, 'kg lifted'), '0');
  });
}
