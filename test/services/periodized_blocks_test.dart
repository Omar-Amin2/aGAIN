// Pro's periodized blocks: A2 Strength Wave (a four-week block whose volume
// climbs, then a deload) and the training max raised after a cycle, by
// Wendler's rule: 2.5 kg upper, 5 kg lower, kept when the last "+" set
// missed its reps.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/services/training_max_raise.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';
import '../support/blocks.dart';

void main() {
  group('A2 Strength Wave', () {
    final wave = StarterPrograms.strengthWave;

    test('Pro from the start: never in the free list or a recommendation; found by id', () {
      expect(ProPrograms.ids, contains(wave.id));
      expect(StarterPrograms.all, isNot(contains(wave)));
      for (final level in ExperienceLevel.values) {
        expect(StarterPrograms.recommend(level, 4, EquipmentAccess.gym), isNot(contains(wave)));
      }
      expect(StarterPrograms.byId('pro_strength_wave'), same(wave));
    });

    test('four weeks of four days: a top set, back-off sets that climb, a deload', () {
      expect(wave.days, hasLength(16));
      expect(wave.trainingMaxLifts,
          ['seed-back-squat', 'seed-bench-press', 'fedb-Barbell_Deadlift', 'seed-overhead-press']);
      int sets(int day) => wave.days[day].items.first.plan!.length;
      expect([sets(0), sets(4), sets(8), sets(12)], [4, 5, 6, 3], reason: 'the volume ramps, then deloads');
      final w3 = wave.days[8].items.first.plan!;
      expect((w3.first.percent, w3.first.amrap), (85, true), reason: "week 3's top set as many as possible");
      expect(wave.days[12].items.first.plan!.every((s) => s.percent! <= TrainingMaxRaise.deloadTopPercent), isTrue);
      expect(wave.days[4].items[1].sets, 4, reason: 'accessories go from 3 sets to 4');
    });
  });

  // C8: a hypertrophy block, Renaissance Periodization's mesocycle on the
  // six-day push, pull and legs split.
  group('A3 Hypertrophy PPL', () {
    final ppl = StarterPrograms.pplHypertrophy;

    test('Pro from the start: never in the free list or a recommendation; found by id', () {
      expect(ProPrograms.ids, contains(ppl.id));
      expect(StarterPrograms.proOnly, contains(ppl));
      expect(StarterPrograms.all, isNot(contains(ppl)));
      for (final level in ExperienceLevel.values) {
        for (final perWeek in [3, 4, 6]) {
          expect(StarterPrograms.recommend(level, perWeek, EquipmentAccess.gym), isNot(contains(ppl)));
        }
      }
      expect(StarterPrograms.byId('pro_ppl_hypertrophy'), same(ppl));
    });

    test('four weeks of six days: each main lift a set more a week as its load climbs, then a deload', () {
      expect(ppl.days, hasLength(24));
      expect(ppl.days.take(6).map((d) => d.name),
          ['PPL W1 Push A', 'PPL W1 Pull A', 'PPL W1 Legs A', 'PPL W1 Push B', 'PPL W1 Pull B', 'PPL W1 Legs B']);
      expect(ppl.trainingMaxLifts, [
        'seed-bench-press',
        'fedb-Bent_Over_Barbell_Row',
        'seed-back-squat',
        'seed-overhead-press',
        'seed-lat-pulldown',
        'fedb-Romanian_Deadlift',
      ]);
      List<PlannedSet> main(int day) => ppl.days[day].items.first.plan!;
      expect([for (final w in [0, 6, 12, 18]) main(w).length], [3, 4, 5, 2], reason: 'the volume ramps, then deloads');
      expect([for (final w in [0, 6, 12, 18]) main(w).first.percent], [70, 72.5, 75, 55]);
      expect([for (final w in [0, 6, 12, 18]) main(w).every((s) => s.reps == 10)], everyElement(isTrue));
      expect([for (final d in ppl.days) for (final s in d.items.first.plan!) if (s.amrap) d.name],
          ['PPL W3 Push A', 'PPL W3 Pull A', 'PPL W3 Legs A', 'PPL W3 Push B', 'PPL W3 Pull B', 'PPL W3 Legs B'],
          reason: "week 3's last set as many as possible: what the raise reads");
      for (final (k, d) in ppl.days.indexed) {
        final deload = k >= 18;
        expect(d.items.first.warmups, deload ? 0 : 2, reason: d.name);
        expect(d.items.first.plan!.every((s) => s.percent! <= TrainingMaxRaise.deloadTopPercent), deload,
            reason: d.name);
        for (final i in d.items.skip(1)) {
          expect((i.sets, ppl.ruleOf(i), i.repsMax != null),
              deload ? (2, ProgressionRule.none, true) : (3, ProgressionRule.doubleProgression, true),
              reason: '${d.name} ${i.exerciseId}');
        }
      }
    });

    test("the Pro programs pass the starter programs' checks: ranges, rest, no exercise twice in a day", () {
      for (final t in StarterPrograms.proOnly) {
        for (final d in t.days) {
          expect(d.items.map((i) => i.exerciseId).toSet(), hasLength(d.items.length), reason: '${t.code} ${d.name}');
          for (final i in d.items) {
            final where = '${t.code} ${d.name} ${i.exerciseId}';
            expect(i.sets, inInclusiveRange(1, 10), reason: where);
            expect(i.reps, inInclusiveRange(1, 30), reason: where);
            if (i.repsMax != null) expect(i.repsMax!, greaterThan(i.reps), reason: where);
            expect(RestLimits.clamp(t.restOf(i)), t.restOf(i), reason: where);
          }
        }
      }
    });

    test("after the deload, a W1 accessory goes on from W3, not from the deload's 2 sets", () async {
      final db = await openTestDatabase(library: bundledLibrary);
      final library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
      final store = RoutineStore(RoutineRepository(db.db), programs: ProgramRepository(db.db));
      await store.load();
      final installed = await installWhole(
          ProgramInstaller(routines: store, findExercise: (id) => library[id], prefetch: (_) async {}), store, ppl, WeightUnit.kg,
          trainingMaxes: {for (final id in ppl.trainingMaxLifts) id: 100});
      Routine day(String name) => installed.days.singleWhere((r) => r.name == name);
      final repo = SessionRepository(db.db);
      const press = 'fedb-Incline_Dumbbell_Press';
      final now = DateTime(2026, 10, 1, 18);
      // [sets] × 12 at 30 kg: W3's top of the 8–12 range, then the deload's planned 2.
      Future<void> did(String id, Routine routine, int daysAgo, int sets) async {
        final date = now.subtract(Duration(days: daysAgo));
        await repo.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 3600, routineId: routine.id));
        for (var n = 1; n <= sets; n++) {
          await repo.insertSet(SetEntry(
              id: '$id-$n', sessionId: id, exerciseId: press, actualReps: 12, actualWeight: 30, setNumber: n,
              loggedAt: date.add(Duration(minutes: n))));
        }
        await repo.finishSession(id, 3600, date.add(const Duration(hours: 1)));
      }

      await did('w3', day('PPL W3 Push A'), 8, 3);
      await did('deload', day('PPL Deload Push A'), 2, 2);
      final deloadDays = SessionPlanner.deloadDaysIn(store);
      expect(deloadDays, {for (final d in installed.days.skip(18)) d.id});
      final w1 = store.itemsFor(day('PPL W1 Push A').id).singleWhere((i) => i.exerciseId == press);
      final settings = ProgressionSettings.preset(ExperienceLevel.advanced);
      final s = (await SessionPlanner.load(repo,
              items: [w1], library: library, settings: settings, deloadDays: deloadDays, now: now))[w1.id]!
          .suggestion;
      expect(s.basis.first.sessionId, 'w3');
      expect((s.action, s.reason.runtimeType, s.weightKg), (ProgressionAction.increase, TopOfRangeReason, 32.5));
      final read = await SessionPlanner.load(repo, items: [w1], library: library, settings: settings, now: now);
      expect(read[w1.id]!.suggestion.reason, isA<IncompleteReason>(), reason: 'what the deload read as before');
    });
  });

  group('the training max raise', () {
    late Map<String, Exercise> library;
    late RoutineStore store;
    late List<Routine> days;
    final sessions = <WorkoutSession>[];
    final sets = <String, List<SetEntry>>{};

    setUp(() async {
      sessions.clear();
      sets.clear();
      final db = await openTestDatabase(library: bundledLibrary);
      library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
      store = RoutineStore(RoutineRepository(db.db), programs: ProgramRepository(db.db));
      await store.load();
      final installed = await ProgramInstaller(routines: store, findExercise: (id) => library[id], prefetch: (_) async {})
          .install(StarterPrograms.fiveThreeOne, WeightUnit.kg, now: DateTime(2026, 9, 1), trainingMaxes: {
        'seed-back-squat': 120,
        'seed-bench-press': 80,
        'fedb-Barbell_Deadlift': 150,
        'seed-overhead-press': 50,
      });
      days = installed.days;
    });

    Routine day(String name) => days.singleWhere((r) => r.name == name);

    /// [routine]'s main lift logged on [date], working set k with
    /// [repsBySet]'s reps (5 by default), after [warmups] warm-up rows.
    void log(Routine routine, DateTime date, {Map<int, int> repsBySet = const {}, int warmups = 0}) {
      final id = 's${sessions.length}';
      sessions.add(WorkoutSession(id: id, date: date, durationSeconds: 3000, routineId: routine.id));
      final main = store.itemsFor(routine.id).first;
      sets[id] = [
        for (var w = 1; w <= warmups; w++)
          SetEntry(
            id: '$id-w$w',
            sessionId: id,
            exerciseId: main.exerciseId,
            actualReps: 5,
            actualWeight: 20,
            setNumber: w,
            setType: SetType.warmup,
          ),
        for (var k = 1; k <= main.targetSets; k++)
          SetEntry(
            id: '$id-$k',
            sessionId: id,
            exerciseId: main.exerciseId,
            actualReps: repsBySet[k] ?? 5,
            actualWeight: 60,
            setNumber: warmups + k,
          ),
      ];
    }

    List<RaiseLift> propose(WeightUnit unit, {DateTime? since}) => TrainingMaxRaise.propose(
          routines: days,
          itemsFor: store.itemsFor,
          sessions: sessions,
          setsBySession: sets,
          findExercise: (id) => library[id],
          unit: unit,
          since: since,
        );

    test('upper lifts go up 2.5 kg, lower 5 kg; in lb, 5 and 10', () {
      expect(TrainingMaxRaise.isLower(library['seed-back-squat']), isTrue);
      expect(TrainingMaxRaise.isLower(library['fedb-Barbell_Deadlift']), isTrue);
      expect(TrainingMaxRaise.isLower(library['seed-bench-press']), isFalse);
      expect({for (final l in propose(WeightUnit.kg)) l.exerciseId: l.nextKg}, {
        'seed-back-squat': 125,
        'seed-bench-press': 82.5,
        'fedb-Barbell_Deadlift': 155,
        'seed-overhead-press': 52.5,
      });
      final bench = propose(WeightUnit.lb).firstWhere((l) => l.exerciseId == 'seed-bench-press');
      expect(WeightUnit.lb.fromKg(bench.nextKg - bench.currentKg), closeTo(5, 1e-9));
    });

    test('a last "+" set short of its reps keeps that lift\'s training max', () {
      // W1 Bench: 5, 5, 5+ planned; the + set got 3. A deload after it has no + set.
      log(day('5/3/1 W1 Bench'), DateTime(2026, 9, 3), repsBySet: {3: 3});
      log(day('5/3/1 Deload Bench'), DateTime(2026, 9, 24));
      // W3 Squat: 5, 3, 1+; the + set got 4.
      log(day('5/3/1 W3 Squat'), DateTime(2026, 9, 17), repsBySet: {3: 4});
      final byId = {for (final l in propose(WeightUnit.kg)) l.exerciseId: l};
      expect((byId['seed-bench-press']!.nextKg, byId['seed-bench-press']!.missedReps), (80, true));
      expect((byId['seed-back-squat']!.nextKg, byId['seed-back-squat']!.missedReps), (125, false));
    });

    test('a W1 "+" set short behind warm-ups keeps the max, though W3\'s 1+ came after (F254)', () {
      // Warm-ups at the top push the 5+ set to row 6: it is still working set 3.
      log(day('5/3/1 W1 Bench'), DateTime(2026, 9, 3), repsBySet: {3: 3}, warmups: 3);
      log(day('5/3/1 W2 Bench'), DateTime(2026, 9, 10), repsBySet: {3: 6});
      log(day('5/3/1 W3 Bench'), DateTime(2026, 9, 17), repsBySet: {3: 4});
      final bench = propose(WeightUnit.kg).firstWhere((l) => l.exerciseId == 'seed-bench-press');
      expect((bench.nextKg, bench.missedReps), (80, true));
      expect(bench.plusSets,
          const [PlusSet(planned: 5, done: 3), PlusSet(planned: 3, done: 6), PlusSet(planned: 1, done: 4)]);

      // A cycle since the last raise leaves the old miss out.
      final next =
          propose(WeightUnit.kg, since: DateTime(2026, 9, 5)).firstWhere((l) => l.exerciseId == 'seed-bench-press');
      expect((next.nextKg, next.missedReps), (82.5, false));
      expect(next.plusSets, hasLength(2));
    });

    test('the cycle is done once every deload day was done since the last raise', () {
      final since = DateTime(2026, 9, 1);
      bool done() => TrainingMaxRaise.cycleDone(
          routines: days, itemsFor: store.itemsFor, sessions: sessions, since: since);
      expect(TrainingMaxRaise.deloadDays(days, store.itemsFor).map((r) => r.name),
          ['5/3/1 Deload Squat', '5/3/1 Deload Bench', '5/3/1 Deload Deadlift', '5/3/1 Deload Press']);
      for (final (i, name) in ['Squat', 'Bench', 'Deadlift'].indexed) {
        log(day('5/3/1 Deload $name'), DateTime(2026, 9, 25 + i));
      }
      expect(done(), isFalse);
      log(day('5/3/1 Deload Press'), DateTime(2026, 9, 28));
      expect(done(), isTrue);
      expect(
          TrainingMaxRaise.cycleDone(
              routines: days, itemsFor: store.itemsFor, sessions: sessions, since: DateTime(2026, 9, 29)),
          isFalse,
          reason: 'raised since');
    });

    test('cycles end one after another, for a lifter who never raises too (F253)', () {
      final since = DateTime(2026, 9, 1);
      WorkoutSession? end() => TrainingMaxRaise.lastCycleEnd(
          routines: days, itemsFor: store.itemsFor, sessions: sessions, since: since);
      const lifts = ['Squat', 'Bench', 'Deadlift', 'Press'];
      for (final (i, name) in lifts.indexed) {
        log(day('5/3/1 Deload $name'), DateTime(2026, 9, 25 + i));
      }
      expect(end()?.id, sessions.last.id, reason: "the first cycle's last deload day");
      final first = sessions.last.id;
      log(day('5/3/1 W1 Squat'), DateTime(2026, 10, 2));
      log(day('5/3/1 Deload Squat'), DateTime(2026, 10, 23));
      expect(end()?.id, first, reason: "the next cycle's first deload day ends nothing");
      for (final (i, name) in lifts.skip(1).indexed) {
        log(day('5/3/1 Deload $name'), DateTime(2026, 10, 24 + i));
      }
      expect(end()?.id, sessions.last.id, reason: 'its last one does');
      expect(
          TrainingMaxRaise.lastCycleEnd(
              routines: days, itemsFor: store.itemsFor, sessions: sessions, since: DateTime(2026, 10, 27)),
          isNull,
          reason: 'raised since');
    });

    test('applying writes the new max to every day of the lift, nothing else', () async {
      final changes = TrainingMaxRaise.apply(
          routines: days, itemsFor: store.itemsFor, lifts: {'seed-back-squat': 125, 'seed-bench-press': 80});
      expect(changes.keys.map((r) => r.name).toSet(),
          {'5/3/1 W1 Squat', '5/3/1 W2 Squat', '5/3/1 W3 Squat', '5/3/1 Deload Squat'});
      for (final MapEntry(key: r, value: items) in changes.entries) {
        await store.save(r, items);
      }
      expect(store.itemsFor(day('5/3/1 W2 Squat').id).first.trainingMaxKg, 125);
      expect(store.itemsFor(day('5/3/1 W2 Squat').id)[1].trainingMaxKg, isNull, reason: 'an accessory has none');
      expect(store.itemsFor(day('5/3/1 W2 Bench').id).first.trainingMaxKg, 80);
    });

    test('Strength Wave installs with its training maxes, and its deload ends a cycle', () async {
      await store.endProgram(store.activeProgram!.id);
      final wave = await installWhole(
          ProgramInstaller(routines: store, findExercise: (id) => library[id], prefetch: (_) async {}), store,
          StarterPrograms.strengthWave, WeightUnit.kg, trainingMaxes: {'seed-bench-press': 100});
      final w3 = wave.days.singleWhere((r) => r.name == 'Wave W3 Bench');
      expect(store.itemsFor(w3.id).first.trainingMaxKg, 100);
      expect(TrainingMaxRaise.deloadDays(wave.days, store.itemsFor).map((r) => r.name),
          ['Wave Deload Squat', 'Wave Deload Bench', 'Wave Deload Deadlift', 'Wave Deload Press']);
    });

    test('Hypertrophy PPL installs whole, in its order, with six training maxes; its deload week ends a cycle',
        () async {
      await store.endProgram(store.activeProgram!.id);
      final ppl = StarterPrograms.pplHypertrophy;
      expect(ppl.exerciseIds.where((id) => !library.containsKey(id)), isEmpty);
      final installed = await installWhole(
          ProgramInstaller(routines: store, findExercise: (id) => library[id], prefetch: (_) async {}), store, ppl, WeightUnit.kg,
          trainingMaxes: {for (final id in ppl.trainingMaxLifts) id: 100});
      expect(installed.days, hasLength(24));
      for (final (k, d) in installed.days.indexed) {
        final items = store.itemsFor(d.id);
        expect(items.map((i) => i.exerciseId), [for (final i in ppl.days[k].items) i.exerciseId],
            reason: '${d.name}: nothing skipped, the main lift first');
        expect(items.first.trainingMaxKg, 100, reason: d.name);
      }
      final deload = TrainingMaxRaise.deloadDays(installed.days, store.itemsFor);
      expect(deload.map((r) => r.name), [for (final d in ppl.days.skip(18)) d.name]);
      final upper = TrainingMaxRaise.propose(
        routines: installed.days,
        itemsFor: store.itemsFor,
        sessions: const [],
        setsBySession: const {},
        findExercise: (id) => library[id],
        unit: WeightUnit.kg,
      );
      expect({for (final l in upper) l.exerciseId: l.nextKg}, {
        'seed-bench-press': 102.5,
        'fedb-Bent_Over_Barbell_Row': 102.5,
        'seed-back-squat': 105,
        'seed-overhead-press': 102.5,
        'seed-lat-pulldown': 102.5,
        'fedb-Romanian_Deadlift': 105,
      }, reason: "Wendler's raise: 2.5 kg upper, 5 kg lower");
    });
  });
}
