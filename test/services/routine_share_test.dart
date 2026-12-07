import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/arabic_audit.dart';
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
      expect(json['version'], 1, reason: 'nothing in it needs version 2, so older phones read it');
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

    test("sent from Arabic the message is still English, and the sheet's lines are all Arabic (F71)", () async {
      await L10n.init();
      final shared = SharedRoutine.of(_routine, _items, sharerLibrary(), includeWeights: true);
      final english = shared.encodeText(WeightUnit.lb);
      L10n.apply(AppLanguage.arabic);
      addTearDown(L10n.reset);
      expect(shared.encodeText(WeightUnit.lb), english);

      final lines = [
        for (final e in [
          ...shared.exercises,
          const SharedExercise(name: 'Row', muscleGroup: 'Back', equipment: 'Machine', sets: 3, reps: 0,
              durationSeconds: 300, distanceM: 1000, restSeconds: 90),
          SharedExercise(name: 'Squat', muscleGroup: 'Legs', equipment: 'Barbell', sets: 3, reps: 5,
              warmupSets: 2, trainingMaxKg: 100,
              setPlan: SetPlan(const [PlannedSet(reps: 5, percent: 65), PlannedSet(reps: 5, percent: 85)])),
        ])
          e.describe(WeightUnit.kg),
      ];
      final word = RegExp('[A-Za-z]{3,}');
      expect([for (final l in lines) if (word.allMatches(l).any((m) => !keptInArabic.contains(m[0]))) l], isEmpty);
    });

    test("a folder's routines: each carries the folder, and one message adds them all", () {
      final legs = Routine(id: 'legs', name: 'Legs', createdAt: DateTime(2026));
      const squat = [
        RoutineExercise(id: 'l0', routineId: 'legs', exerciseId: 'seed-back-squat', targetSets: 5,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0),
      ];
      final push = SharedRoutine.of(_routine, _items, sharerLibrary(), folder: 'Summer');
      final leg = SharedRoutine.of(legs, squat, sharerLibrary(), folder: 'Summer');
      expect(push.toJson()['folder'], 'Summer');
      expect(push.writtenVersion, 1, reason: 'a build before folders reads past it');
      expect(SharedRoutine.decode(utf8.decode(push.encodeFile())).folder, 'Summer');
      expect(SharedRoutine.of(_routine, _items, sharerLibrary()).toJson().containsKey('folder'),
          isFalse);

      final text = SharedRoutine.encodeFolderText('Summer', [push, leg], WeightUnit.kg);
      final lines = text.split('\n');
      expect(lines.first, 'Summer: 2 routines');
      expect(lines, containsAllInOrder(['Push Day', 'Legs']));
      expect(lines.where((l) => l.startsWith(SharedRoutine.textPrefix)), hasLength(2));
      final back = SharedRoutine.decodeAll(text);
      expect(back.map((r) => r.name), ['Push Day', 'Legs']);
      expect(back.map((r) => r.folder), ['Summer', 'Summer']);
      expect(back.last.exercises.single.sets, 5);
      // One routine's message, or its file, is still one.
      expect(SharedRoutine.decodeAll(push.encodeText(WeightUnit.kg)).single.name, 'Push Day');
      expect(SharedRoutine.decodeAll(utf8.decode(push.encodeFile())).single.name, 'Push Day');
      // One of them cut short: none is added.
      final cut = text.replaceFirst(RegExp('${SharedRoutine.textPrefix}[A-Za-z0-9_-]{20}'),
          SharedRoutine.textPrefix);
      expect(() => SharedRoutine.decodeAll(cut), throwsA(isA<RoutineShareException>()));
    });

    test("a folder name this phone can't use is dropped; the routine still reads", () {
      final json = SharedRoutine.of(_routine, _items, sharerLibrary()).toJson();
      SharedRoutine read(Object? folder) =>
          SharedRoutine.fromJson({...json, 'folder': folder});
      expect(read('  Leg   days ').folder, 'Leg days');
      expect(read('My workouts').folder, isNull);
      expect(read('x' * 41).folder, isNull);
      expect(read('   ').folder, isNull);
      expect(read(42).folder, isNull);
      expect(read(42).name, 'Push Day');
    });

    test('several files for one share are named apart', () async {
      final dir = Directory.systemTemp.createTempSync('wt_share');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = RoutineShareFiles(directory: () async => dir);
      final push = SharedRoutine.of(_routine, _items, sharerLibrary());
      final written = await files.writeAll([push, push, push]);
      expect(written.map((f) => f.uri.pathSegments.last),
          ['Push Day.wtroutine', 'Push Day (2).wtroutine', 'Push Day (3).wtroutine']);
      expect(SharedRoutine.decode(written.last.readAsStringSync()).name, 'Push Day');
      // The next share empties the folder first.
      expect((await files.write(push)).existsSync(), isTrue);
      expect(dir.listSync(), hasLength(1));
    });

    test('anything else is refused with a reason', () {
      Matcher refused({bool tooNew = false}) =>
          throwsA(isA<RoutineShareException>().having((e) => e.tooNew, 'tooNew', tooNew));
      final good = SharedRoutine.of(_routine, _items, sharerLibrary());
      final json = good.toJson();
      expect(() => SharedRoutine.decode('Hello! Here is my routine'), refused());
      expect(() => SharedRoutine.decode('{"format": "other"}'), refused());
      expect(() => SharedRoutine.decode('{not json'), refused());
      expect(() => SharedRoutine.decode(jsonEncode({...json, 'version': SharedRoutine.version + 1})),
          refused(tooNew: true));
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

    test('a close name is offered, never used for the lifter; their pick goes for every item of that name '
        '(F70)', () async {
      final shared = SharedRoutine.fromJson({
        'format': SharedRoutine.format,
        'version': 1,
        'name': 'Arms',
        'exercises': [
          {'name': 'Curl', 'muscle_group': 'Biceps', 'equipment': 'Dumbbell', 'sets': 3, 'reps': 10},
          {'name': 'Zercher Carry', 'muscle_group': 'Core', 'equipment': 'Barbell', 'sets': 2, 'reps': 1},
          {'name': 'curl', 'muscle_group': 'Biceps', 'equipment': 'Dumbbell', 'sets': 2, 'reps': 15},
        ],
      });
      final plan = RoutineShareImport.plan(shared, library.all);
      final curl = plan.exercises.first;
      expect(curl.isNew, isTrue, reason: 'never a guess');
      expect(curl.closest?.id, 'seed-bicep-curl');
      expect(curl.suggestions.first.id, 'seed-bicep-curl');
      expect(plan.newExercises, 2);

      plan.use('CURL', library.find('seed-bicep-curl'));
      expect(plan.newExercises, 1, reason: 'Zercher Carry is still new');
      expect(plan.exercises.map((e) => (e.exercise?.id, e.picked)),
          [('seed-bicep-curl', true), (null, false), ('seed-bicep-curl', true)]);
      final (_, items) = await plan.build((spec) async {
        expect(spec.name, 'Zercher Carry');
        return library.addCustom(name: spec.name, muscleGroup: spec.muscleGroup, equipmentType: spec.equipment);
      });
      expect([items.first.exerciseId, items.last.exerciseId], ['seed-bicep-curl', 'seed-bicep-curl']);

      plan.use('curl', null);
      expect(plan.newExercises, 2, reason: 'back to new');

      // A name picked before (a saved alias) is that pick again, still the
      // lifter's to change.
      final again = RoutineShareImport.plan(shared, library.all, aliases: {'curl': 'seed-bicep-curl'});
      expect([again.exercises.first, again.exercises.last].map((e) => (e.exercise?.id, e.picked)),
          [('seed-bicep-curl', true), ('seed-bicep-curl', true)]);
      expect(again.exercises[1].picked, isFalse, reason: 'Zercher Carry, made above, is a sure match');
    });
  });

  group('schema v6 items (version 2)', () {
    // As once the tracking UI lands; the last test checks this build.
    setUp(() => TimedSets.enabled = true);
    tearDown(() => TimedSets.enabled = true);

    /// A custom hold (logged by time) the recipient doesn't have.
    const wallSit = Exercise(
      id: '7f1c2a9e-0000-4000-8000-000000000002',
      name: 'Wall Sit',
      muscleGroup: 'Legs',
      equipmentType: 'Bodyweight',
      isCustom: true,
      tracking: ExerciseTracking.duration,
    );
    final plan = SetPlan(const [
      PlannedSet(reps: 5, percent: 65),
      PlannedSet(reps: 5, percent: 75),
      PlannedSet(reps: 5, percent: 85, amrap: true),
    ]);
    final items = [
      RoutineExercise(
        id: 'w0', routineId: 'push', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
        targetWeight: 0, orderInRoutine: 0, restSeconds: 180, setPlan: plan, trainingMaxKg: 140,
      ),
      const RoutineExercise(
        id: 'w1', routineId: 'push', exerciseId: '7f1c2a9e-0000-4000-8000-000000000002',
        targetSets: 3, targetReps: 0, targetWeight: 0, orderInRoutine: 1, restSeconds: 60,
        targetDurationSeconds: 45,
      ),
      const RoutineExercise(
        id: 'w2', routineId: 'push', exerciseId: 'seed-leg-press', targetSets: 1, targetReps: 0,
        targetWeight: 0, orderInRoutine: 2, restSeconds: 0, targetDistanceM: 5000,
        targetDurationSeconds: 1500,
      ),
    ];
    Map<String, Exercise> sharer() => {...library.byId, wallSit.id: wallSit};

    test('a set plan, a training max and timed targets need version 2, and survive it', () {
      final shared = SharedRoutine.of(_routine, items, sharer(), includeWeights: true);
      final json = jsonDecode(utf8.decode(shared.encodeFile())) as Map<String, Object?>;
      expect(json['version'], 2);
      final back = SharedRoutine.decode(utf8.decode(shared.encodeFile()));
      final [squat, hold, run] = back.exercises;
      expect((squat.setPlan, squat.trainingMaxKg, squat.reps), (plan, 140.0, 5));
      expect((hold.reps, hold.durationSeconds, hold.distanceM, hold.tracking),
          (0, 45, null, ExerciseTracking.duration));
      expect((run.reps, run.durationSeconds, run.distanceM), (0, 1500, 5000.0));
    });

    test('without weights the training max stays out; the plan goes', () {
      final shared = SharedRoutine.of(_routine, items, sharer());
      final back = SharedRoutine.decode(shared.encodeText(WeightUnit.kg));
      expect(jsonEncode(shared.toJson()), isNot(contains('training_max_kg')));
      expect((back.exercises.first.setPlan, back.exercises.first.trainingMaxKg), (plan, null));
    });

    test('the message reads a plan, a hold and a run', () {
      final lines = SharedRoutine.of(_routine, items, sharer(), includeWeights: true)
          .encodeText(WeightUnit.kg)
          .split('\n');
      expect(lines[1], '1. Back Squat: 3 sets of 5 · 5 · 5+ at 85% of 140 kg, rest 3:00');
      expect(lines[2], '2. Wall Sit: 3 × 0:45, rest 1:00');
      expect(lines[3], '3. Leg Press: 1 × 5 km in 25:00, no rest');
    });

    test('added on another phone: the items keep them, a new hold is created as a hold', () async {
      final shared = SharedRoutine.decode(utf8.decode(
          SharedRoutine.of(_routine, items, sharer(), includeWeights: true).encodeFile()));
      final (routine, added) = await RoutineShareImport.plan(shared, library.all).build((spec) =>
          library.addCustom(
              name: spec.name,
              muscleGroup: spec.muscleGroup,
              equipmentType: spec.equipment,
              tracking: spec.tracking));
      await routines.save(routine, added);
      final saved = routines.itemsFor(routine.id);
      List<Object?> v6(RoutineExercise i) =>
          [i.targetReps, i.targetDurationSeconds, i.targetDistanceM, i.setPlan, i.trainingMaxKg];
      expect([for (final i in saved) v6(i)], [for (final i in items) v6(i)]);
      final created = library.find(saved[1].exerciseId)!;
      expect((created.name, created.isCustom, created.tracking),
          ('Wall Sit', true, ExerciseTracking.duration));
    });

    test('0 reps only with a time or distance; a bad plan or training max is dropped', () {
      final back = SharedRoutine.fromJson({
        'format': SharedRoutine.format,
        'version': 2,
        'name': 'Hand edited',
        'weights': true,
        'exercises': [
          {'name': 'Plank', 'sets': 3, 'reps': 0},
          {'name': 'Plank', 'sets': 3, 'reps': 0, 'duration_seconds': 999999},
          {'name': 'Row', 'sets': 1, 'reps': 0, 'distance_m': -5},
          {
            'name': 'Squat', 'sets': 3, 'reps': 5, 'training_max_kg': -1,
            'set_plan': [{'reps': 5, 'pct': 65}, {'reps': 0}],
          },
          {'name': 'Bench', 'sets': 3, 'reps': 5, 'tracking': 'juggling'},
        ],
      });
      final [noTime, long, noDistance, squat, bench] = back.exercises;
      expect((noTime.reps, noTime.durationSeconds), (1, null), reason: 'nothing to aim at: 1 rep');
      expect((long.reps, long.durationSeconds), (0, ExerciseTracking.maxDurationSeconds));
      expect((noDistance.reps, noDistance.distanceM), (1, null));
      expect((squat.setPlan, squat.trainingMaxKg), (null, null), reason: 'one bad set: no plan');
      expect(bench.tracking, ExerciseTracking.weightReps);
    });

    test('while timed sets are off, a timed target asks for an update; a plan alone is added',
        () {
      TimedSets.enabled = false;
      final timed = SharedRoutine.of(_routine, items, sharer(), includeWeights: true);
      expect(
          () => SharedRoutine.decode(utf8.decode(timed.encodeFile())),
          throwsA(isA<RoutineShareException>()
              .having((e) => e.tooNew, 'tooNew', isTrue)
              .having((e) => e.message, 'message', contains('timed or distance targets'))));
      final planOnly = SharedRoutine.of(_routine, items.take(1).toList(), sharer(),
          includeWeights: true);
      final back = SharedRoutine.decode(utf8.decode(planOnly.encodeFile()));
      expect((back.exercises.single.setPlan, back.exercises.single.trainingMaxKg), (plan, 140.0));
    });
  });
}
