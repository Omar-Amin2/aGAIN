// F69: the builder's unsaved work survives the system ending the app in the
// background. It is kept as the app is hidden, offered on Home after a cold
// start, and saves the rows the builder would have saved; an exercise gone
// since is left out, and a routine changed since is the lifter's call.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/builder_draft_store.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

const _routineId = 'routine-push';
const _bench = 'Barbell Bench Press';

/// Bench with the columns the builder doesn't show; 41.25 kg shows as
/// "41.3", so a draft that kept the shown value would move it.
final _benchItem = RoutineExercise(
  id: 'item-bench',
  routineId: _routineId,
  exerciseId: 'seed-bench-press',
  targetSets: 4,
  targetReps: 8,
  targetWeight: 41.25,
  orderInRoutine: 0,
  restSeconds: 150,
  targetRepsMax: 12,
  targetRpe: 8.5,
  progression: ProgressionRule.doubleProgression,
  warmupSets: 2,
  setRestOverrides: const [null, 180, 120],
  nextRestSeconds: 0,
  supersetGroup: 0,
);

const _pressItem = RoutineExercise(
  id: 'item-press',
  routineId: _routineId,
  exerciseId: 'seed-overhead-press',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 40,
  orderInRoutine: 1,
  restSeconds: 90,
  supersetGroup: 0,
);

/// The app with "Push" (bench and press in a superset, day 1 of a program)
/// open in the builder.
Future<AppHarness> _openPush(WidgetTester tester) async {
  final app = await pumpApp(tester, size: const Size(390, 1300));
  await app.db.db.insert('programs',
      Program(id: 'program', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026)).toMap());
  await app.routines.save(
      Routine(id: _routineId, name: 'Push', createdAt: DateTime(2026), programId: 'program', programDay: 1),
      [_benchItem, _pressItem]);
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(_routineId)));
  await tester.pumpAndSettle();
  return app;
}

/// The phone leaves the app for another one, and the system ends it there:
/// the builder goes without its Save, Discard or Delete.
Future<void> _leaveAndLose(WidgetTester tester) async {
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  for (final state in [...away, ...away.reversed.skip(1), AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
  final builder = ModalRoute.of(tester.element(find.byType(RoutineBuilderScreen)))!;
  tester.state<NavigatorState>(find.byType(Navigator).first).removeRoute(builder);
  await tester.pumpAndSettle();
}

Future<Map<String, Map<String, Object?>>> _items(AppHarness app) async => {
      for (final r in await app.db.db.query('routine_exercises')) r['id'] as String: r,
    };

void main() {
  setUpAll(loadAppFonts);

  testWidgets('edits kept as the app is hidden come back on Home, and save what the builder would have',
      (tester) async {
    final app = await _openPush(tester);
    final before = await _items(app);
    await setWeight(tester, _bench, '45');
    expect(app.settings.builderDraft.draft, isNull, reason: 'an edit writes nothing');

    await _leaveAndLose(tester);
    expect(app.settings.builderDraft.draft?.name, 'Push');
    expect(find.text('Unsaved routine'), findsOneWidget);
    expect(find.text('Push · 2 exercises'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(find.descendant(of: builderCard(_bench), matching: find.text('45')), findsNWidgets(4));
    expect(find.descendant(of: builderCard(_bench), matching: find.text('41.3')), findsNothing);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final after = await _items(app);
    expect(after['item-bench'], {...before['item-bench']!, 'target_weight': 45.0},
        reason: 'the rest plan, rule, RPE and superset kept');
    expect(after['item-press'], before['item-press']);
    expect(app.routines.find(_routineId)!.programId, 'program');
    expect(app.settings.builderDraft.draft, isNull, reason: 'saved: nothing left to offer');
    expect(find.text('Unsaved routine'), findsNothing);
  });

  testWidgets('nothing changed, nothing kept; Discard on Home has Undo', (tester) async {
    final app = await _openPush(tester);
    await _leaveAndLose(tester);
    expect(app.settings.builderDraft.draft, isNull, reason: 'no edits to lose');

    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(_routineId)));
    await tester.pumpAndSettle();
    await setWeight(tester, _bench, '45');
    await _leaveAndLose(tester);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(app.settings.builderDraft.draft, isNull);
    expect(find.text('Unsaved routine'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved routine'), findsOneWidget);
  });

  testWidgets('an exercise gone since is left out; a routine changed since asks, and a copy leaves it as it is',
      (tester) async {
    final app = await _openPush(tester);
    await setWeight(tester, _bench, '45');
    await _leaveAndLose(tester);
    // A workout's progression moved the press while the app was closed,
    // and the draft names an exercise the library no longer has.
    final kept = app.settings.builderDraft.draft!;
    await app.settings.builderDraft.save(BuilderDraft(
      routineId: kept.routineId,
      name: kept.name,
      items: [
        ...kept.items,
        kept.items.last.copyWith(id: 'item-gone', exerciseId: 'gone-exercise', orderInRoutine: 2),
      ],
      isNew: [...kept.isNew, true],
      routineRest: kept.routineRest,
      restFollowsSettings: kept.restFollowsSettings,
      openedAs: kept.openedAs,
      savedAt: kept.savedAt,
    ));
    await app.routines.save(app.routines.find(_routineId)!, [_benchItem, _pressItem.copyWith(targetWeight: 42.5)]);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Push changed since'), findsOneWidget);
    await tester.tap(find.text('Keep as a copy'));
    await tester.pumpAndSettle();
    expect(find.text('New routine'), findsOneWidget, reason: 'a copy is a new routine');
    expect(find.byType(RoutineExerciseCard), findsNWidgets(2), reason: 'the gone exercise left out');
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();

    final copy = app.routines.routines.singleWhere((r) => r.name == 'Push (copy)');
    expect(app.routines.itemsFor(copy.id).map((i) => i.targetWeight), [45, 40]);
    expect(app.routines.itemsFor(_routineId).map((i) => i.targetWeight), [41.25, 42.5],
        reason: "the routine keeps its workout's progression");
    expect(app.settings.builderDraft.draft, isNull);
  });
}
