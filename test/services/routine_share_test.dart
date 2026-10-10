import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

final _routine = Routine(id: 'push', name: 'Push Day', createdAt: DateTime(2026));

const _landmine = Exercise(
  id: '7f1c2a9e-0000-4000-8000-000000000001',
  name: 'Landmine Press',
  muscleGroup: 'Shoulders',
  equipmentType: 'Barbell',
  isCustom: true,
);

/// Bench 1 warm-up + 4 × 8–12 at 60 kg with per-set rest, a superset of
/// Overhead Press and a custom Landmine Press.
const _items = [
  RoutineExercise(
    id: 'i0', routineId: 'push', exerciseId: 'seed-bench-press', targetSets: 4, targetReps: 8,
    targetRepsMax: 12, targetWeight: 60, orderInRoutine: 0, restSeconds: 120, warmupSets: 1,
    setRestOverrides: [null, 90, 150], targetRpe: 8, progression: ProgressionRule.doubleProgression,
  ),
  RoutineExercise(
    id: 'i1', routineId: 'push', exerciseId: 'seed-overhead-press', targetSets: 3, targetReps: 10,
    targetWeight: 40, orderInRoutine: 1, restSeconds: 0, supersetGroup: 0, nextRestSeconds: 120,
  ),
  RoutineExercise(
    id: 'i2', routineId: 'push', exerciseId: '7f1c2a9e-0000-4000-8000-000000000001', targetSets: 2,
    targetReps: 12, targetWeight: 25, orderInRoutine: 2, restSeconds: 60, supersetGroup: 0,
  ),
];

