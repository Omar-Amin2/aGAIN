// Pro's periodized blocks on screen: Strength Wave in the picker only once
// Pro is on sale (Pro opens without it), and in Routines a running 5/3/1's
// "Raise training maxes" and, once the deload is done, its Cycle done card.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

/// Every plan: already listed when nothing is recommended first.
Future<void> _showAllPlans(WidgetTester tester) async {
  final all = find.textContaining('Show all', skipOffstage: false);
  if (all.evaluate().isEmpty) return;
  await tester.scrollUntilVisible(find.textContaining('Show all'), 200, scrollable: find.byType(Scrollable).last);
  await tester.tap(all);
  await tester.pumpAndSettle();
}

Future<Finder> _wave(WidgetTester tester) async {
  final tile = find.text('Strength Wave');
  await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
  return tile;
}

Future<List<Routine>> _install531(AppHarness app) async {
  final installed = await ProgramInstaller(routines: app.routines, findExercise: app.library.find, prefetch: (_) async {})
      .install(StarterPrograms.fiveThreeOne, WeightUnit.kg,
          now: DateTime.now().subtract(const Duration(days: 30)),
          trainingMaxes: {
        'seed-back-squat': 120,
        'seed-bench-press': 80,
        'fedb-Barbell_Deadlift': 150,
        'seed-overhead-press': 50,
      });
  return installed.days;
}

var _n = 0;
Future<void> _logDay(AppHarness app, Routine routine, {required int daysAgo}) async {
  final id = 'block-${_n++}';
  final start = DateTime.now().subtract(Duration(days: daysAgo));
  await app.sessions.insertSession(
      WorkoutSession(id: id, date: start, durationSeconds: 0, routineId: routine.id, name: routine.name));
  final main = app.routines.itemsFor(routine.id).first;
  await app.sessions.insertSet(SetEntry(
      id: '$id-1', sessionId: id, exerciseId: main.exerciseId, actualReps: 5, actualWeight: 60, setNumber: 1));
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
}

Future<void> _openRoutines(WidgetTester tester) async {
  MainShell.goTo(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      AppTab.routines);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('before Pro is on sale, the picker has no Strength Wave', (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary);
    _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await _showAllPlans(tester);
    expect(find.text('Strength Wave', skipOffstage: false), findsNothing);
  });

  testWidgets('on sale: Strength Wave shows PRO; free opens Pro, with Pro it is chosen', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
    _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await _showAllPlans(tester);
    await tester.tap(await _wave(tester));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);

    _nav(tester).popUntil((r) => r.isFirst);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    final picked = _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await _showAllPlans(tester);
    await tester.tap(await _wave(tester));
    await tester.pumpAndSettle();
    expect(await picked, same(StarterPrograms.strengthWave));
  });

  testWidgets('before sale, a running 5/3/1 has no Raise training maxes', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await _install531(app);
    await _openRoutines(tester);
    await tester.tap(find.byTooltip('5/3/1 options'));
    await tester.pumpAndSettle();
    expect(find.text('Raise training maxes'), findsNothing);
  });

  testWidgets('on sale, free: Raise training maxes opens Pro, and no Cycle done card', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
    final days = await _install531(app);
    for (final (i, r) in days.where((r) => r.name.contains('Deload')).indexed) {
      await _logDay(app, r, daysAgo: 4 - i);
    }
    await app.history.load();
    await _openRoutines(tester);
    expect(find.text('Cycle done'), findsNothing);
    await tester.tap(find.byTooltip('5/3/1 options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Raise training maxes'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets('with Pro, once every deload day is done: Cycle done raises the maxes', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final days = await _install531(app);
    final deload = days.where((r) => r.name.contains('Deload')).toList();
    for (final (i, r) in deload.take(3).indexed) {
      await _logDay(app, r, daysAgo: 4 - i);
    }
    await app.history.load();
    await _openRoutines(tester);
    expect(find.text('Cycle done'), findsNothing, reason: 'one deload day to go');

    await _logDay(app, deload.last, daysAgo: 1);
    await app.history.load();
    await tester.pumpAndSettle();
    expect(find.text('Cycle done'), findsOneWidget);
    await tester.tap(find.text('Review the training maxes'));
    await tester.pumpAndSettle();
    expect(find.text('120 kg → 125 kg'), findsOneWidget);
    expect(find.text('80 kg → 82.5 kg'), findsOneWidget);
    // One more step on the press.
    await tester.tap(find.byTooltip('Raise it').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start the next cycle'));
    await tester.pumpAndSettle();

    double tm(String name) =>
        app.routines.itemsFor(days.singleWhere((r) => r.name == name).id).first.trainingMaxKg!;
    expect(tm('5/3/1 W1 Squat'), 125);
    expect(tm('5/3/1 Deload Bench'), 82.5);
    expect(tm('5/3/1 W3 Deadlift'), 155);
    expect(tm('5/3/1 W2 Press'), 55);
    expect(find.text('Cycle done'), findsNothing, reason: 'raised: the next cycle has begun');
  });
}
