import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

/// "Update Legs? 3 changes" (roadmap P3 item 8): what a finished workout
/// changes about its routine, and "Save as routine".
void main() {
  final legs = Routine(id: 'legs', name: 'Legs', createdAt: DateTime(2026));
  final start = DateTime(2026, 10, 6, 18);

  var n = 0;
  SetEntry set(String exerciseId, int setNumber,
          {double kg = 100, int reps = 5, SetType type = SetType.normal, Side? side, int? minute}) =>
      SetEntry(
        id: 'set-${n++}',
        sessionId: 'today',
        exerciseId: exerciseId,
        actualReps: reps,
        actualWeight: kg,
        setNumber: setNumber,
        setType: type,
        side: side,
        loggedAt: start.add(Duration(minutes: minute ?? n)),
      );

  RoutineExercise item(String exerciseId,
          {int sets = 3, int reps = 5, double kg = 100, int order = 0, int warmups = 0, int rest = 90, int? repsMax}) =>
      RoutineExercise(
        id: 'item-$exerciseId',
        routineId: 'legs',
        exerciseId: exerciseId,
        targetSets: sets,
        targetReps: reps,
        targetWeight: kg,
        orderInRoutine: order,
        warmupSets: warmups,
        restSeconds: rest,
        targetRepsMax: repsMax,
      );

  PlannedExercise planned(String exerciseId, List<SetType> rows, {bool fromRoutine = true, int rest = 90}) =>
      PlannedExercise(
        exerciseId: exerciseId,
        itemId: fromRoutine ? 'item-$exerciseId' : null,
        rows: rows,
        restSeconds: rest,
      );

  const w = SetType.warmup;
  const x = SetType.normal;

  RoutineChangeSet compute(List<RoutineExercise> items, List<SetEntry> sets, {SessionPlan? plan}) {
    var id = 0;
    return RoutineChangeSet.compute(
      routine: legs,
      items: items,
      sets: sets,
      plan: plan,
      restFor: (_) => 120,
      newId: () => 'new-${id++}',
    );
  }

  /// The changes as `kind exercise from→to`.
  List<String> describe(RoutineChangeSet c) => [
        for (final ch in c.changes)
          switch (ch.kind) {
            RoutineChangeKind.target =>
              'target ${ch.exerciseId} ${ch.fromReps}×${ch.fromWeightKg}→${ch.toReps}×${ch.toWeightKg}',
            RoutineChangeKind.added =>
              'added ${ch.exerciseId} ${ch.added!.targetSets}×${ch.added!.targetReps}×${ch.added!.targetWeight}',
            RoutineChangeKind.replace => 'replace ${ch.exerciseId}→${ch.replacedBy} ${ch.toReps}×${ch.toWeightKg}',
            RoutineChangeKind.order => 'order ${ch.order!.join(',')}',
            _ => '${ch.kind.name} ${ch.exerciseId} ${ch.from}→${ch.to}',
          },
      ];

  test('the same as planned: no changes', () {
    final c = compute([item('squat')], [for (var i = 1; i <= 3; i++) set('squat', i)],
        plan: SessionPlan([planned('squat', [x, x, x])]));
    expect(c.isEmpty, isTrue);
  });

  test('skipped exercises are kept, untouched, whatever is selected', () {
    final items = [item('squat'), item('curl', order: 1, sets: 4), item('calf', order: 2)];
    final c = compute(items, [
      for (var i = 1; i <= 4; i++) set('squat', i, kg: 110),
      set('calf', 1, type: SetType.warmup), // only a warm-up: skipped too
    ], plan: SessionPlan([
      planned('squat', [x, x, x, x]),
      planned('curl', []), // its rows all swiped away
      planned('calf', [w, x, x, x]),
    ]));
    expect(c.skipped.map((i) => i.exerciseId), ['curl', 'calf']);
    expect(c.changes.every((ch) => ch.exerciseId == 'squat'), isTrue);

    final all = {for (final ch in c.changes) ch.id};
    final after = c.apply(items, all);
    expect(after.map((i) => i.id), ['item-squat', 'item-curl', 'item-calf']);
    expect(after[1].targetSets, 4, reason: 'curl as it was');
    expect(after[2].warmupSets, 0);
  });

  test("the lifter's own edits start ticked; today's weight × reps doesn't", () {
    final c = compute([item('squat')], [
      set('squat', 1, kg: 105),
      set('squat', 2, kg: 105),
      set('squat', 3, kg: 105),
      set('squat', 4, kg: 105),
    ], plan: SessionPlan([planned('squat', [x, x, x, x], rest: 120)]));
    expect(describe(c), ['setCount squat 3→4', 'target squat 5×100.0→5×105.0', 'rest squat 90→120']);
    expect(c.defaultSelection, {'setCount:item-squat', 'rest:item-squat'});
  });

  group('set counts', () {
    test('rows taken out of the table or added to it change the plan', () {
      final fewer = compute([item('squat')], [set('squat', 1), set('squat', 2)],
          plan: SessionPlan([planned('squat', [x, x])]));
      expect(describe(fewer), ['setCount squat 3→2']);

      final more = compute([item('squat')], [set('squat', 1), set('squat', 2)],
          plan: SessionPlan([planned('squat', [x, x, x, x])]));
      expect(describe(more), ['setCount squat 3→4'], reason: '+ Add set, even with rows still to do');
    });

    test('without the tables, a set not logged was skipped today, not removed', () {
      expect(compute([item('squat')], [set('squat', 1), set('squat', 2)]).isEmpty, isTrue);
      expect(describe(compute([item('squat')], [for (var i = 1; i <= 5; i++) set('squat', i)])),
          ['setCount squat 3→5']);
    });

    test('a failure set is a working set; a drop set and a single side pair count once', () {
      final c = compute([item('lunge', sets: 2)], [
        set('lunge', 1, side: Side.left),
        set('lunge', 1, side: Side.right),
        set('lunge', 2, type: SetType.failure, side: Side.left),
        set('lunge', 2, type: SetType.failure, side: Side.right),
        set('lunge', 3, type: SetType.drop),
      ]);
      expect(c.isEmpty, isTrue);
    });

    test('warm-ups: retyped or added rows change them', () {
      final c = compute([item('squat', warmups: 2)], [
        set('squat', 1, kg: 40, type: w),
        for (var i = 2; i <= 4; i++) set('squat', i),
      ], plan: SessionPlan([planned('squat', [w, x, x, x])]));
      expect(describe(c), ['warmups squat 2→1']);
      expect(c.defaultSelection, {'warmups:item-squat'});
    });
  });

  group('targets', () {
    test('the most frequent working set; on a tie the heavier, then more reps', () {
      expect(RoutineChangeSet.todaysTarget([
        set('s', 1, kg: 100, reps: 5),
        set('s', 2, kg: 100, reps: 5),
        set('s', 3, kg: 110, reps: 3),
        set('s', 4, kg: 200, reps: 1, type: w),
      ]), (reps: 5, weightKg: 100.0));
      expect(RoutineChangeSet.todaysTarget([set('s', 1, kg: 100, reps: 5), set('s', 2, kg: 102.5, reps: 4)]),
          (reps: 4, weightKg: 102.5));
      expect(RoutineChangeSet.todaysTarget([set('s', 1, kg: 100, reps: 5), set('s', 2, kg: 100, reps: 6)]),
          (reps: 6, weightKg: 100.0));
      expect(RoutineChangeSet.todaysTarget([set('s', 1, type: w)]), isNull);
    });

    test('a rep range keeps its reps; only the weight moves', () {
      final c = compute([item('curl', reps: 8, repsMax: 12, kg: 20)], [
        for (var i = 1; i <= 3; i++) set('curl', i, kg: 22.5, reps: 10),
      ]);
      expect(describe(c), ['target curl 8×20.0→8×22.5']);
      final reps = compute([item('curl', reps: 8, repsMax: 12, kg: 20)], [
        for (var i = 1; i <= 3; i++) set('curl', i, kg: 20, reps: 11),
      ]);
      expect(reps.isEmpty, isTrue);
    });

    test('a set plan from the training max proposes no target; a plan without one keeps its reps (p8d)', () {
      final wendler = item('squat').copyWith(
        setPlan: () => SetPlan(const [
          PlannedSet(reps: 5, percent: 65),
          PlannedSet(reps: 5, percent: 75),
          PlannedSet(reps: 5, percent: 85, amrap: true),
        ]),
        trainingMaxKg: () => 100,
      );
      final c = compute([wendler], [set('squat', 1, kg: 65), set('squat', 2, kg: 75), set('squat', 3, kg: 85, reps: 9)]);
      expect(describe(c), isEmpty, reason: "the weights follow the training max, not last week's sets");

      final gzclp = item('squat', reps: 3, kg: 100).copyWith(
        setPlan: () => SetPlan(const [PlannedSet(reps: 3), PlannedSet(reps: 3), PlannedSet(reps: 3, amrap: true)]),
      );
      final moved = compute([gzclp], [set('squat', 1, kg: 105, reps: 3), set('squat', 2, kg: 105, reps: 3), set('squat', 3, kg: 105, reps: 6)]);
      expect(describe(moved), ['target squat 3×100.0→3×105.0'], reason: 'the weight moves; the plan keeps its reps');
    });

    test("withoutTargets drops those items' derived targets only; the lifter's edits and other items stay", () {
      final c = compute([item('squat'), item('curl', order: 1, kg: 20)], [
        for (var i = 1; i <= 4; i++) set('squat', i, kg: 105),
        for (var i = 1; i <= 3; i++) set('curl', i, kg: 22.5),
      ]);
      expect(describe(c), ['setCount squat 3→4', 'target squat 5×100.0→5×105.0', 'target curl 5×20.0→5×22.5']);
      final without = c.withoutTargets({'item-squat'});
      expect(describe(without), ['setCount squat 3→4', 'target curl 5×20.0→5×22.5']);
      expect(without.routine, same(c.routine));
      expect(without.defaultSelection, {'setCount:item-squat'});
      expect(c.withoutTargets({'item-squat', 'item-curl'}).changes.map((ch) => ch.kind),
          [RoutineChangeKind.setCount]);
    });
  });

  group('added exercises', () {
    test('appended as they were done, in the workout\'s order, only with a working set', () {
      final c = compute([item('squat')], [
        for (var i = 1; i <= 3; i++) set('squat', i),
        set('curl', 1, kg: 15, reps: 12, minute: 50),
        set('curl', 2, kg: 15, reps: 12, minute: 51),
        set('calf', 1, kg: 10, type: w, minute: 40),
        set('calf', 2, kg: 60, reps: 15, minute: 41),
        set('plank', 1, kg: 0, type: w, minute: 60),
      ], plan: SessionPlan([
        planned('squat', [x, x, x]),
        planned('calf', [w, x, x], fromRoutine: false, rest: 45),
        planned('curl', [x, x, x], fromRoutine: false),
        planned('plank', [w], fromRoutine: false),
      ]));
      expect(describe(c), ['added calf 1×15×60.0', 'added curl 2×12×15.0']);
      final calf = c.changes.first.added!;
      expect((calf.warmupSets, calf.restSeconds, calf.orderInRoutine), (1, 45, 1));
      expect(c.defaultSelection, {'added:calf', 'added:curl'});

      final after = c.apply([item('squat')], {'added:curl'});
      expect(after.map((i) => (i.exerciseId, i.orderInRoutine)), [('squat', 0), ('curl', 1)]);
      expect(after.last.routineId, 'legs');
    });

    test("an exercise added without its table keeps the order it was logged in, with the lifter's rest", () {
      final c = compute([item('squat')], [
        set('row', 1, minute: 20),
        set('curl', 1, minute: 10),
      ]);
      expect([for (final ch in c.changes) ch.exerciseId], ['curl', 'row']);
      expect(c.changes.first.added!.restSeconds, 120, reason: 'restFor');
    });
  });

  test('applied to the routine as it is now: a change for an item since deleted is dropped', () {
    final c = compute([item('squat'), item('bench', order: 1)], [
      for (var i = 1; i <= 4; i++) set('squat', i),
      for (var i = 1; i <= 4; i++) set('bench', i),
    ]);
    final now = [item('bench', order: 0)];
    final after = c.apply(now, {for (final ch in c.changes) ch.id});
    expect(after.map((i) => (i.id, i.targetSets)), [('item-bench', 4)]);
  });

  test('the same exercise twice: each copy goes by its own card; sets of the first card fill only the first', () {
    final c = compute([
      item('squat'),
      RoutineExercise(
          id: 'item-squat-2', routineId: 'legs', exerciseId: 'squat', targetSets: 2, targetReps: 3,
          targetWeight: 120, orderInRoutine: 1),
    ], [for (var i = 1; i <= 4; i++) set('squat', i)]);
    expect(describe(c), ['setCount squat 3→4']);
    expect(c.changes.single.itemId, 'item-squat');
  });

  group('an exercise switched for another ("Replace exercise", roadmap §4.9)', () {
    /// The item's own card, showing [exerciseId] now.
    PlannedExercise switched(String item, String exerciseId, List<SetType> rows) =>
        PlannedExercise(exerciseId: exerciseId, itemId: 'item-$item', rows: rows, restSeconds: 90);

    /// [exerciseId], which took over [item] after sets on its card.
    PlannedExercise standIn(String item, String exerciseId, List<SetType> rows) =>
        PlannedExercise(exerciseId: exerciseId, replaces: 'item-$item', rows: rows, restSeconds: 90);

    test("before set 1: offered in the item's place, ticked, at today's numbers; no target change of its own", () {
      final c = compute([item('press', reps: 10, kg: 160)], [
        for (var i = 1; i <= 3; i++) set('hack', i, kg: 60, reps: 9),
      ], plan: SessionPlan([switched('press', 'hack', [x, x, x])]));
      expect(describe(c), ['replace press→hack 9×60.0'], reason: "the press's 160 kg says nothing about the hack");
      expect(c.defaultSelection, {'replace:item-press'});
      expect(c.skipped, isEmpty);
      final after = c.apply([item('press', reps: 10, kg: 160)], c.defaultSelection).single;
      expect((after.id, after.exerciseId, after.targetSets, after.targetReps, after.targetWeight),
          ('item-press', 'hack', 3, 9, 60.0));

      // A rep range keeps its reps.
      final range = compute([item('press', reps: 8, repsMax: 12, kg: 160)], [
        for (var i = 1; i <= 3; i++) set('hack', i, kg: 60, reps: 11),
      ], plan: SessionPlan([switched('press', 'hack', [x, x, x])]));
      expect(describe(range), ['replace press→hack 8×60.0']);
    });

    test('after sets: the sets of both count for the item, the one that took over replaces it', () {
      final items = [item('press', reps: 10, kg: 160), item('curl', order: 1)];
      final c = compute(items, [
        set('press', 1, kg: 160, reps: 10),
        set('hack', 1, kg: 60, reps: 10),
        set('hack', 2, kg: 60, reps: 10),
        for (var i = 1; i <= 3; i++) set('curl', i),
      ], plan: SessionPlan([
        planned('press', [x]), // closed: its rows left went with the switch
        standIn('press', 'hack', [x, x]),
        planned('curl', [x, x, x]),
      ]));
      expect(describe(c), ['replace press→hack 10×60.0'],
          reason: 'still three sets; the hack is no addition and no order change');

      // One more set on the hack: four sets for the item.
      final more = compute(items, [
        set('press', 1),
        for (var i = 1; i <= 3; i++) set('hack', i, kg: 60, reps: 10),
      ], plan: SessionPlan([planned('press', [x]), standIn('press', 'hack', [x, x, x])]));
      expect(describe(more), ['setCount press 3→4', 'replace press→hack 10×60.0']);
    });

    test('a switch with nothing done on the new exercise offers no replacement', () {
      final c = compute([item('press', reps: 10, kg: 160)], [
        set('press', 1, kg: 165, reps: 10),
      ], plan: SessionPlan([planned('press', [x]), standIn('press', 'hack', [x, x])]));
      expect(describe(c), ['target press 10×160.0→10×165.0'], reason: "the press's own numbers, unticked");
    });

    test('not to an exercise the routine has in another item: that item keeps its own', () {
      final items = [item('press', reps: 10, kg: 160), item('hack', order: 1, reps: 10, kg: 60)];
      final c = compute(items, [
        for (var i = 1; i <= 3; i++) set('hack', i, kg: 70, reps: 10),
      ], plan: SessionPlan([switched('press', 'hack', [x, x, x])]));
      expect(c.changes.map((ch) => ch.kind), isNot(contains(RoutineChangeKind.replace)));
      expect(c.changes.map((ch) => ch.kind), isNot(contains(RoutineChangeKind.added)));
      final after = c.apply(items, {for (final ch in c.changes) ch.id});
      expect(after.map((i) => i.exerciseId), ['press', 'hack'], reason: 'never the same exercise twice');

      // Nor once the builder has given the routine that exercise since.
      final inPlace = compute([item('press')], [for (var i = 1; i <= 3; i++) set('hack', i)],
          plan: SessionPlan([switched('press', 'hack', [x, x, x])]));
      final now = [item('press'), item('hack', order: 1)];
      expect(inPlace.apply(now, inPlace.defaultSelection).map((i) => i.exerciseId), ['press', 'hack']);
    });

    test('the order goes by item: a switched item keeps its place whichever exercise it ends with', () {
      final items = [item('press'), item('curl', order: 1)];
      final c = compute(items, [
        for (var i = 1; i <= 3; i++) set('curl', i, minute: i),
        for (var i = 1; i <= 3; i++) set('hack', i, minute: 10 + i),
      ], plan: SessionPlan([planned('curl', [x, x, x]), switched('press', 'hack', [x, x, x])]));
      expect(describe(c), ['replace press→hack 5×100.0', 'order curl,hack']);
      final all = c.apply(items, {for (final ch in c.changes) ch.id})
        ..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
      expect([for (final i in all) (i.id, i.exerciseId)], [('item-curl', 'curl'), ('item-press', 'hack')]);
      final orderOnly = c.apply(items, {'order:'})..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
      expect([for (final i in orderOnly) (i.id, i.exerciseId)], [('item-curl', 'curl'), ('item-press', 'press')],
          reason: 'the replacement unticked: the press, in the new order');
    });

    test('the tables keep "replaces" through JSON; one from before has none', () {
      final plan = SessionPlan([planned('press', [x]), standIn('press', 'hack', [x, x])]);
      final back = SessionPlan.fromJson(jsonDecode(jsonEncode(plan.toJson())))!;
      expect([for (final e in back.exercises) (e.itemId, e.replaces)], [('item-press', null), (null, 'item-press')]);
      expect(back.exercisesFor('item-press'), ['press', 'hack']);
      expect(jsonEncode(planned('press', [x]).toJson()), isNot(contains('replaces')));
      expect(PlannedExercise.fromJson({'exercise': 'hack', 'item': null, 'replaces': 3, 'rows': [], 'rest': 90}),
          isNull);
    });

    // The merge of main into p5b, review fixes: the lifter's plan choices
    // go with the tables, so a workout reopened after a kill keeps them.
    test('the tables keep the plan choice through JSON; none, or one unreadable, is no choice', () {
      const choice = PlanChoice(applied: false, logsBefore: 2, calibrationStopped: true, calibrationKg: 45, planRows: 0);
      const withChoice = PlannedExercise(exerciseId: 'press', itemId: 'item-press', rows: [SetType.normal],
          restSeconds: 90, choice: choice);
      final back = SessionPlan.fromJson(jsonDecode(jsonEncode(SessionPlan([withChoice]).toJson())))!;
      expect(back.exercises.single.choice, choice);
      expect(jsonEncode(planned('press', [x]).toJson()), isNot(contains('plan')), reason: 'nothing chosen');
      final base = {'exercise': 'press', 'item': 'item-press', 'rows': <Object>[], 'rest': 90};
      expect(PlannedExercise.fromJson({...base, 'plan': {'applied': 'yes'}})!.choice, isNull,
          reason: 'a choice it cannot read is dropped, the tables kept');
      expect(PlannedExercise.fromJson({...base, 'plan': <String, Object>{}})!.choice, isNull);
      expect(PlanChoice.fromJson({'applied': true, 'before': 0}), const PlanChoice(applied: true, logsBefore: 0));
    });
  });

  group('saved through the store', () {
    test('one transaction; every item keeps its id, the skipped one untouched; the added one is new', () async {
      final db = await openTestDatabase();
      final store = RoutineStore(RoutineRepository(db.db));
      final squat = RoutineExercise(
          id: 'item-squat', routineId: 'legs', exerciseId: 'seed-back-squat', targetSets: 3,
          targetReps: 5, targetWeight: 100, orderInRoutine: 0);
      final curl = RoutineExercise(
          id: 'item-curl', routineId: 'legs', exerciseId: 'seed-bicep-curl', targetSets: 3,
          targetReps: 10, targetWeight: 12.5, orderInRoutine: 1, restSeconds: 60);
      await store.save(legs, [squat, curl]);
      await store.load();

      final c = RoutineChangeSet.compute(
        routine: legs,
        items: store.itemsFor('legs'),
        sets: [
          for (var i = 1; i <= 4; i++) set('seed-back-squat', i, kg: 102.5),
          set('seed-cable-crunch', 1, kg: 30, reps: 15),
        ],
        restFor: (_) => 75,
      );
      expect(c.skipped.single.id, 'item-curl');
      await c.save(store, {for (final ch in c.changes) ch.id});

      final after = store.itemsFor('legs');
      expect(after.map((i) => i.id).take(2), ['item-squat', 'item-curl'], reason: 'ids stable');
      expect((after[0].targetSets, after[0].targetWeight), (4, 102.5));
      expect(after[1].toMap(), curl.toMap(), reason: 'the skipped exercise is kept as it was');
      expect(after[2].exerciseId, 'seed-cable-crunch');
      expect(after[2].id, isNot(anyOf('item-squat', 'item-curl')));
      expect(store.routines.single.name, 'Legs');

      // A second apply of the same change set keeps the same ids too.
      await c.save(store, {for (final ch in c.changes) ch.id});
      expect(store.itemsFor('legs').map((i) => i.id), after.map((i) => i.id));
    });

    test('a replacement is saved in the same transaction, the item keeping its id and order', () async {
      final db = await openTestDatabase();
      final store = RoutineStore(RoutineRepository(db.db));
      const press = RoutineExercise(
          id: 'item-press', routineId: 'legs', exerciseId: 'seed-leg-press', targetSets: 3,
          targetReps: 10, targetRepsMax: 12, targetWeight: 160, orderInRoutine: 0, restSeconds: 150,
          setRestOverrides: [null, 180]);
      const curl = RoutineExercise(
          id: 'item-curl', routineId: 'legs', exerciseId: 'seed-bicep-curl', targetSets: 3,
          targetReps: 10, targetWeight: 12.5, orderInRoutine: 1);
      await store.save(legs, [press, curl]);
      final c = RoutineChangeSet.compute(
        routine: legs,
        items: store.itemsFor('legs'),
        sets: [for (var i = 1; i <= 3; i++) set('seed-back-squat', i, kg: 80, reps: 10)],
        plan: const SessionPlan([
          PlannedExercise(exerciseId: 'seed-back-squat', itemId: 'item-press', rows: [x, x, x], restSeconds: 150),
        ]),
        restFor: (_) => 90,
      );
      expect(c.defaultSelection, {'replace:item-press'});
      await c.save(store, c.defaultSelection);
      final after = store.itemsFor('legs');
      expect([for (final i in after) (i.id, i.exerciseId)],
          [('item-press', 'seed-back-squat'), ('item-curl', 'seed-bicep-curl')]);
      expect((after.first.targetWeight, after.first.targetRepsMax), (80.0, 12));
      expect(after.first.setRestOverrides, [null, 180], reason: 'its rest plan stays');
      expect(after[1].toMap(), curl.toMap());
    });

    test('a routine deleted meanwhile is an error, not a new routine', () async {
      final db = await openTestDatabase();
      final store = RoutineStore(RoutineRepository(db.db));
      final c = RoutineChangeSet.compute(
          routine: legs, items: [item('seed-back-squat')], sets: [
        for (var i = 1; i <= 4; i++) set('seed-back-squat', i),
      ], restFor: (_) => 90);
      await expectLater(c.save(store, c.defaultSelection), throwsStateError);
      expect(store.routines, isEmpty);
    });
  });

  group('save as routine', () {
    test("a new routine planned as the workout was done, in the order it was done", () {
      var id = 0;
      final items = RoutineFromSession.items(
        routineId: 'new',
        sets: [
          set('row', 1, kg: 50, reps: 10, minute: 30),
          set('squat', 1, kg: 40, type: w, minute: 1),
          set('squat', 2, kg: 100, minute: 5),
          set('squat', 3, kg: 100, minute: 8),
          set('row', 2, kg: 50, reps: 10, minute: 32),
          set('squat', 4, kg: 90, reps: 8, type: SetType.drop, minute: 9),
        ],
        restFor: (e) => e == 'squat' ? 180 : 90,
        newId: () => 'i${id++}',
      );
      expect(items.map((i) => (i.exerciseId, i.orderInRoutine, i.targetSets, i.warmupSets, i.targetReps,
              i.targetWeight, i.restSeconds)),
          [('squat', 0, 2, 1, 5, 100.0, 180), ('row', 1, 2, 0, 10, 50.0, 90)]);
      expect(items.every((i) => i.routineId == 'new'), isTrue);
    });

    test("an imported workout's supersets are kept, as main's importer plans them", () {
      SetEntry grouped(String exercise, int n, int? group, int minute) =>
          set(exercise, n, minute: minute).copyWith(supersetGroup: () => group);
      final items = RoutineFromSession.items(
        routineId: 'new',
        sets: [
          // Hevy's superset 3 (row and curl, next to each other), then a
          // lone member of superset 5, which is no superset.
          grouped('row', 1, 3, 1), grouped('curl', 1, 3, 2), grouped('row', 2, 3, 3),
          grouped('curl', 2, 3, 4), grouped('squat', 1, 5, 10), grouped('press', 1, null, 20),
        ],
        restFor: (_) => 90,
      );
      expect(items.map((i) => (i.exerciseId, i.supersetGroup)),
          [('row', 0), ('curl', 0), ('squat', null), ('press', null)]);
    });

    test('an exercise on two cards (an import\'s, or the same exercise twice) is two items', () {
      SetEntry card(int occurrence, int n, double kg, int minute) =>
          set('bench', n, kg: kg, minute: minute).copyWith(occurrence: occurrence);
      final items = RoutineFromSession.items(
        routineId: 'new',
        sets: [for (var i = 1; i <= 3; i++) ...[card(0, i, 100, i), card(1, i, 60, 20 + i)]],
        restFor: (_) => 90,
      );
      expect([for (final i in items) (i.exerciseId, i.targetSets, i.targetWeight)],
          [('bench', 3, 100.0), ('bench', 3, 60.0)],
          reason: 'each card its own item, so the routine\'s workout has both cards again');
    });

    group('a day of holds and runs (schema v6)', () {
      SetEntry timed(String exercise, int n, {int? seconds, double? meters, double kg = 0,
              SetType type = SetType.normal}) =>
          set(exercise, n, reps: 0, kg: kg, type: type)
              .copyWith(durationSeconds: () => seconds, distanceM: () => meters);
      List<RoutineExercise> saved() => RoutineFromSession.items(
            routineId: 'new',
            sets: [
              timed('plank', 1, seconds: 30, type: w),
              timed('plank', 2, seconds: 60),
              timed('plank', 3, seconds: 60),
              timed('plank', 4, seconds: 45),
              timed('run', 1, seconds: 1500, meters: 5000),
              set('squat', 1),
            ],
            restFor: (_) => 90,
          );

      test('while timed sets are off, is planned by reps, as before v6', () {
        TimedSets.enabled = false;
        addTearDown(() => TimedSets.enabled = true);
        expect(saved().map((i) => (i.exerciseId, i.targetReps, i.targetDurationSeconds)),
            [('plank', 1, null), ('run', 1, null), ('squat', 5, null)],
            reason: 'the builder and the workout screen take reps only');
      });

      test('with them on, is planned by its time and distance', () {
        TimedSets.enabled = true;
        addTearDown(() => TimedSets.enabled = true);
        expect(
            saved().map((i) => (i.exerciseId, i.targetSets, i.warmupSets, i.targetReps,
                i.targetDurationSeconds, i.targetDistanceM)),
            [('plank', 3, 1, 0, 60, null), ('run', 1, 0, 0, 1500, 5000.0), ('squat', 1, 0, 5, null, null)],
            reason: 'the most frequent working time; a reps lift as before');
      });
    });

    test("a day of holds proposes no reps target for the routine's item", () {
      final hold = item('plank', reps: 0, sets: 2).copyWith(targetDurationSeconds: () => 45);
      final changes = RoutineChangeSet.compute(
        routine: legs,
        items: [hold, item('squat', order: 1)],
        sets: [
          for (var i = 1; i <= 2; i++)
            set('plank', i, reps: 0, kg: 0).copyWith(durationSeconds: () => 60),
          for (var i = 1; i <= 3; i++) set('squat', i, reps: 0, kg: 100).copyWith(durationSeconds: () => 20),
        ],
        restFor: (_) => 90,
      );
      expect(changes.changes.where((c) => c.kind == RoutineChangeKind.target), isEmpty,
          reason: '0 reps would break the metric CHECK of the reps item');
    });

    test('names are unique among the routines', () {
      expect(RoutineFromSession.uniqueName('Legs', ['Push']), 'Legs');
      expect(RoutineFromSession.uniqueName('Legs', ['legs ', 'Legs (2)']), 'Legs (3)');
      expect(RoutineFromSession.uniqueName('  ', const []), 'Workout');
    });

    test('a freeform workout saved as a routine becomes its first workout', () async {
      final db = await openTestDatabase();
      final repo = SessionRepository(db.db);
      final routines = RoutineStore(RoutineRepository(db.db));
      final history = HistoryStore(repo);
      final session = WorkoutSession(
          id: 'today', date: start, durationSeconds: 1800, finishedAt: start.add(const Duration(minutes: 30)));
      await repo.insertSession(session);
      for (var i = 1; i <= 2; i++) {
        await repo.insertSet(set('seed-back-squat', i));
      }
      await routines.save(Routine(id: 'other', name: 'Workout Oct 6', createdAt: start), [
        RoutineExercise(
            id: 'o', routineId: 'other', exerciseId: 'seed-leg-press', targetSets: 1, targetReps: 1,
            targetWeight: 0, orderInRoutine: 0),
      ]);
      await history.load();

      final routine = await RoutineFromSession.save(
        routines: routines,
        history: history,
        session: session,
        sets: history.setsFor('today'),
        name: 'Workout Oct 6',
        restFor: (_) => 90,
      );
      expect(routine.name, 'Workout Oct 6 (2)');
      expect(routines.itemsFor(routine.id).single.targetSets, 2);
      expect(history.sessions.single.routineId, routine.id);
      expect(history.sessions.single.name, 'Workout Oct 6 (2)');
      expect((await repo.getSession('today'))!.routineId, routine.id, reason: 'stored, not just shown');
    });
  });
}
