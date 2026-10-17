// Pro's periodized blocks on screen: Strength Wave in the picker only once
// Pro is on sale (Pro opens without it), and in Routines a running 5/3/1's
// "Raise training maxes" and, once the deload is done, its Cycle done card;
// and the summary of the cycle's last deload day, free or Pro (F253).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/training_max_raise.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/pro_gate.dart' show ProBadge;
import 'package:workout_tracker/widgets/program_sheets.dart' show TrainingMaxSheet;
import 'package:workout_tracker/widgets/training_max_raise_sheet.dart';

import '../support/builder.dart';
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

Future<List<Routine>> _install531(AppHarness app, {int daysAgo = 30}) async {
  final installed = await ProgramInstaller(routines: app.routines, findExercise: app.library.find, prefetch: (_) async {})
      .install(StarterPrograms.fiveThreeOne, WeightUnit.kg,
          now: DateTime.now().subtract(Duration(days: daysAgo)),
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
    expect(find.text('Hypertrophy PPL', skipOffstage: false), findsNothing);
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

  testWidgets('on sale: Hypertrophy PPL is with Strength Wave under Periodized blocks, PRO; free opens Pro',
      (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
    _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await _showAllPlans(tester);
    final tile = find.text('Hypertrophy PPL');
    await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Periodized blocks')).dy, lessThan(tester.getTopLeft(tile).dy));
    expect(tester.getTopLeft(find.text('Strength Wave')).dy, lessThan(tester.getTopLeft(tile).dy));
    expect(find.descendant(of: find.ancestor(of: tile, matching: find.byType(Column)).first, matching: find.byType(ProBadge)),
        findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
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
    // Beside the free Training maxes, the worked-out raise says it is Pro's.
    expect(find.text('Training maxes'), findsOneWidget);
    expect(find.descendant(of: find.ancestor(of: find.text('Raise training maxes'), matching: find.byType(Row)),
        matching: find.byType(ProBadge)), findsOneWidget);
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

  // Cycles follow one another (TrainingMaxRaise.lastCycleEnd), as on Home and
  // the summary: the card isn't there for good from the first cycle on.
  testWidgets('with Pro, a lifter who never raises sees the card once a cycle, through its first week',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final days = await _install531(app, daysAgo: 40);
    var ago = 39;
    Future<void> log(Iterable<Routine> routines) async {
      for (final r in routines) {
        await _logDay(app, r, daysAgo: ago--);
      }
      await app.history.load();
      await tester.pumpAndSettle();
    }

    await _openRoutines(tester);
    await log(days);
    expect(find.text('Cycle done'), findsOneWidget, reason: 'the first cycle is done');
    await log(days.take(3));
    expect(find.text('Cycle done'), findsOneWidget, reason: 'still W1: W1 Press is up next');
    await log(days.skip(3).take(1));
    expect(find.text('Cycle done'), findsNothing, reason: 'W2 up next: the next cycle is under way');
    await log(days.skip(4));
    expect(find.text('Cycle done'), findsOneWidget, reason: 'the second cycle is done');
    expect(find.text('Review the training maxes'), findsOneWidget);
  });

  // F253: the summary of the deload day that ends the cycle says so, for
  // free lifters too, where the lifter is when the app knows.
  group("the summary of the cycle's last deload day", () {
    Future<(AppHarness, List<Routine>, String)> finishCycle(WidgetTester tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary);
      final days = await _install531(app);
      final deload = days.where((r) => r.name.contains('Deload')).toList();
      for (final (i, r) in deload.indexed) {
        await _logDay(app, r, daysAgo: 4 - i);
      }
      await app.history.load();
      final last = app.history.sessions.firstWhere((s) => s.routineId == deload.last.id);
      return (app, days, last.id);
    }

    Future<void> openSummary(WidgetTester tester, String sessionId) async {
      _nav(tester).pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(sessionId)).ignore();
      await tester.pumpAndSettle();
    }

    double tm(AppHarness app, List<Routine> days, String name) =>
        app.routines.itemsFor(days.singleWhere((r) => r.name == name).id).first.trainingMaxKg!;

    testWidgets("free: Cycle done, in the lifter's unit; Review is the training max sheet, by hand",
        (tester) async {
      final (app, days, last) = await finishCycle(tester);
      await openSummary(tester, last);
      final line = find.ancestor(of: find.text('Cycle done'), matching: find.byType(CycleDoneLine));
      expect(line, findsOneWidget);
      expect(find.descendant(of: line, matching: find.textContaining('about 2.5 kg on upper-body lifts, 5 kg on lower')),
          findsOneWidget);
      await tester.ensureVisible(find.text('Review the training maxes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review the training maxes'));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsNothing, reason: 'a free lifter changes them by hand');
      expect(find.text('Next cycle'), findsOneWidget);
      expect(find.text('120 kg'), findsOneWidget, reason: "this cycle's squat");
      await tester.tap(find.text('120 kg'));
      await tester.pumpAndSettle();
      await enterNumber(tester, '125');
      await tester.tap(find.text('Start the next cycle'));
      await tester.pumpAndSettle();
      expect(tm(app, days, '5/3/1 W1 Squat'), 125);
      expect(tm(app, days, '5/3/1 Deload Squat'), 125);
      expect(tm(app, days, '5/3/1 W2 Press'), 50, reason: 'the others as they were');
      expect(find.text('Cycle done'), findsNothing, reason: 'the next cycle has begun');
    });

    testWidgets('Keep these maxes starts the next cycle on them; a W1 day says nothing', (tester) async {
      final (app, days, last) = await finishCycle(tester);
      await openSummary(tester, last);
      await tester.ensureVisible(find.text('Keep these maxes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep these maxes'));
      await tester.pumpAndSettle();
      expect(find.text('Cycle done'), findsNothing);
      expect(tm(app, days, '5/3/1 W1 Squat'), 120);
      _nav(tester).pop();
      await tester.pumpAndSettle();

      await _logDay(app, days.firstWhere((r) => r.name.contains('W1')), daysAgo: 0);
      await app.history.load();
      await openSummary(tester, app.history.sessions.first.id);
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(find.text('Cycle done'), findsNothing);
    });

    // D1: the summary is a place upsells never show. A free lifter's own
    // program (no starter template) with training maxes, once Pro is on
    // sale: Review is the sheet by hand there too, never the Pro screen.
    testWidgets("on sale, free, the lifter's own program: Review is the training max sheet, never Pro",
        (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
      final days = await _install531(app);
      final own = await app.routines.createProgram('My 5/3/1', [for (final d in days) d.id],
          now: DateTime.now().subtract(const Duration(days: 30)));
      expect(StarterPrograms.byId(own.templateId), isNull, reason: 'its own, not a starter program');
      final deload = days.where((r) => r.name.contains('Deload')).toList();
      for (final (i, r) in deload.indexed) {
        await _logDay(app, r, daysAgo: 4 - i);
      }
      await app.history.load();
      await openSummary(tester, app.history.sessions.firstWhere((s) => s.routineId == deload.last.id).id);
      await tester.ensureVisible(find.text('Review the training maxes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review the training maxes'));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsNothing);
      expect(find.byType(TrainingMaxSheet), findsOneWidget);
      expect(find.text('Next cycle'), findsOneWidget);
    });

    testWidgets("a training max changed in the builder starts the next cycle too", (tester) async {
      final (app, days, last) = await finishCycle(tester);
      final squat = days.singleWhere((r) => r.name == '5/3/1 W1 Squat');
      openRoutineBuilder(tester.element(find.byType(MainShell)), routine: squat).ignore();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Training max 120 kg'));
      await tester.pumpAndSettle();
      await enterNumber(tester, '125');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(app.training.trainingMaxRaisedAt(squat.programId!), isNotNull);
      await openSummary(tester, last);
      expect(find.text('Cycle done'), findsNothing);
    });
  });

  // F253: Home's Up next says so while the next day is W1, until a
  // training max changes: the lifter who goes Summary › Home › Start never
  // sees Routines.
  group("Home's Up next after a cycle", () {
    final hint = find.text('Cycle done: raise your training maxes');

    testWidgets('free: W1 says Cycle done; the hint is the sheet, and a raise ends it', (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary);
      final days = await _install531(app);
      await tester.pumpAndSettle();
      expect(find.text('5/3/1 W1 Squat'), findsOneWidget);
      expect(hint, findsNothing, reason: 'no cycle yet');
      for (final (i, r) in days.where((r) => r.name.contains('Deload')).indexed) {
        await _logDay(app, r, daysAgo: 4 - i);
      }
      await app.history.load();
      await tester.pumpAndSettle();
      expect(find.text('5/3/1 W1 Squat'), findsOneWidget);
      expect(hint, findsOneWidget);
      await tester.tap(hint);
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsNothing);
      expect(find.text('Next cycle'), findsOneWidget);
      await tester.tap(find.text('120 kg'));
      await tester.pumpAndSettle();
      await enterNumber(tester, '125');
      await tester.tap(find.text('Start the next cycle'));
      await tester.pumpAndSettle();
      expect(app.routines.itemsFor(days.first.id).first.trainingMaxKg, 125);
      expect(hint, findsNothing, reason: 'raised: the next cycle has begun');
    });

    testWidgets('a lifter who never raises hears it once a cycle: its last deload day and the W1 after',
        (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary);
      final days = await _install531(app, daysAgo: 40);
      var ago = 39;
      Future<void> log(Iterable<Routine> routines) async {
        for (final r in routines) {
          await _logDay(app, r, daysAgo: ago--);
        }
        await app.history.load();
        await tester.pumpAndSettle();
      }

      await log(days);
      expect(hint, findsOneWidget, reason: 'W1 after the first cycle');
      await log(days.take(4));
      expect(find.text('5/3/1 W2 Squat'), findsOneWidget);
      expect(hint, findsNothing, reason: 'past W1');
      await log(days.skip(4).take(9));
      final firstDeload = app.history.sessions.first;
      expect(firstDeload.routineId, days[12].id);
      await log(days.skip(13));
      expect(hint, findsOneWidget, reason: 'the second cycle is done, its maxes as they were');

      Future<bool> saysCycleDone(String sessionId) async {
        _nav(tester).pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(sessionId)).ignore();
        await tester.pumpAndSettle();
        final shown = find.byType(CycleDoneLine).evaluate().isNotEmpty && find.text('Cycle done').evaluate().isNotEmpty;
        _nav(tester).pop();
        await tester.pumpAndSettle();
        return shown;
      }

      expect(await saysCycleDone(firstDeload.id), isFalse, reason: "the cycle's first deload day ends nothing");
      expect(await saysCycleDone(app.history.sessions.first.id), isTrue, reason: 'its last one does');
    });
  });

  group("the program's ⋯ Training maxes", () {
    double tm(AppHarness app, List<Routine> days, String name) =>
        app.routines.itemsFor(days.singleWhere((r) => r.name == name).id).first.trainingMaxKg!;

    Future<void> openSheet(WidgetTester tester) async {
      await _openRoutines(tester);
      await tester.tap(find.byTooltip('5/3/1 options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Training maxes'));
      await tester.pumpAndSettle();
    }

    testWidgets('free: all four in one sheet, by hand, written to every day of each lift', (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary);
      final days = await _install531(app);
      await openSheet(tester);
      expect(find.text('Your training maxes'), findsOneWidget);
      expect(find.textContaining('about 2.5 kg on upper-body lifts, 5 kg on lower'), findsOneWidget);
      for (final kg in ['120 kg', '80 kg', '150 kg', '50 kg']) {
        expect(find.text(kg), findsOneWidget);
      }
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.training.trainingMaxRaisedAt(days.first.programId!), isNull,
          reason: 'saved as they were: the cycle goes on');

      await openSheet(tester);
      await tester.tap(find.text('120 kg'));
      await tester.pumpAndSettle();
      await enterNumber(tester, '125');
      await tester.tap(find.text('80 kg'));
      await tester.pumpAndSettle();
      await enterNumber(tester, '85');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsNothing);
      expect([tm(app, days, '5/3/1 W1 Squat'), tm(app, days, '5/3/1 Deload Squat')], [125, 125]);
      expect([tm(app, days, '5/3/1 W2 Bench'), tm(app, days, '5/3/1 W3 Bench')], [85, 85]);
      expect([tm(app, days, '5/3/1 W1 Deadlift'), tm(app, days, '5/3/1 W2 Press')], [150, 50]);
      expect(app.training.trainingMaxRaisedAt(days.first.programId!), isNotNull,
          reason: 'a max changed by hand starts the next cycle, as in the builder');
    });

    testWidgets("in the lifter's unit", (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary);
      await app.settings.setUnit(WeightUnit.lb);
      await _install531(app);
      await openSheet(tester);
      expect(find.textContaining('about 5 lb on upper-body lifts, 10 lb on lower'), findsOneWidget);
      expect(find.text(WeightUnit.lb.format(120)), findsOneWidget);
    });

    testWidgets('Pro has its raise instead', (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true);
      app.billing.grantLifetime();
      await app.pro.refresh();
      await _install531(app);
      await _openRoutines(tester);
      await tester.tap(find.byTooltip('5/3/1 options'));
      await tester.pumpAndSettle();
      expect(find.text('Raise training maxes'), findsOneWidget);
      expect(find.text('Training maxes'), findsNothing);
      expect(find.byType(ProBadge), findsNothing, reason: 'Pro needs no PRO');
    });
  });

  test("5/3/1's How it progresses gives one raise in the lifter's unit", () {
    final text = StarterPrograms.fiveThreeOne.howItProgresses;
    expect(TrainingMaxRaise.progressIn(text, WeightUnit.kg), contains('(about 2.5 kg upper, 5 kg lower)'));
    expect(TrainingMaxRaise.progressIn(text, WeightUnit.lb), contains('(about 5 lb upper, 10 lb lower)'));
  });
}
