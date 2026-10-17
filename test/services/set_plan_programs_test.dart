// P8 (p8d): a set plan prefills each working set (5/3/1's percentages of
// the training max, snapped to the plates; GZCLP's reps at the weight the
// usual rules give), the installer writes the plans with the lifter's
// training maxes, and finished workouts go to Apple Health once, opt-in.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../support/harness.dart';

const _week1 = [
  PlannedSet(reps: 5, percent: 65),
  PlannedSet(reps: 5, percent: 75),
  PlannedSet(reps: 5, percent: 85, amrap: true),
];

RoutineExercise _item({List<PlannedSet>? plan, double? tm, double kg = 0, int reps = 5}) => RoutineExercise(
      id: 'i',
      routineId: 'r',
      exerciseId: 'squat',
      targetSets: plan?.length ?? 3,
      targetReps: reps,
      targetWeight: kg,
      orderInRoutine: 0,
      setPlan: plan == null ? null : SetPlan(plan),
      trainingMaxKg: tm,
    );

SetEntry _set(int n, double kg, int reps, {String session = 'last', SetType type = SetType.normal}) => SetEntry(
      id: '$session-$n',
      sessionId: session,
      exerciseId: 'squat',
      actualReps: reps,
      actualWeight: kg,
      setNumber: n,
      setType: type,
    );

DraftSeed _seed(RoutineExercise t, int setNumber,
        {int? ordinal,
        SetType type = SetType.normal,
        PreviousSession? previous,
        List<SetEntry> today = const [],
        WeightUnit unit = WeightUnit.kg,
        PrefillFrom from = PrefillFrom.lastTime}) =>
    PrefillPolicy.seedFor(
      slot: SetSlot(setNumber: setNumber, type: type, ordinal: ordinal ?? setNumber),
      today: today,
      previous: previous,
      target: t,
      unit: unit,
      prefillFrom: from,
    );

