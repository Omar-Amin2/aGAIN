// ProgramInstaller (roadmap §4.6's install rules, §4.13): missing exercises
// skipped and empty days not created, no exercise twice, main lifts first,
// " (2)" on a clash, rest in RestLimits, rules written out, start weights in
// lb, the running program reused, and the demo frames prefetched.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

/// A program repository whose enroll fails, as a full disk would.
class _FailingPrograms extends ProgramRepository {
  _FailingPrograms(super.db);
  bool fail = true;

  @override
  Future<void> enroll(Program program, List<ProgramDay> days) async {
    if (fail) throw StateError('disk full (test)');
    return super.enroll(program, days);
  }
}

const _test = ProgramTemplate(
  id: 'test_program',
  code: 'T1',
  name: 'Test Program',
  blurb: 'For the installer.',
  howItProgresses: 'Somehow.',
  level: ExperienceLevel.beginner,
  equipment: EquipmentAccess.gym,
  rule: ProgressionRule.doubleProgression,
  days: [
    RoutineTemplate('Day A', [
      // Accessory first: the squat must move up ahead of it.
      ItemTemplate('fedb-Lying_Leg_Curls', 2, 10, repsMax: 15, startKg: 10),
      ItemTemplate('seed-leg-press', 3, 8, repsMax: 12, startKg: 40),
      ItemTemplate('seed-back-squat', 3, 5, startKg: 20, rest: 1000, rule: ProgressionRule.linear),
      ItemTemplate('fedb-No_Such_Exercise', 3, 10),
      ItemTemplate('seed-leg-press', 2, 10),
      ItemTemplate('seed-bench-press', 3, 5, repsMax: 5, rest: 5, rule: ProgressionRule.rpe, targetRpe: 8),
    ]),
    RoutineTemplate('Ghost Day', [ItemTemplate('fedb-Also_Missing', 3, 10)]),
    RoutineTemplate('Day B', [ItemTemplate('fedb-Dead_Bug', 2, 8, repsMax: 12, rest: 45)]),
  ],
);

