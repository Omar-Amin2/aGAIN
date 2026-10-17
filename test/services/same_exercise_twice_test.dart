// The same exercise twice in one workout (P7, hevy-reference §2.11, H10):
// cards keyed by (exercise, occurrence). Each card logs its sets with its
// occurrence, comes back as its own card on resume (with and without the
// kept tables), keeps its own rest edits (`exercise:<id>#<occ>`), lines up
// with the same card of last time (PREVIOUS and prefill), is measured
// against the exercise's records with the other card's sets, and travels
// through our full CSV export and re-import as two cards. A routine with
// the exercise twice has each item on its own card: the score and the
// change set match (exercise, occurrence), so a change touches only the
// item whose card changed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/import/import_service.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/services/workout_summary.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';

import '../support/harness.dart';

const _bench = 'seed-bench-press';
const _squat = 'seed-back-squat';

void main() {
  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late SessionLayoutStore layouts;
  late RestStore rests;
  final routine = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    layouts = SessionLayoutStore(prefs);
    rests = RestStore(prefs);
    helper = await openTestDatabase();
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  // Bench Press twice: heavy, then a back-off.
  const heavy = RoutineExercise(
      id: 'i-heavy', routineId: 'push', exerciseId: _bench, targetSets: 3, targetReps: 5,
      targetWeight: 100, orderInRoutine: 0, restSeconds: 180);
  const backOff = RoutineExercise(
      id: 'i-back-off', routineId: 'push', exerciseId: _bench, targetSets: 3, targetReps: 10,
      targetWeight: 60, orderInRoutine: 1, restSeconds: 90);

  SetRowKey row(int n) => (setNumber: n, side: null);

  /// Logs the next row of [e] at [reps] × [kg].
  Future<SetEntry> log(ActiveSessionController c, SessionExercise e, int reps, double kg) async {
    c.updateDraft(e, reps: reps, weight: kg);
    final out = c.logNext(e)!;
    expect(await out.saved, isNull);
    return out.entry!;
  }

  /// The workout as `resumeWorkout` rebuilds it after the app was closed.
  Future<ActiveSessionController> reopen(ActiveSessionController c,
      {List<RoutineExercise> items = const [], Routine? of, bool withTables = true}) async {
    await c.idle;
    final id = c.session.id;
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: [for (final s in await repo.getAllSets()) if (s.sessionId == id) s],
      routine: of,
      items: items,
      library: library,
      previous: await PreviousPerformance.load(repo, exerciseIds: {_bench}, routineId: of?.id),
      layout: withTables ? layouts.load(id) : null,
      layouts: layouts,
      restPlan: rests.loadSessionPlan(id),
      rests: rests,
    );
  }

  List<(int, int, int)> cardsOf(Iterable<SetEntry> sets) =>
      [for (final s in sets) (s.occurrence, s.setNumber, s.actualReps)];

  test('two Bench cards: each logs on its own card, and both come back through resume, '
      'the finish, our full CSV export and its re-import', () async {
    final c = await ActiveSessionController.start(repo: repo, library: library, layouts: layouts, rests: rests);
    final a = c.addExercise(library[_bench]!);
    final b = c.addExercise(library[_bench]!);
    expect([a.occurrence, b.occurrence], [0, 1], reason: 'the same exercise again is a card of its own');
    expect(identical(a, b), isFalse);
    await log(c, a, 5, 100);
    await log(c, b, 10, 60);
    await log(c, a, 5, 100);
    c.setRest(b, 45);
    expect(c.sessionRestPlan.plans.keys, ['exercise:$_bench#1'], reason: 'its rest edit is its card\'s');
    expect([for (final s in a.sets) s.setNumber], [1, 2]);
    expect([for (final s in b.sets) s.setNumber], [1], reason: 'each card numbers its sets from 1');
    await c.idle;
    expect(cardsOf(await repo.getAllSets()), unorderedEquals([(0, 1, 5), (1, 1, 10), (0, 2, 5)]));

    // The app closed: both cards come back as they were, the second with
    // its rest.
    final back = await reopen(c);
    expect([for (final e in back.exercises) e.card],
        [(exerciseId: _bench, occurrence: 0), (exerciseId: _bench, occurrence: 1)]);
    expect([for (final e in back.exercises) e.sets.length], [2, 1]);
    expect(back.exercises[1].restSeconds, 45);
    expect(back.exercises[0].restSeconds, isNot(45));
    // Without the tables the sets alone still make two cards.
    final fromSets = await reopen(c, withTables: false);
    expect([for (final e in fromSets.exercises) (e.occurrence, e.sets.length)], [(0, 2), (1, 1)]);

    // Logged on after the resume, on the second card.
    await log(back, back.exercises[1], 8, 60);
    expect(await back.finish(), isTrue);
    final stored = await repo.getAllSets();
    expect(cardsOf(stored), unorderedEquals([(0, 1, 5), (0, 2, 5), (1, 1, 10), (1, 2, 8)]));

    // Our full export, read back on another phone: two cards again.
    final csv = WorkoutCsv.encode(await CsvExportService(helper.db).loadWorkouts(), CsvFormat.full);
    final dir = Directory.systemTemp.createTempSync('wt_two_cards');
    addTearDown(() => dir.deleteSync(recursive: true));
    final other = await DatabaseHelper.open(factory: databaseFactoryFfiNoIsolate, path: '${dir.path}/other.db');
    addTearDown(other.close);
    final importer = ImportService(other.db, runInBackground: runInPlace);
    final preview = await importer.preview(await importer.read(csv), await ExerciseRepository(other.db).getAll());
    final report = await importer.run(ImportPlan(preview: preview, choices: const {}));
    expect(report.workouts, 1);
    final imported = [
      for (final r in await other.db.query('set_entries', orderBy: 'occurrence, set_number'))
        SetEntry.fromMap(r),
    ];
    expect(cardsOf(imported), [(0, 1, 5), (0, 2, 5), (1, 1, 10), (1, 2, 8)]);
    expect({for (final s in imported) s.sessionId}, {c.session.id}, reason: 'our export keeps the workout');
  });

  test('PREVIOUS and prefill go card by card: the second card lines up with last time\'s second', () async {
    final first = await ActiveSessionController.start(repo: repo, library: library);
    final a = first.addExercise(library[_bench]!);
    final b = first.addExercise(library[_bench]!);
    await log(first, a, 5, 100);
    await log(first, a, 5, 100);
    await log(first, b, 12, 50);
    expect(await first.finish(), isTrue);

    final previous = await PreviousPerformance.load(repo, exerciseIds: {_bench});
    expect([for (final s in previous.forExercise(_bench)!.sets) s.actualWeight], [100, 100]);
    expect([for (final s in previous.forExercise(_bench, occurrence: 1)!.sets) s.actualWeight], [50]);
    expect(previous.forExercise(_bench, occurrence: 2), isNull);

    // Repeat workout: one id per card.
    final again = await ActiveSessionController.start(
        repo: repo, library: library, freeExercises: const [_bench, _bench], previous: previous);
    expect([for (final e in again.exercises) e.occurrence], [0, 1]);
    expect(again.rowValues(again.exercises[0], row(1)).weightKg, 100);
    expect(again.rowValues(again.exercises[1], row(1)).weightKg, 50, reason: 'its own last time, not the first card\'s');
    expect(again.rowValues(again.exercises[1], row(1)).reps, 12);
    expect(again.exercises[1].plan, hasLength(1), reason: 'it repeats its own card\'s sets');

    // A routine with Bench twice: each item on its card.
    final routineWorkout = await ActiveSessionController.start(
        repo: repo, routine: routine, items: const [heavy, backOff], library: library, previous: previous);
    expect([for (final e in routineWorkout.exercises) (e.itemId, e.occurrence)],
        [('i-heavy', 0), ('i-back-off', 1)]);
    expect(routineWorkout.exercises[1].previous!.sets.single.actualReps, 12);

    // Added mid-workout, a third card has no last time of its own.
    final third = routineWorkout.addExercise(library[_bench]!);
    expect(third.occurrence, 2);
  });

  test('records are the exercise\'s: the second card is measured with the first card\'s sets', () async {
    // Bench done before, so today's sets can be records (a first workout is
    // the baseline, F266).
    final c = await ActiveSessionController.start(
        repo: repo,
        library: library,
        lookupRecords: (ids) async => PrBaseline({
              _bench: PrRecords()
                ..add(const SetEntry(
                    id: 'x', sessionId: 'x', exerciseId: _bench, actualReps: 5, actualWeight: 90, setNumber: 1),
                    DateTime(2026)),
            }));
    final a = c.addExercise(library[_bench]!);
    final b = c.addExercise(library[_bench]!);
    await Future<void>.delayed(Duration.zero);
    await log(c, a, 5, 100);
    final heavier = await log(c, a, 5, 110);
    expect(c.recordsOf(a, heavier.id), isNotEmpty, reason: 'heavier than anything before');
    await log(c, b, 5, 100);
    final second = await log(c, b, 5, 105);
    expect(c.recordsOf(b, second.id), isEmpty, reason: '110 was lifted on the first card today');
    final top = await log(c, b, 5, 115);
    expect(c.recordsOf(b, top.id), isNotEmpty);
  });

  test('Undo of Remove exercise puts its card back beside the same exercise added again', () async {
    final c = await ActiveSessionController.start(repo: repo, library: library);
    final a = c.addExercise(library[_bench]!);
    await log(c, a, 5, 100);
    final removed = c.takeOutExercise(a)!;
    final again = c.addExercise(library[_bench]!);
    expect(again.occurrence, 1, reason: 'the card taken out keeps its own until its Undo goes');
    await log(c, again, 8, 80);
    expect(await c.restoreExercise(removed), isNull);
    expect([for (final e in c.exercises) (e.occurrence, e.sets.length)], [(0, 1), (1, 1)]);
    expect(await c.finish(), isTrue);
    expect(cardsOf(await repo.getAllSets()), unorderedEquals([(0, 1, 5), (1, 1, 8)]));
  });

  group('the finish closes the gaps a card taken out left, for cards that are no routine item\'s', () {
    test('a Bench added while the removed one\'s Undo was up is saved as card 0, the routine\'s own', () async {
      final squatItem = heavy.copyWith(id: 'i-squat', exerciseId: _squat, orderInRoutine: 1);
      final items = [heavy, squatItem];
      final c = await ActiveSessionController.start(
          repo: repo, routine: routine, items: items, library: library, layouts: layouts);
      final removed = c.takeOutExercise(c.exercises.first)!;
      final again = c.addExercise(library[_bench]!);
      expect(again.occurrence, 1, reason: 'card 0 kept for the Undo');
      expect(await c.commitRemoval(removed), isNull);
      for (var i = 0; i < 3; i++) {
        await log(c, again, 5, 100);
        await log(c, c.exercises.first, 5, 100);
      }
      expect(await c.finish(), isTrue);
      expect(again.occurrence, 0);
      final sets = await repo.getAllSets();
      expect({for (final s in sets) if (s.exerciseId == _bench) s.occurrence}, {0});
      final finalPlan = c.finalPlan;
      expect(finalPlan.exercises.firstWhere((e) => e.exerciseId == _bench).occurrence, 0,
          reason: 'the tables the summary reads say so too');

      final changes = RoutineChangeSet.compute(
          routine: routine, items: items, sets: sets, plan: finalPlan, restFor: (_) => 90);
      expect(changes.skipped, isEmpty, reason: 'the bench was done');
      expect(changes.changes.where((ch) => ch.kind == RoutineChangeKind.added), isEmpty,
          reason: 'no second Bench item offered');
      final previous = await PreviousPerformance.load(repo, exerciseIds: {_bench}, routineId: routine.id);
      expect(previous.forExercise(_bench, occurrence: 0)?.sets, hasLength(3),
          reason: 'the next workout\'s Bench card reads it');
    });

    test('two Bench cards, the first removed or left empty: the second is saved as the first', () async {
      final c = await ActiveSessionController.start(repo: repo, library: library);
      final a = c.addExercise(library[_bench]!);
      final b = c.addExercise(library[_bench]!);
      await log(c, b, 8, 80);
      expect(await c.removeExercise(a), isNull);
      expect(await c.finish(), isTrue);
      expect(cardsOf(await repo.getAllSets()), [(0, 1, 8)]);

      // A card with nothing logged isn't saved: it holds no card either.
      final again = await ActiveSessionController.start(repo: repo, library: library);
      final first = again.addExercise(library[_squat]!);
      final second = again.addExercise(library[_squat]!);
      await log(again, second, 5, 100);
      expect(await again.finish(), isTrue);
      expect([
        for (final s in await repo.getAllSets())
          if (s.sessionId == again.session.id) s.occurrence,
      ], [0]);
      expect([second.occurrence, first.occurrence], [0, 1], reason: 'the tables have no two cards alike');
    });

    test('free cards dragged past each other keep their cards; a routine item\'s keeps its own', () async {
      final c = await ActiveSessionController.start(
          repo: repo, routine: routine, items: const [backOff], library: library);
      // The routine's item is the first Bench card; two more are added.
      final item = c.exercises.single;
      final second = c.addExercise(library[_bench]!);
      final third = c.addExercise(library[_bench]!);
      expect([item.occurrence, second.occurrence, third.occurrence], [0, 1, 2]);
      c.moveExercise(2, 0);
      for (final e in [third, item, second]) {
        await log(c, e, 5, 60);
      }
      expect(await c.finish(), isTrue);
      expect([item.occurrence, second.occurrence, third.occurrence], [0, 1, 2], reason: 'no gap: nothing moves');
    });
  });

  test('at the finish, an item keeps its own card when the routine gained the exercise before it meanwhile: '
      'the change set and the score credit its sets to it', () async {
    final c = await ActiveSessionController.start(
        repo: repo, routine: routine, items: const [heavy], library: library, layouts: layouts);
    c.addSet(c.exercises.single);
    for (var i = 0; i < 4; i++) {
      await log(c, c.exercises.single, 5, 100);
    }
    final plan = c.finalPlan;
    expect(await c.finish(), isTrue);
    final sets = await repo.getAllSets();
    // Edited in the builder while the workout was open: another Bench
    // item before it.
    final edited = [backOff.copyWith(orderInRoutine: 0), heavy.copyWith(orderInRoutine: 1)];
    final changes =
        RoutineChangeSet.compute(routine: routine, items: edited, sets: sets, plan: plan, restFor: (_) => 90);
    expect(changes.skipped.map((i) => i.id), ['i-back-off'], reason: 'not in the workout');
    expect([for (final ch in changes.changes) (ch.kind, ch.itemId, ch.from, ch.to)],
        [(RoutineChangeKind.setCount, 'i-heavy', 3, 4)]);
    final score = WorkoutScore.of(edited, sets, plan: plan)!;
    expect((score.planned, score.done), (6, 3), reason: 'the heavy item has its sets, the back-off none');
    expect(SessionPlan.itemCards(edited, plan), {
      'i-back-off': null,
      'i-heavy': (exerciseId: _bench, occurrence: 0),
    });
    expect(SessionPlan.itemCards(edited, null), {
      'i-back-off': (exerciseId: _bench, occurrence: 0),
      'i-heavy': (exerciseId: _bench, occurrence: 1),
    }, reason: 'without the tables, routine order');
  });

  test('a routine item keeps its card on resume when the routine gained the exercise again meanwhile',
      () async {
    final c = await ActiveSessionController.start(
        repo: repo, routine: routine, items: const [heavy], library: library, layouts: layouts);
    await log(c, c.exercises.single, 5, 100);
    // Edited in the builder while the workout was minimised: another Bench
    // item before it.
    final edited = [backOff.copyWith(orderInRoutine: 0), heavy.copyWith(orderInRoutine: 1)];
    final back = await reopen(c, items: edited, of: routine);
    final heavyCard = back.exercises.firstWhere((e) => e.itemId == 'i-heavy');
    expect(heavyCard.occurrence, 0, reason: 'the card its sets are on');
    expect(heavyCard.sets, hasLength(1));
    final backOffCard = back.exercises.where((e) => e.itemId == 'i-back-off');
    expect(backOffCard.map((e) => e.occurrence), everyElement(isNot(0)));
  });

  group('a routine with Bench Press twice: the score and the change set match (exercise, occurrence)', () {
    test('a set added on the second card changes only the second item', () async {
      final c = await ActiveSessionController.start(
          repo: repo, routine: routine, items: const [heavy, backOff], library: library);
      final (h, bo) = (c.exercises[0], c.exercises[1]);
      for (var i = 0; i < 3; i++) {
        await log(c, h, 5, 100);
      }
      c.addSet(bo);
      for (var i = 0; i < 4; i++) {
        await log(c, bo, 10, 60);
      }
      final plan = c.finalPlan;
      expect(await c.finish(), isTrue);
      final sets = await repo.getAllSets();

      final changes = RoutineChangeSet.compute(
          routine: routine, items: const [heavy, backOff], sets: sets, plan: plan, restFor: (_) => 90);
      expect([for (final ch in changes.changes) (ch.kind, ch.itemId, ch.from, ch.to)],
          [(RoutineChangeKind.setCount, 'i-back-off', 3, 4)]);
      final applied = changes.apply(const [heavy, backOff], changes.defaultSelection);
      expect([for (final i in applied) (i.id, i.targetSets, i.targetReps, i.targetWeight)],
          [('i-heavy', 3, 5, 100.0), ('i-back-off', 4, 10, 60.0)]);

      // Without the tables, the sets alone say the same.
      final fromSets =
          RoutineChangeSet.compute(routine: routine, items: const [heavy, backOff], sets: sets, restFor: (_) => 90);
      expect([for (final ch in fromSets.changes) (ch.kind, ch.itemId)], [(RoutineChangeKind.setCount, 'i-back-off')]);

      final score = WorkoutScore.of(const [heavy, backOff], sets, plan: plan)!;
      expect((score.score, score.planned, score.done), (100, 6, 6));
    });

    test('each item is scored on its own card: three heavy sets fill only the heavy item', () {
      SetEntry s(int occurrence, int n) => SetEntry(
          id: '$occurrence-$n', sessionId: 'w', exerciseId: _bench, actualReps: 5, actualWeight: 100,
          setNumber: n, occurrence: occurrence);
      final score = WorkoutScore.of(const [heavy, backOff], [s(0, 1), s(0, 2), s(0, 3)])!;
      expect((score.score, score.done), (50, 3), reason: 'the back-off item has none of them');
    });

    test('a second card added to a routine with the exercise once is offered as an addition', () {
      SetEntry s(int occurrence, int n, int reps) => SetEntry(
          id: '$occurrence-$n', sessionId: 'w', exerciseId: _bench, actualReps: reps, actualWeight: 60,
          setNumber: n, occurrence: occurrence, loggedAt: DateTime(2026, 10, 1, 18, occurrence * 10 + n));
      final changes = RoutineChangeSet.compute(
        routine: routine,
        items: [heavy.copyWith(targetWeight: 60)],
        sets: [s(0, 1, 5), s(0, 2, 5), s(0, 3, 5), s(1, 1, 12), s(1, 2, 12)],
        restFor: (_) => 90,
        newId: () => 'new',
      );
      final added = changes.changes.single;
      expect((added.kind, added.exerciseId, added.id), (RoutineChangeKind.added, _bench, 'added:$_bench#1'));
      expect((added.added!.targetSets, added.added!.targetReps), (2, 12));
      final applied = changes.apply([heavy.copyWith(targetWeight: 60)], {added.id});
      expect([for (final i in applied) (i.id, i.exerciseId, i.orderInRoutine)],
          [('i-heavy', _bench, 0), ('new', _bench, 1)]);
      // Applied to a routine that has the exercise twice by now: nothing to add.
      expect(changes.apply([heavy, backOff], {added.id}).map((i) => i.id), ['i-heavy', 'i-back-off']);
    });

    test('Save as routine keeps two cards as two items', () {
      SetEntry s(int occurrence, int n, double kg) => SetEntry(
          id: '$occurrence-$n', sessionId: 'w', exerciseId: _bench, actualReps: 5, actualWeight: kg,
          setNumber: n, occurrence: occurrence, loggedAt: DateTime(2026, 10, 1, 18, occurrence * 10 + n));
      final items = RoutineFromSession.items(
        routineId: 'new',
        sets: [s(0, 1, 100), s(0, 2, 100), s(1, 1, 60), s(1, 2, 60), s(1, 3, 60)],
        restFor: (_) => 90,
      );
      expect([for (final i in items) (i.exerciseId, i.targetSets, i.targetWeight)],
          [(_bench, 2, 100.0), (_bench, 3, 60.0)]);
      expect(RoutineExercise.occurrences(items).values, [0, 1]);
    });

    test('progression reads each item\'s own card when the routine has the exercise twice', () {
      SetEntry s(int occurrence, int n, double kg, int reps) => SetEntry(
          id: '$occurrence-$n', sessionId: 'last', exerciseId: _bench, actualReps: reps, actualWeight: kg,
          setNumber: n, occurrence: occurrence, loggedAt: DateTime(2026, 10, 1, 18, occurrence * 10 + n));
      final plans = SessionPlanner.plan(
        items: [
          heavy.copyWith(progression: () => ProgressionRule.linear),
          backOff.copyWith(progression: () => ProgressionRule.linear),
        ],
        library: library,
        history: {
          _bench: [s(0, 1, 100, 5), s(0, 2, 100, 5), s(0, 3, 100, 5), s(1, 1, 60, 6), s(1, 2, 60, 6), s(1, 3, 60, 6)],
        },
        settings: const ProgressionSettings(level: ExperienceLevel.intermediate),
        now: DateTime(2026, 10, 8),
      );
      expect(plans['i-heavy']!.suggestion.weightKg, greaterThanOrEqualTo(100), reason: 'the heavy card');
      expect(plans['i-back-off']!.suggestion.weightKg, lessThanOrEqualTo(60),
          reason: 'the back-off card, not the heavy card\'s 100 kg');
      expect([for (final g in plans['i-back-off']!.suggestion.basis.single.groups) g.setNumber], [1, 2, 3]);
    });
  });

  test('the kept tables and rest edits name the card: exercise:<id>#<occ>, a first card\'s old key still read',
      () {
    const second = PlannedExercise(exerciseId: _bench, occurrence: 1, rows: [SetType.normal], restSeconds: 60);
    expect(second.toJson()['occ'], 1);
    expect(PlannedExercise.fromJson(second.toJson())!.card, (exerciseId: _bench, occurrence: 1));
    const first = PlannedExercise(exerciseId: _bench, rows: [SetType.normal], restSeconds: 60);
    expect(first.toJson().containsKey('occ'), isFalse, reason: 'a layout without a second card reads as before');
    expect(PlannedExercise.fromJson({...first.toJson(), 'occ': -1}), isNull);

    expect(SessionRestPlan.keyFor(exerciseId: _bench, occurrence: 1), 'exercise:$_bench#1');
    expect(SessionRestPlan.keyFor(itemId: 'i', exerciseId: _bench, occurrence: 1), 'item:i');
    const plan = RestPlan(defaultSeconds: 75);
    final legacy = SessionRestPlan(plans: {'exercise:$_bench': plan});
    expect(legacy.planFor(exerciseId: _bench), plan, reason: 'a workout left open across the update');
    expect(legacy.planFor(exerciseId: _bench, occurrence: 1), isNull);
    final now = SessionRestPlan(plans: {SessionRestPlan.keyFor(exerciseId: _bench, occurrence: 1): plan});
    expect(SessionRestPlan.fromJson(now.toJson())!.planFor(exerciseId: _bench, occurrence: 1), plan);
  });

  test('History deletes a set of one card: only that card\'s later sets move up', () async {
    final start = DateTime(2026, 10, 1, 18);
    await repo.insertSession(WorkoutSession(
        id: 'w', date: start, durationSeconds: 3600, finishedAt: start.add(const Duration(hours: 1))));
    var n = 0;
    for (final (occurrence, number) in [(0, 1), (0, 2), (1, 1), (1, 2)]) {
      await repo.insertSet(SetEntry(
          id: 's$occurrence$number', sessionId: 'w', exerciseId: _bench, actualReps: 5, actualWeight: 60,
          setNumber: number, occurrence: occurrence, loggedAt: start.add(Duration(minutes: n++))));
    }
    final history = HistoryStore(repo);
    await history.load();
    final removed = await history.deleteSet(history.setsFor('w').firstWhere((s) => s.id == 's01'));
    expect([for (final s in history.setsFor('w')) (s.id, s.setNumber)]..sort((a, b) => a.$1.compareTo(b.$1)),
        [('s02', 1), ('s11', 1), ('s12', 2)]);
    await history.restoreSet(removed);
    expect([for (final s in history.setsFor('w')) (s.id, s.setNumber)]..sort((a, b) => a.$1.compareTo(b.$1)),
        [('s01', 1), ('s02', 2), ('s11', 1), ('s12', 2)]);
  });

  test('RoutineExercise.occurrences counts each exercise in routine order', () {
    final items = [
      backOff.copyWith(orderInRoutine: 2),
      const RoutineExercise(
          id: 'sq', routineId: 'push', exerciseId: _squat, targetSets: 3, targetReps: 5, targetWeight: 100,
          orderInRoutine: 1),
      heavy,
    ];
    expect(RoutineExercise.occurrences(items), {'i-heavy': 0, 'sq': 0, 'i-back-off': 1});
    // Items of two routines (the exercise page's "Next time") count apart.
    final other = heavy.copyWith(id: 'other', routineId: 'legs');
    expect(RoutineExercise.occurrences([heavy, other]), {'i-heavy': 0, 'other': 0});
  });
}