void main() {
  group('prefill from a set plan', () {
    test("5/3/1: each working set is its share of the training max, over last time's weights", () {
      final t = _item(plan: _week1, tm: 100);
      // Last time was another week of the plan: its weights don't carry.
      final last = PreviousSession(sessionId: 'last', sets: [_set(1, 70, 3), _set(2, 80, 3), _set(3, 90, 6)]);
      final seeds = [for (var k = 1; k <= 3; k++) _seed(t, k, previous: last)];
      expect([for (final s in seeds) s.weightKg], [65, 75, 85]);
      expect([for (final s in seeds) s.reps], [5, 5, 5], reason: "the AMRAP set's least reps");
      expect(seeds.every((s) => s.source == PrefillSource.target), isTrue);
    });

    test('in pounds the loads snap to the plates: 225 lb gives 145, 170 and 190', () {
      final t = _item(plan: _week1, tm: WeightUnit.lb.toKg(225));
      final pounds = [for (var k = 1; k <= 3; k++) WeightUnit.lb.fromKg(_seed(t, k, unit: WeightUnit.lb).weightKg)];
      expect(pounds[0], closeTo(145, 1e-6));
      expect(pounds[1], closeTo(170, 1e-6));
      expect(pounds[2], closeTo(190, 1e-6));
    });

    test('a warm-up is not a plan set: plan set 1 is the first working set', () {
      final t = _item(plan: _week1, tm: 100);
      final warmup = _seed(t, 1, ordinal: 1, type: SetType.warmup, from: PrefillFrom.routineTarget);
      expect(warmup.source, PrefillSource.warmupRamp);
      final first = _seed(t, 2, ordinal: 1);
      expect((first.reps, first.weightKg), (5, 65.0));
      final past = _seed(t, 5, ordinal: 4);
      expect((past.reps, past.weightKg), (5, 0.0), reason: "past the plan, the item's own target");
    });

    test('without a training max the plan still says the reps; the weight comes by the rules', () {
      final t = _item(plan: _week1, kg: 60);
      final last = PreviousSession(sessionId: 'last', sets: [_set(1, 70, 5), _set(2, 70, 5), _set(3, 70, 5)]);
      final s = _seed(t, 3, previous: last);
      expect((s.reps, s.weightKg, s.source), (5, 70.0, PrefillSource.previous));
    });

    test("GZCLP: the plan's reps at last time's weight, moved by today's change", () {
      const t1 = [
        PlannedSet(reps: 3),
        PlannedSet(reps: 3),
        PlannedSet(reps: 3),
        PlannedSet(reps: 3),
        PlannedSet(reps: 3, amrap: true),
      ];
      final t = _item(plan: t1, kg: 80, reps: 3);
      final last = PreviousSession(sessionId: 'last', sets: [for (var n = 1; n <= 5; n++) _set(n, 100, n == 5 ? 7 : 3)]);
      final fifth = _seed(t, 5, previous: last);
      expect((fifth.reps, fifth.weightKg), (3, 100.0), reason: 'not the 7 done last time on the "+" set');
      final second = _seed(t, 2, previous: last, today: [_set(1, 102.5, 3, session: 'today')]);
      expect((second.reps, second.weightKg), (3, 102.5));
      final first = _seed(t, 1);
      expect((first.reps, first.weightKg, first.source), (3, 80.0, PrefillSource.target),
          reason: "no history: the item's own weight");
    });

    // F256: a joker or back-off set after the "+" set.
    test("a set added after the + set: its weight, at no more than the plan's reps, under Routine targets too", () {
      final t = _item(plan: _week1, tm: 100);
      final today = [
        _set(1, 65, 5, session: 'today'),
        _set(2, 75, 5, session: 'today'),
        _set(3, 85, 12, session: 'today'),
      ];
      final joker = _seed(t, 4, today: today);
      expect((joker.reps, joker.weightKg, joker.source), (5, 85.0, PrefillSource.today), reason: 'not 85 × 12');
      final short = _seed(t, 4, today: [...today.take(2), _set(3, 85, 3, session: 'today')]);
      expect((short.reps, short.weightKg), (3, 85.0), reason: 'a 5+ done for 3: 3, not an optimistic 5');
      final sixth = _seed(t, 5, today: [...today, _set(4, 85, 8, session: 'today')]);
      expect((sixth.reps, sixth.weightKg), (8, 85.0), reason: 'after a set that is no plan set, its reps');

      // A warm-up at the top moves the set numbers, not the working sets.
      final warmedUp = [
        _set(1, 40, 5, session: 'today', type: SetType.warmup),
        for (final s in today) s.copyWith(setNumber: s.setNumber + 1),
      ];
      final afterWarmup = _seed(t, 5, ordinal: 4, today: warmedUp);
      expect((afterWarmup.reps, afterWarmup.weightKg), (5, 85.0));

      // Routine targets: past the plan an item with no weight of its own has
      // no target, so today's set before it, not 0 kg × 5, and not last time.
      final last = PreviousSession(sessionId: 'last', sets: [for (var n = 1; n <= 4; n++) _set(n, 90, 8)]);
      final targets = _seed(t, 4, today: today, previous: last, from: PrefillFrom.routineTarget);
      expect((targets.reps, targets.weightKg, targets.source), (5, 85.0, PrefillSource.today));
      final none = _seed(t, 4, previous: last, from: PrefillFrom.routineTarget);
      expect((none.reps, none.weightKg, none.source), (5, 0.0, PrefillSource.target), reason: 'nothing today yet');
      final own = _seed(_item(plan: _week1, tm: 100, kg: 60), 4, today: today, from: PrefillFrom.routineTarget);
      expect((own.reps, own.weightKg, own.source), (5, 60.0, PrefillSource.target), reason: 'its own target stands');
    });

    test('plannedFor names the AMRAP set and a load from the max', () {
      final t = _item(plan: _week1, tm: 100);
      final third = PrefillPolicy.plannedFor(t, 3, WeightUnit.kg)!;
      expect((third.reps, third.weightKg, third.amrap, third.fromMax), (5, 85.0, true, true));
      expect(PrefillPolicy.plannedFor(t, 4, WeightUnit.kg), isNull);
      expect(PrefillPolicy.plannedFor(_item(), 1, WeightUnit.kg), isNull);
    });
  });

  group('installing 5/3/1 and GZCLP', () {
    late Map<String, Exercise> library;
    late RoutineStore store;

    setUp(() async {
      final db = await openTestDatabase(library: bundledLibrary);
      library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
      store = RoutineStore(RoutineRepository(db.db), programs: ProgramRepository(db.db));
      await store.load();
    });

    ProgramInstaller installer() => ProgramInstaller(
          routines: store,
          findExercise: (id) => library[id],
          prefetch: (_) async {},
        );

    test("5/3/1 asks for its four lifts' maxes and writes each plan with its max", () async {
      final template = StarterPrograms.fiveThreeOne;
      expect(template.trainingMaxLifts,
          ['seed-back-squat', 'seed-bench-press', 'fedb-Barbell_Deadlift', 'seed-overhead-press']);
      final installed = await installer().install(template, WeightUnit.kg, trainingMaxes: {
        'seed-back-squat': 120,
        'seed-bench-press': 80,
        'fedb-Barbell_Deadlift': 150,
        'seed-overhead-press': 50,
      });
      expect(installed.days, hasLength(16));
      final squatW3 = store.routines.singleWhere((r) => r.name == '5/3/1 W3 Squat');
      final main = store.itemsFor(squatW3.id).first;
      expect(main.exerciseId, 'seed-back-squat', reason: 'the main lift first');
      expect(main.trainingMaxKg, 120);
      expect(main.targetSets, 3);
      expect(main.setPlan!.repsSummary, '5 · 3 · 1+');
      expect([for (var k = 1; k <= 3; k++) PrefillPolicy.plannedFor(main, k, WeightUnit.kg)!.weightKg],
          [90, 102.5, 115], reason: '75/85/95% of 120 kg, to 2.5 kg');
      final accessory = store.itemsFor(squatW3.id)[1];
      expect((accessory.setPlan, accessory.trainingMaxKg), (null, null));
    });

    test('a lift left without a max does its reps at its own weight; GZCLP needs none', () async {
      final planned = ProgramInstaller.plan(StarterPrograms.fiveThreeOne,
          unit: WeightUnit.kg, findExercise: (id) => library[id], trainingMaxes: {'seed-bench-press': 80});
      final squat = planned.first.items.first;
      expect((squat.exercise.id, squat.trainingMaxKg), ('seed-back-squat', null));
      expect(squat.targetLabel, '5 · 5 · 5+');
      expect(squat.weightLabel(WeightUnit.kg), 'Up to 85% of your training max');
      final bench = planned[1].items.first;
      expect(bench.weightLabel(WeightUnit.kg), 'Up to 67.5 kg', reason: '85% of 80');

      expect(StarterPrograms.gzclp.trainingMaxLifts, isEmpty);
      final gzclp = await installer().install(StarterPrograms.gzclp, WeightUnit.kg);
      final day = store.itemsFor(gzclp.days.first.id);
      expect(day.first.setPlan!.repsSummary, '3 · 3 · 3 · 3 · 3+');
      expect(day.first.targetSets, 5);
      expect(day.every((i) => i.trainingMaxKg == null), isTrue);
    });

    // F257: in Arabic each "+" set is isolated left to right, not drawn "+5";
    // the sets keep their order, and the plan's own summary stays plain.
    test('in Arabic a plan\'s "5+" is kept left to right, set by set; the training max is named', () {
      L10n.apply(AppLanguage.arabic);
      addTearDown(L10n.reset);
      final plan = SetPlan(_week1);
      expect(plan.shownRepsSummary, '5 · 5 · \u20665+\u2069');
      expect(plan.repsSummary, '5 · 5 · 5+');
      expect(withoutBidiMarks(plan.shownRepsSummary), plan.repsSummary);
      expect(targetLabelOf(sets: 3, reps: '5', setPlan: plan), plan.shownRepsSummary);
      expect(trainingMaxTopLabel(plan, null, WeightUnit.kg), 'حتى 85% من الحد التدريبي');
      expect(tr('TM {0}', ['100 kg']), 'الحد التدريبي 100 kg');
      L10n.reset();
      expect(plan.shownRepsSummary, '5 · 5 · 5+', reason: 'unchanged in English');
    });

    test("a suggested training max is 90% of the best estimated 1RM, floored to the plates", () {
      expect(TrainingMaxSheet.fromOneRepMax(120, WeightUnit.kg), 107.5);
      expect(WeightUnit.lb.fromKg(TrainingMaxSheet.fromOneRepMax(WeightUnit.lb.toKg(300), WeightUnit.lb)),
          closeTo(270, 1e-6));
    });
  });

  group('Apple Health', () {
    late SharedPreferences prefs;
    late FakeHealthExporter exporter;
    late HealthExport health;
    final workout = HealthWorkout(id: 'w1', title: 'Leg Day', start: DateTime(2026, 10, 12, 18), end: DateTime(2026, 10, 12, 19));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      exporter = FakeHealthExporter();
      health = HealthExport(prefs, exporter);
    });

    test('off until the lifter switches it on: nothing is sent, nothing asked', () async {
      expect(health.enabled, isFalse);
      expect(await health.send(workout), isFalse);
      expect(exporter.saved, isEmpty);
      expect(exporter.accessRequests, 0);
    });

    test('on asks for access; each workout is sent once', () async {
      expect(await health.setEnabled(true), isTrue);
      expect(exporter.accessRequests, 1);
      expect(await health.send(workout), isTrue);
      expect(await health.send(workout), isFalse, reason: 'finished again: not twice');
      expect(exporter.saved.map((w) => w.id), ['w1']);
      expect(await health.setEnabled(false), isFalse);
      expect(await health.send(HealthWorkout(id: 'w2', title: '', start: workout.start, end: workout.end)), isFalse);
    });

    test('a refusal leaves it off; a failed save is tried again next time', () async {
      exporter.grants = false;
      expect(await health.setEnabled(true), isFalse);
      expect(health.enabled, isFalse);
      exporter.grants = true;
      await health.setEnabled(true);
      exporter.available = false;
      expect(await health.send(workout), isFalse);
      exporter.available = true;
      expect(await health.send(workout), isTrue, reason: 'not marked sent when it failed');
    });

    test('a save that fails waits, and goes at the next retry as History has it then (F274)', () async {
      await health.setEnabled(true);
      exporter.grants = false; // access turned off in the Health app
      expect(await health.send(workout), isFalse);
      expect(health.unsent.value, {'w1': true}, reason: 'access is off: the summary says so');
      expect(prefs.getStringList(HealthExport.pendingKey), hasLength(1));
      await health.retry(const [], read: (_) async => null);
      expect(prefs.getStringList(HealthExport.pendingKey), isNull, reason: 'deleted for good');
      expect(await health.send(workout), isFalse);
      exporter.grants = true;
      // Moved to the day before in History meanwhile: it goes as moved.
      final moved = DateTime(2026, 10, 11, 18);
      await health.retry([WorkoutSession(id: 'w1', date: moved, durationSeconds: 3600, finishedAt: moved)]);
      final saved = exporter.saved.single;
      expect((saved.id, saved.title, saved.start, saved.end), ('w1', 'Leg Day', moved, moved.add(const Duration(hours: 1))));
      expect(prefs.getStringList(HealthExport.pendingKey), isNull);
      expect(health.unsent.value, isEmpty);
      expect(await health.send(workout), isFalse, reason: 'sent: not twice');
    });

    test('a workout History has yet to read back waits; turning it off forgets what waits', () async {
      await health.setEnabled(true);
      await health.later(workout);
      expect(exporter.saved, isEmpty, reason: 'not tried yet');
      expect(HealthWorkout.fromMap(jsonDecode(prefs.getStringList(HealthExport.pendingKey)!.single) as Map<String, Object?>).toMap(),
          workout.toMap());
      await health.setEnabled(false);
      expect(prefs.getStringList(HealthExport.pendingKey), isNull);
      await health.setEnabled(true);
      await health.retry([WorkoutSession(id: 'w1', date: workout.start, durationSeconds: 3600, finishedAt: workout.end)]);
      expect(exporter.saved, isEmpty);
    });

    test("a workout History hasn't read back yet waits for it, and goes once it is read by id (F274)", () async {
      await health.setEnabled(true);
      await health.later(workout);
      await health.retry(const []);
      expect(prefs.getStringList(HealthExport.pendingKey), hasLength(1), reason: 'not known to be deleted');
      expect(exporter.saved, isEmpty);
      await health.retry(const [], read: (_) async => throw StateError('locked'));
      expect(prefs.getStringList(HealthExport.pendingKey), hasLength(1), reason: "a read that fails isn't a delete");

      final stored = WorkoutSession(id: 'w1', date: workout.start, durationSeconds: 3600, finishedAt: workout.end);
      await health.retry(const [], read: (id) async => id == 'w1' ? stored : null);
      expect(exporter.saved.map((w) => (w.id, w.title)), [('w1', 'Leg Day')]);
      expect(prefs.getStringList(HealthExport.pendingKey), isNull);
    });

    test('the sent list keeps the newest ids only', () async {
      await health.setEnabled(true);
      for (var i = 0; i < HealthExport.keep + 5; i++) {
        await health.send(HealthWorkout(id: 'w$i', title: '', start: workout.start, end: workout.end));
      }
      final sent = prefs.getStringList(HealthExport.sentKey)!;
      expect(sent, hasLength(HealthExport.keep));
      expect(sent.first, 'w5');
    });

    test("a workout's time: its start for the length History shows, pauses and time away left out", () {
      final start = DateTime(2026, 10, 12, 18);
      final live = WorkoutSession(
          id: 'a', date: start, durationSeconds: 3000, pausedSeconds: 600, finishedAt: start.add(const Duration(minutes: 70)));
      expect(HealthWorkout.of(live, title: 'Legs').end, start.add(const Duration(minutes: 50)),
          reason: 'the 10 minutes paused are not workout time');
      final overnight = WorkoutSession(
          id: 'c', date: start, durationSeconds: 3600, pausedSeconds: 13 * 3600, finishedAt: DateTime(2026, 10, 13, 8));
      expect(HealthWorkout.of(overnight, title: 'Legs').end, start.add(const Duration(hours: 1)),
          reason: 'finished the next morning: an hour, not 14');
      final past = WorkoutSession(
          id: 'b', date: start, durationSeconds: 3600, pausedSeconds: 2400, finishedAt: DateTime(2026, 10, 14, 9));
      expect(HealthWorkout.of(past, title: 'Legs').end, start.add(const Duration(hours: 1)),
          reason: 'typed in two days later, away a while meanwhile: the length given');
      final instant = WorkoutSession(id: 'd', date: start, durationSeconds: 0, finishedAt: start);
      expect(HealthWorkout.of(instant, title: 'Legs').end, start.add(const Duration(seconds: HealthWorkout.minSeconds)),
          reason: 'Health refuses one that ends as it starts');
      expect(HealthWorkout.of(live, title: 'Legs', sets: 12, volumeKg: 4200).toMap(), {
        'id': 'a',
        'title': 'Legs',
        'start': start.millisecondsSinceEpoch,
        'end': start.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
        'sets': 12,
        'volumeKg': 4200.0,
      });
    });
  });
}