void main() {
  late Map<String, Exercise> library;
  late RoutineRepository routineRepo;
  late _FailingPrograms programRepo;
  late RoutineStore store;
  late List<List<String>> prefetched;

  setUp(() async {
    final db = await openTestDatabase(library: bundledLibrary);
    library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
    routineRepo = RoutineRepository(db.db);
    programRepo = _FailingPrograms(db.db)..fail = false;
    store = RoutineStore(routineRepo, programs: programRepo);
    await store.load();
    prefetched = [];
  });

  ProgramInstaller installer() => ProgramInstaller(
        routines: store,
        findExercise: (id) => library[id],
        prefetch: (exercises) async => prefetched.add([for (final e in exercises) e.id]..sort()),
      );

  Future<List<String>> captureLogs(Future<void> Function() body) async {
    final logs = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
    try {
      await body();
    } finally {
      debugPrint = original;
    }
    return logs;
  }

  test('the install rules, on a template that breaks every one', () async {
    await store.save(Routine(id: 'mine', name: 'day a', createdAt: DateTime(2025)), const []);
    await store.save(Routine(id: 'mine2', name: 'Day A (2)', createdAt: DateTime(2025)), const []);
    late InstalledProgram installed;
    final logs = await captureLogs(() async => installed = await installer().install(_test, WeightUnit.kg));

    // Ghost Day lost its only exercise, so it isn't created.
    expect(installed.days.map((r) => (r.name, r.programDay)), [('Day A (3)', 0), ('Day B', 1)],
        reason: '"day a" and "Day A (2)" are taken, whatever the case');
    expect(logs.where((l) => l.contains('fedb-No_Such_Exercise')), hasLength(1));
    expect(logs.where((l) => l.contains('Ghost Day')), isNotEmpty);
    expect(logs.where((l) => l.contains('twice')), hasLength(1));

    final a = store.itemsFor(installed.days.first.id);
    expect(a.map((i) => i.exerciseId), [
      'seed-back-squat', // a main lift, moved ahead of the leg curl
      'seed-bench-press',
      'fedb-Lying_Leg_Curls',
      'seed-leg-press', // once: the second row is skipped
    ]);
    expect(a.map((i) => i.orderInRoutine), [0, 1, 2, 3]);
    final squat = a[0], bench = a[1], curl = a[2], press = a[3];
    expect((squat.restSeconds, bench.restSeconds), (900, 15), reason: 'rest into RestLimits');
    expect(curl.restSeconds, 90, reason: "the program's rest");
    expect((squat.progression, bench.progression, curl.progression),
        (ProgressionRule.linear, ProgressionRule.rpe, ProgressionRule.doubleProgression),
        reason: 'every rule written out, none left to the level');
    expect(bench.targetRpe, 8);
    expect(bench.targetRepsMax, isNull, reason: '5–5 is just 5');
    expect((press.targetSets, press.targetReps, press.targetRepsMax, press.targetWeight), (3, 8, 12, 40.0),
        reason: 'the first row of it wins');
    expect(store.itemsFor(installed.days[1].id).single.targetWeight, 0, reason: 'bodyweight');
  });

  test('main lifts first keeps everything else in the template\'s order', () {
    final days = ProgramInstaller.plan(_test, unit: WeightUnit.kg, findExercise: (id) => library[id]);
    expect(days.first.items.map((i) => i.exercise.id),
        ['seed-back-squat', 'seed-bench-press', 'fedb-Lying_Leg_Curls', 'seed-leg-press']);
    // A real program needs no moving: B1's machines stay first.
    final b1 = ProgramInstaller.plan(StarterPrograms.starterFullBody,
        unit: WeightUnit.kg, findExercise: (id) => library[id]);
    expect(b1.first.items.map((i) => i.exercise.id),
        StarterPrograms.starterFullBody.days.first.items.map((i) => i.exerciseId));
  });

  test('start weights in lb round down to what a pound gym loads, stored in kg', () async {
    final installed = await installer().install(StarterPrograms.starterFullBody, WeightUnit.lb);
    String lb(String routineId, int i) =>
        WeightUnit.lb.format(store.itemsFor(routineId)[i].targetWeight);
    final a = installed.days[0].id, b = installed.days[1].id;
    expect([for (var i = 0; i < 5; i++) lb(a, i)], ['80 lb', '30 lb', '50 lb', '10 lb', '20 lb'],
        reason: '40 kg leg press is 88 lb: down to the 10 lb stack step');
    expect([for (var i = 0; i < 5; i++) lb(b, i)], ['15 lb', '40 lb', '10 lb', '20 lb', '0 lb'],
        reason: 'the 8 kg goblet squat moves in dumbbell steps: 15 lb');

    final barbell = await installer().install(StarterPrograms.barbellBasics, WeightUnit.lb);
    final ba = barbell.days[0].id, bb = barbell.days[1].id;
    expect([for (var i = 0; i < 4; i++) lb(ba, i)], ['45 lb', '45 lb', '65 lb', '50 lb'],
        reason: 'never under the 45 lb bar; 30 kg row is 66 lb, so 65');
    expect(lb(bb, 2), '80 lb', reason: 'a deadlift moves in 10 lb');
    expect(store.itemsFor(ba).first.targetWeight, closeTo(20.41, 0.01));

    final kg = await installer().install(StarterPrograms.dumbbellBasics, WeightUnit.kg);
    expect(store.itemsFor(kg.days[0].id).map((i) => i.targetWeight), [8, 5, 8, 5, 0],
        reason: "in kg, the program's own numbers");
  });

  test('the running program from the same template is reused, not installed twice', () async {
    final first = await installer().install(StarterPrograms.starterFullBody, WeightUnit.kg);
    final again = await installer().install(StarterPrograms.starterFullBody, WeightUnit.lb);
    expect(again.reused, isTrue);
    expect(again.program.id, first.program.id);
    expect(again.days.map((r) => r.id), first.days.map((r) => r.id));
    expect(store.routines, hasLength(2));
    expect(store.programs, hasLength(1));

    // Another template: a fresh program, and the first ends.
    final other = await installer().install(StarterPrograms.barbellBasics, WeightUnit.kg);
    expect(other.reused, isFalse);
    expect(store.activeProgram?.id, other.program.id);
    expect(store.findProgram(first.program.id)?.isActive, isFalse);
    expect(store.routines, hasLength(4));
    // B1 again: it ended, so it is installed afresh, names clashing.
    final back = await installer().install(StarterPrograms.starterFullBody, WeightUnit.kg);
    expect(back.reused, isFalse);
    expect(back.days.map((r) => r.name), ['Full Body A (2)', 'Full Body B (2)']);
  });

  test('a running program whose days were all deleted has ended, so it installs afresh', () async {
    final first = await installer().install(StarterPrograms.noEquipment, WeightUnit.kg);
    await store.delete(first.first.id);
    expect(store.activeProgram, isNull);
    final again = await installer().install(StarterPrograms.noEquipment, WeightUnit.kg);
    expect(again.reused, isFalse);
    expect(again.days.single.name, 'Full Body');
  });

  test("prefetches the program's demo frames on every install, reused or not", () async {
    await installer().install(StarterPrograms.dumbbellBasics, WeightUnit.kg);
    final ids = StarterPrograms.dumbbellBasics.exerciseIds.toList()..sort();
    expect(prefetched, [ids]);
    await installer().install(StarterPrograms.dumbbellBasics, WeightUnit.kg);
    expect(prefetched, [ids, ids], reason: 'a reused program still gets its pictures');
    // A failing prefetch never fails the install.
    final failing = ProgramInstaller(
      routines: store,
      findExercise: (id) => library[id],
      prefetch: (_) async => throw StateError('offline'),
    );
    await captureLogs(() async {
      final installed = await failing.install(StarterPrograms.noEquipment, WeightUnit.kg);
      expect(installed.days, hasLength(1));
      await Future<void>.delayed(Duration.zero);
    });
  });

  test('a failed enroll rethrows and leaves nothing behind', () async {
    programRepo.fail = true;
    await expectLater(installer().install(StarterPrograms.starterFullBody, WeightUnit.kg),
        throwsStateError);
    expect(store.routines, isEmpty);
    expect(store.programs, isEmpty);
    expect(prefetched, isEmpty, reason: 'nothing was installed');
  });

  test('a template with nothing in the library throws instead of enrolling an empty program',
      () async {
    final none = ProgramInstaller(routines: store, findExercise: (_) => null);
    await captureLogs(() async {
      await expectLater(none.install(StarterPrograms.phul, WeightUnit.kg), throwsStateError);
    });
    expect(store.programs, isEmpty);
  });

  test("a day's estimate: 40 s a set plus the rest between them", () {
    final a = ProgramInstaller.plan(StarterPrograms.starterFullBody,
            unit: WeightUnit.kg, findExercise: (id) => library[id])
        .first;
    // 13 sets × 40 s, rest 11 × 90 + 2 × 60, minus the last set's 60.
    expect(a.estimate, const Duration(seconds: 13 * 40 + 11 * 90 + 2 * 60 - 60));
    expect(a.items.first.targetLabel, '3 × 8–12');
  });
}