void main() {
  late LibraryStore library;
  late RoutineStore routines;

  setUp(() async {
    final db = (await openTestDatabase()).db;
    library = LibraryStore(ExerciseRepository(db), PhotoService.forTesting(Directory.systemTemp));
    routines = RoutineStore(RoutineRepository(db));
    await Future.wait([library.load(), routines.load()]);
  });

  Map<String, Exercise> sharerLibrary() => {...library.byId, _landmine.id: _landmine};

  /// What an item keeps through a share: everything but its ids and,
  /// without weights, its weight.
  List<Object?> targets(RoutineExercise i, {bool weight = false}) => [
        i.targetSets, i.targetReps, i.targetRepsMax, if (weight) i.targetWeight, i.orderInRoutine,
        i.restSeconds, i.rest.overrides, i.nextRestSeconds, i.warmupSets, i.targetRpe,
        i.progression, i.supersetGroup,
      ];

  group('format', () {
    test('a file round trip keeps every target; weights stay out by default', () {
      final shared = SharedRoutine.of(_routine, _items, sharerLibrary());
      expect(shared.fileName, 'Push Day.wtroutine');
      final json = jsonDecode(utf8.decode(shared.encodeFile())) as Map<String, Object?>;
      expect(json['format'], SharedRoutine.format);
      expect(json['version'], SharedRoutine.version);
      expect(json['weights'], isFalse);
      expect(jsonEncode(json), isNot(contains('weight_kg')));

      final back = SharedRoutine.decode(utf8.decode(shared.encodeFile()));
      expect(back.name, 'Push Day');
      expect(back.exercises.map((e) => e.name), ['Barbell Bench Press', 'Overhead Press', 'Landmine Press']);
      expect(back.exercises.map((e) => e.exerciseId), [..._items.map((i) => i.exerciseId)]);
      final bench = back.exercises.first;
      expect([bench.sets, bench.reps, bench.repsMax, bench.weightKg, bench.restSeconds, bench.setRestSeconds,
        bench.warmupSets, bench.rpe, bench.progression], [4, 8, 12, null, 120, [null, 90, 150], 1, 8.0,
        ProgressionRule.doubleProgression]);
      expect(back.exercises[1].supersetGroup, 0);
      expect(back.exercises[1].nextRestSeconds, 120);
    });

    test('a message reads as a list and adds the same routine, even wrapped', () {
      final shared = SharedRoutine.of(_routine, _items, sharerLibrary(), includeWeights: true);
      final text = shared.encodeText(WeightUnit.lb);
      final lines = text.split('\n');
      expect(lines.first, 'Push Day');
      expect(lines[1], '1. Barbell Bench Press: 1 warm-up + 4 × 8–12 at 132.3 lb, rest 2:00');
      expect(lines[2], '2. Overhead Press: 3 × 10 at 88.2 lb, no rest');
      expect(lines.last, startsWith(SharedRoutine.textPrefix));

      for (final pasted in [
        text,
        lines.last,
        // A chat app wrapped the long line and added text after it.
        '${lines.last.substring(0, 40)}\n${lines.last.substring(40)}\nSent from my phone',
      ]) {
        final back = SharedRoutine.decode(pasted);
        expect(back.includesWeights, isTrue);
        expect(back.exercises.map((e) => e.weightKg), [60, 40, 25]);
        expect(back.exercises.map((e) => e.name), shared.exercises.map((e) => e.name));
      }
    });

    test('anything else is refused with a reason', () {
      Matcher refused({bool tooNew = false}) =>
          throwsA(isA<RoutineShareException>().having((e) => e.tooNew, 'tooNew', tooNew));
      final good = SharedRoutine.of(_routine, _items, sharerLibrary());
      final json = good.toJson();
      expect(() => SharedRoutine.decode('Hello! Here is my routine'), refused());
      expect(() => SharedRoutine.decode('{"format": "other"}'), refused());
      expect(() => SharedRoutine.decode('{not json'), refused());
      expect(() => SharedRoutine.decode(jsonEncode({...json, 'version': 2})), refused(tooNew: true));
      expect(() => SharedRoutine.decode(jsonEncode({...json, 'exercises': []})), refused());
      expect(() => SharedRoutine.decode(jsonEncode({...json, 'name': '  '})), refused());
      final line = good.encodeText(WeightUnit.kg).split('\n').last;
      expect(() => SharedRoutine.decode(line.substring(0, line.length ~/ 2)), refused(),
          reason: 'cut short');
    });

    test('values out of range are brought into range or dropped', () {
      final back = SharedRoutine.fromJson({
        'format': SharedRoutine.format,
        'version': 1,
        'name': 'Hand edited',
        'weights': true,
        'exercises': [
          {
            'name': 'Back Squat', 'sets': 0, 'reps': 5, 'reps_max': 3, 'weight_kg': -10,
            'rest_seconds': 5000, 'rpe': 12, 'progression': 'magic', 'warmup_sets': 40,
            'superset': -1, 'set_rest_seconds': [5, 'x', null],
          },
        ],
      });
      final e = back.exercises.single;
      // An unknown rule is none (roadmap §4.11), not the lifter's level.
      expect([e.sets, e.repsMax, e.weightKg, e.restSeconds, e.rpe, e.progression, e.warmupSets,
        e.supersetGroup, e.setRestSeconds],
          [1, null, null, 900, null, ProgressionRule.none, 10, null, [15, null, null]]);
    });
  });

  group('adding', () {
    test('library exercises match by id, the sharer\'s own by name or as new ones', () async {
      final shared = SharedRoutine.decode(
          SharedRoutine.of(_routine, _items, sharerLibrary()).encodeText(WeightUnit.kg));
      final plan = RoutineShareImport.plan(shared, library.all);
      expect(plan.exercises.map((e) => e.exercise?.id),
          ['seed-bench-press', 'seed-overhead-press', null]);
      expect(plan.newExercises, 1);

      final (routine, items) = await plan.build((spec) => library.addCustom(
          name: spec.name, muscleGroup: spec.muscleGroup, equipmentType: spec.equipment));
      await routines.save(routine, items);

      expect(routine.id, isNot('push'), reason: 'a new routine');
      expect(routines.routines.single.name, 'Push Day');
      final saved = routines.itemsFor(routine.id);
      expect(saved.map((i) => i.id).toSet().intersection({'i0', 'i1', 'i2'}), isEmpty);
      expect([for (final i in saved) targets(i)], [for (final i in _items) targets(i)]);
      expect(saved.map((i) => i.targetWeight), [0, 0, 0], reason: 'weights stayed with the sharer');
      final landmine = library.find(saved.last.exerciseId)!;
      expect([landmine.name, landmine.muscleGroup, landmine.equipmentType, landmine.isCustom],
          ['Landmine Press', 'Shoulders', 'Barbell', true]);

      // Shared back again: the custom one now matches by name, not anew.
      final again = RoutineShareImport.plan(shared, library.all);
      expect(again.newExercises, 0);
      expect(again.exercises.last.exercise!.id, landmine.id);
    });

    test('with weights, the sharer\'s weights come along', () async {
      final shared = SharedRoutine.of(_routine, _items, sharerLibrary(), includeWeights: true);
      final plan = RoutineShareImport.plan(SharedRoutine.decode(utf8.decode(shared.encodeFile())),
          [...library.all, _landmine]);
      expect(plan.newExercises, 0, reason: 'the sharer\'s other phone has its custom exercise');
      final (_, items) = await plan.build((_) => throw StateError('nothing to create'));
      expect([for (final i in items) targets(i, weight: true)],
          [for (final i in _items) targets(i, weight: true)]);
    });

    test('one new exercise is made once, however often the routine uses it', () async {
      final shared = SharedRoutine.fromJson({
        'format': SharedRoutine.format,
        'version': 1,
        'name': 'Twice',
        'exercises': [
          {'name': 'Zercher Carry', 'muscle_group': 'Core', 'equipment': 'Barbell', 'sets': 2, 'reps': 1},
          {'name': 'zercher carry', 'muscle_group': 'Core', 'equipment': 'Barbell', 'sets': 2, 'reps': 1},
        ],
      });
      var made = 0;
      final (_, items) = await RoutineShareImport.plan(shared, library.all).build((spec) async {
        made++;
        return library.addCustom(name: spec.name, muscleGroup: spec.muscleGroup, equipmentType: spec.equipment);
      });
      expect(made, 1);
      expect(items.map((i) => i.exerciseId).toSet(), hasLength(1));
    });
  });
}
