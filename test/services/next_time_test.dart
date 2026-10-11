// The summary's "Next time" (roadmap §4.7 "UI", §4.4 "Targets at finish"):
// which lifts it lists, the targets that follow it when progression applies
// itself (weights only), and applying and undoing them in one transaction
// against the routine as it is then.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/services/next_time.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

final _now = DateTime(2026, 10, 9, 18);

const _legPress = Exercise(
    id: 'seed-leg-press', name: 'Leg Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine');
const _bench = Exercise(
    id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell');
const _curl = Exercise(
    id: 'seed-bicep-curl', name: 'Dumbbell Bicep Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Dumbbell');
const _pushUps = Exercise(
    id: 'fedb-Pushups', name: 'Pushups', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');

final _library = {for (final e in [_legPress, _bench, _curl, _pushUps]) e.id: e};

final _routine = Routine(id: 'r', name: 'Full Body A', createdAt: DateTime(2026));

RoutineExercise _item(Exercise e, int order, {int reps = 8, int? max = 12, double kg = 40, String? id}) =>
    RoutineExercise(
      id: id ?? 'item-${e.id}',
      routineId: 'r',
      exerciseId: e.id,
      targetSets: 3,
      targetReps: reps,
      targetRepsMax: max,
      targetWeight: kg,
      orderInRoutine: order,
    );

/// [e]'s working sets in workout [session]: [kg] × each of [reps].
List<SetEntry> _done(Exercise e, String session, double kg, List<int> reps, {int daysAgo = 0}) => [
      for (final (i, r) in reps.indexed)
        SetEntry(
          id: '$session-${e.id}-$i',
          sessionId: session,
          exerciseId: e.id,
          actualReps: r,
          actualWeight: kg,
          setNumber: i + 1,
          loggedAt: _now.subtract(Duration(days: daysAgo)).add(Duration(minutes: i)),
        ),
    ];

/// The plans a Beginner gets for [items] from [history].
Map<String, ExercisePlan> _plans(List<RoutineExercise> items, Map<String, List<SetEntry>> history) =>
    SessionPlanner.plan(
      items: items,
      library: _library,
      history: history,
      settings: ProgressionSettings.preset(ExperienceLevel.beginner),
      now: _now,
    );

class _CountingRoutines extends RoutineRepository {
  _CountingRoutines(super.db);
  int saves = 0;
  bool fail = false;

  @override
  Future<void> save(Routine routine, List<RoutineExercise> exercises) async {
    saves++;
    if (fail) throw StateError('save failed (test)');
    return super.save(routine, exercises);
  }
}

void main() {
  group('entries', () {
    test("the lifts done in this workout, in routine order; not one skipped, nor a second copy not done", () {
      final press = _item(_legPress, 1);
      final bench = _item(_bench, 0, reps: 5, max: null, kg: 60);
      final curl = _item(_curl, 2, kg: 10);
      final twice = _item(_legPress, 3, id: 'item-press-2');
      final items = [press, bench, curl, twice];
      final plans = _plans(items, {
        _legPress.id: _done(_legPress, 'today', 40, [12, 12, 12]),
        _bench.id: _done(_bench, 'today', 60, [5, 5, 5]),
        // The curl was last done a week ago, not today.
        _curl.id: _done(_curl, 'last', 10, [10, 10, 10], daysAgo: 7),
      });
      final entries = NextTime.entries(items: items, plans: plans, sessionId: 'today');
      expect(entries.map((e) => e.item.id), [bench.id, press.id]);
      expect([for (final e in entries) (e.suggestion.action, e.suggestion.weightKg)], [
        (ProgressionAction.increase, 62.5),
        (ProgressionAction.increase, 45.0),
      ]);
      expect(NextTime.entries(items: items, plans: plans, sessionId: 'another'), isEmpty);
    });

    test('a second copy done today on its own card is listed too, planned on that card (P7)', () {
      final press = _item(_legPress, 0);
      final twice = _item(_legPress, 1, id: 'item-press-2', kg: 20);
      final items = [press, twice];
      final plans = _plans(items, {
        _legPress.id: [
          ..._done(_legPress, 'today', 40, [12, 12, 12]),
          for (var i = 0; i < 3; i++)
            SetEntry(
              id: 'today-second-$i',
              sessionId: 'today',
              exerciseId: _legPress.id,
              actualReps: 12,
              actualWeight: 20,
              setNumber: i + 1,
              occurrence: 1,
              loggedAt: _now.add(Duration(minutes: 10 + i)),
            ),
        ],
      });
      final entries = NextTime.entries(items: items, plans: plans, sessionId: 'today');
      expect(entries.map((e) => e.item.id), [press.id, twice.id]);
      expect([for (final e in entries) e.suggestion.weightKg], [45.0, 25.0], reason: 'each from its own card');
    });
  });

  group('targetUpdates', () {
    test('a weight that moves (up or down) moves the target; more reps, the same weight or reps mode do not', () {
      final press = _item(_legPress, 0);
      final bench = _item(_bench, 1, reps: 5, max: null, kg: 60);
      final curl = _item(_curl, 2, kg: 10);
      final push = _item(_pushUps, 3, reps: 8, max: 15, kg: 0);
      // Today's leg press was heavier than the routine's 40 by hand.
      final history = {
        _legPress.id: _done(_legPress, 'today', 50, [8, 8, 8]),
        _bench.id: [
          for (final (i, d) in [0, 2, 4].indexed)
            ..._done(_bench, 'w$i', 60, [4, 4, 4], daysAgo: d),
        ],
        _curl.id: _done(_curl, 'today', 10, [12, 12, 12]),
        _pushUps.id: _done(_pushUps, 'today', 0, [10, 10, 10]),
      };
      final entries = NextTime.entries(
          items: [press, bench, curl, push], plans: _plans([press, bench, curl, push], history), sessionId: 'today');
      final byId = {for (final e in entries) e.item.id: e};
      expect(byId[press.id]!.suggestion.action, ProgressionAction.addReps, reason: '50 × 9 next');
      expect(byId[curl.id]!.suggestion.action, ProgressionAction.increase);
      expect(byId[push.id]!.suggestion.action, ProgressionAction.addReps);
      expect(byId.containsKey(bench.id), isFalse, reason: 'its newest workout is another one');

      expect(NextTime.targetUpdates(entries), [
        TargetUpdate(itemId: press.id, exerciseId: _legPress.id, fromKg: 40, toKg: 50),
        TargetUpdate(itemId: curl.id, exerciseId: _curl.id, fromKg: 10, toKg: 12.5),
      ]);

      // A deload today moves the target down.
      final deload = NextTime.entries(
          items: [bench],
          plans: _plans([bench], {
            _bench.id: [
              ..._done(_bench, 'today', 60, [4, 4, 4]),
              for (final (i, d) in [2, 4].indexed) ..._done(_bench, 'w$i', 60, [4, 4, 4], daysAgo: d),
            ],
          }),
          sessionId: 'today');
      expect(NextTime.targetUpdates(deload).single,
          TargetUpdate(itemId: bench.id, exerciseId: _bench.id, fromKg: 60, toKg: 52.5));
    });
  });

  group('apply and undo', () {
    final press = _item(_legPress, 0);
    final curl = _item(_curl, 1, kg: 10);
    final update = TargetUpdate(itemId: press.id, exerciseId: _legPress.id, fromKg: 40, toKg: 45);

    test('apply moves the weight only, by item, and leaves an item with another exercise alone', () {
      final out = NextTime.apply([press, curl], [update]);
      expect(out.map((i) => (i.id, i.targetWeight, i.targetReps, i.targetRepsMax, i.targetSets)), [
        (press.id, 45.0, 8, 12, 3),
        (curl.id, 10.0, 8, 12, 3),
      ]);
      expect(identical(out[1], curl), isTrue);
      final switched = press.copyWith(exerciseId: 'fedb-Hack_Squat');
      expect(NextTime.apply([switched], [update]).single.targetWeight, 40);
    });

    test("undo puts back only what is still at the new weight", () {
      final applied = NextTime.apply([press, curl], [update]);
      expect(NextTime.undo(applied, [update]).first.targetWeight, 40);
      final editedSince = [applied.first.copyWith(targetWeight: 47.5), curl];
      expect(NextTime.undo(editedSince, [update]).first.targetWeight, 47.5, reason: 'the builder changed it since');
    });
  });

  group('save', () {
    late _CountingRoutines repo;
    late RoutineStore store;
    final press = _item(_legPress, 0);
    final curl = _item(_curl, 1, kg: 10);
    final updates = [
      TargetUpdate(itemId: press.id, exerciseId: _legPress.id, fromKg: 40, toKg: 45),
      TargetUpdate(itemId: curl.id, exerciseId: _curl.id, fromKg: 10, toKg: 12.5),
    ];

    setUp(() async {
      final db = await openTestDatabase();
      repo = _CountingRoutines(db.db);
      store = RoutineStore(repo);
      await store.save(_routine, [press, curl]);
      repo.saves = 0;
    });

    test('every target in one transaction, ids kept; Undo in another', () async {
      expect(await NextTime.save(store, _routine, updates), updates);
      expect(repo.saves, 1);
      expect(store.itemsFor('r').map((i) => (i.id, i.targetWeight)), [(press.id, 45.0), (curl.id, 12.5)]);
      final fresh = RoutineStore(repo);
      await fresh.load();
      expect(fresh.itemsFor('r').map((i) => i.targetWeight), [45.0, 12.5], reason: 'stored');

      expect(await NextTime.save(store, _routine, updates, undoing: true), updates);
      expect(repo.saves, 2);
      expect(store.itemsFor('r').map((i) => i.targetWeight), [40.0, 10.0]);
    });

    test('a failed write changes nothing and throws; a routine or item gone writes nothing', () async {
      repo.fail = true;
      await expectLater(NextTime.save(store, _routine, updates), throwsStateError);
      await store.load();
      expect(store.itemsFor('r').map((i) => i.targetWeight), [40.0, 10.0]);
      repo.fail = false;

      await store.save(_routine, [curl]);
      repo.saves = 0;
      expect(await NextTime.save(store, _routine, updates), [updates.last], reason: 'the leg press was taken out');
      expect(repo.saves, 1);

      await store.delete('r');
      repo.saves = 0;
      expect(await NextTime.save(store, _routine, updates), isEmpty);
      expect(repo.saves, 0);
    });

    test('nothing to change writes nothing', () async {
      await NextTime.save(store, _routine, updates);
      repo.saves = 0;
      expect(await NextTime.save(store, _routine, updates), isEmpty, reason: 'already there');
      expect(repo.saves, 0);
    });
  });

  // The merge of main into p5b: P8's schema v6 columns on the routine's
  // items. A Beginner's targets that follow "Next time" move the weight
  // only, so every v6 column stays as stored, and the rows still meet v6's
  // CHECKs; an item planned by time, or by a set plan, has no plan and no
  // target to move.
  group('v6 items', () {
    const plank = Exercise(
        id: 'fedb-Plank',
        name: 'Plank',
        muscleGroup: MuscleGroups.core,
        equipmentType: 'Bodyweight',
        tracking: ExerciseTracking.duration);
    final library = {..._library, plank.id: plank};
    final fiveThreeOne = SetPlan(const [
      PlannedSet(reps: 5, percent: 65),
      PlannedSet(reps: 5, percent: 75),
      PlannedSet(reps: 5, percent: 85, amrap: true),
    ]);
    // Reps and a time on one item, and a training max with no plan.
    final press = _item(_legPress, 0).copyWith(targetDurationSeconds: () => 40, trainingMaxKg: () => 120);
    final curl = _item(_curl, 1, kg: 10);
    final hold = _item(plank, 2, reps: 0, max: null, kg: 0).copyWith(targetDurationSeconds: () => 45);
    final bench = _item(_bench, 3, reps: 5, max: null, kg: 60)
        .copyWith(setPlan: () => fiveThreeOne, trainingMaxKg: () => 100);
    final items = [press, curl, hold, bench];

    test('the weight moves, every other column stays, and the rows are v6 rows', () async {
      final db = await openTestDatabase(library: bundledLibrary);
      final repo = RoutineRepository(db.db);
      final store = RoutineStore(repo);
      await store.save(_routine, items);
      final before = {for (final i in store.itemsFor('r')) i.id: i.toMap()};

      final plans = SessionPlanner.plan(
        items: store.itemsFor('r'),
        library: library,
        history: {
          _legPress.id: _done(_legPress, 'today', 40, [12, 12, 12]),
          _curl.id: _done(_curl, 'today', 10, [12, 12, 12]),
          plank.id: _done(plank, 'today', 0, [1, 1, 1]),
          _bench.id: _done(_bench, 'today', 65, [5, 5, 8]),
        },
        settings: ProgressionSettings.preset(ExperienceLevel.beginner),
        now: _now,
      );
      expect(plans.keys, unorderedEquals([press.id, curl.id]),
          reason: 'none for the hold planned by time, nor for the 5/3/1 bench');
      final entries = NextTime.entries(items: store.itemsFor('r'), plans: plans, sessionId: 'today');
      final updates = NextTime.targetUpdates(entries);
      expect(updates, [
        TargetUpdate(itemId: press.id, exerciseId: _legPress.id, fromKg: 40, toKg: 45),
        TargetUpdate(itemId: curl.id, exerciseId: _curl.id, fromKg: 10, toKg: 12.5),
      ]);

      expect(await NextTime.save(store, _routine, updates), updates);
      final fresh = RoutineStore(repo);
      await fresh.load();
      final after = {for (final i in fresh.itemsFor('r')) i.id: i.toMap()};
      expect(after[press.id], {...before[press.id]!, 'target_weight': 45.0});
      expect([after[press.id]!['target_duration_seconds'], after[press.id]!['training_max_kg']], [40, 120.0]);
      expect(after[curl.id], {...before[curl.id]!, 'target_weight': 12.5});
      expect(after[hold.id], before[hold.id], reason: 'reps 0 and 45 s, untouched');
      expect(after[bench.id], before[bench.id], reason: 'the plan and its training max, untouched');

      expect(await NextTime.save(fresh, _routine, updates, undoing: true), updates);
      await fresh.load();
      expect({for (final i in fresh.itemsFor('r')) i.id: i.toMap()}, before);
    });
  });
}
