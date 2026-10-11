// p8b (roadmap P8, logging.md §14): the workout logs holds and runs by their
// time and distance, checks them as their tracking logs them (§14.4), times
// a hold (§14.2) and keeps their records (hevy-reference §2.14).
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  late DatabaseHelper helper;
  late SessionRepository repo;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Core and cardio', createdAt: DateTime(2026));

  const plankItem = RoutineExercise(
    id: 'i-plank', routineId: 'r1', exerciseId: 'fedb-Plank', targetSets: 2, targetReps: 0,
    targetWeight: 0, orderInRoutine: 0, restSeconds: 60, targetDurationSeconds: 45);
  const runItem = RoutineExercise(
    id: 'i-run', routineId: 'r1', exerciseId: 'fedb-Jogging_Treadmill', targetSets: 1, targetReps: 0,
    targetWeight: 0, orderInRoutine: 1, restSeconds: 60, targetDurationSeconds: 1500, targetDistanceM: 5000);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    helper = await openTestDatabase(library: bundledLibrary);
    repo = SessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  Future<ActiveSessionController> start([List<RoutineExercise> items = const [plankItem, runItem]]) =>
      ActiveSessionController.start(repo: repo, routine: routine, items: items, library: library);

  SetRowKey row(int n) => (setNumber: n, side: null);

  test('the bundled tracking is what this test needs', () {
    expect(library['fedb-Plank']!.tracking, ExerciseTracking.duration);
    expect(library['fedb-Jogging_Treadmill']!.tracking, ExerciseTracking.cardio);
    expect(library['fedb-Band_Assisted_Pull-Up']!.tracking, ExerciseTracking.assisted);
  });

  test('a hold and a run show and log their time and distance, with no reps', () async {
    final c = await start();
    final plank = c.exercises[0];
    final run = c.exercises[1];
    final seed = c.rowValues(plank, row(1));
    expect((seed.reps, seed.seconds, seed.metres), (0, 45, 0.0));
    expect(c.nextUpLabel(WeightUnit.kg), 'Plank · Set 1 · 0:45');
    expect(c.nextUpLoggable, isTrue);

    expect(await c.logRow(plank, row(1))!.saved, isNull);
    final runSeed = c.rowValues(run, row(1));
    expect((runSeed.reps, runSeed.weightKg, runSeed.seconds, runSeed.metres), (0, 0.0, 1500, 5000.0));
    expect(ActiveSessionController.draftLabel(runSeed, ExerciseTracking.cardio, WeightUnit.kg), '5 km · 25:00');
    expect(await c.logRow(run, row(1))!.saved, isNull);

    final stored = await repo.getSetsForSession(c.session.id);
    expect([for (final s in stored) (s.exerciseId, s.actualReps, s.durationSeconds, s.distanceM)], [
      ('fedb-Plank', 0, 45, null),
      ('fedb-Jogging_Treadmill', 0, 1500, 5000.0),
    ]);
    c.dispose();
  });

  test("the row's values follow what was typed, and set 2 starts from set 1", () async {
    final c = await start([plankItem]);
    final plank = c.exercises.single;
    c.updateDraft(plank, seconds: 60);
    expect(c.draftOf(plank).seconds, 60);
    expect(await c.logNext(plank)!.saved, isNull);
    expect(c.rowValues(plank, row(2)).seconds, 60, reason: "today's set before it, as for a lift (prefill rule 4)");
    c.dispose();
  });

  group('checks a set as its tracking logs it (logging.md §14.4)', () {
    DraftSeed v({int reps = 0, double kg = 0, int seconds = 0, double metres = 0}) =>
        DraftSeed(reps: reps, weightKg: kg, seconds: seconds, metres: metres, source: PrefillSource.userEdit);
    String? refusal(DraftSeed d, ExerciseTracking t) => ActiveSessionController.logRefusal(d, tracking: t);

    test('reps: 1–999 at 0–2000 kg', () {
      expect(refusal(v(reps: 0), ExerciseTracking.weightReps), 'Reps must be at least 1.');
      expect(refusal(v(reps: 1000), ExerciseTracking.bodyweight), 'At most 999 reps.');
      expect(refusal(v(reps: 5, kg: 2000.5), ExerciseTracking.weightReps), contains('2,000 kg'));
      expect(refusal(v(reps: 5, kg: -1), ExerciseTracking.assisted), "Weight can't be negative.");
      expect(refusal(v(reps: 8), ExerciseTracking.assisted), isNull);
    });

    test('a hold: 1 s to 3 hours', () {
      expect(refusal(v(), ExerciseTracking.duration), 'Time must be at least 1 second.');
      expect(refusal(v(seconds: 10801), ExerciseTracking.duration), contains('3 hours'));
      expect(refusal(v(seconds: 45, kg: 10), ExerciseTracking.duration), isNull);
    });

    test('a run: a distance or a time, at most 1,000 km and a day', () {
      expect(refusal(v(), ExerciseTracking.cardio), 'Enter a distance or a time.');
      expect(refusal(v(metres: 5000), ExerciseTracking.cardio), isNull);
      expect(refusal(v(seconds: 600), ExerciseTracking.cardio), isNull);
      expect(refusal(v(metres: 1000001), ExerciseTracking.cardio), contains('1,000 km'));
      expect(refusal(v(seconds: 86401), ExerciseTracking.cardio), contains('24 hours'));
    });

    test('a correction is checked the same way, and put back', () async {
      final c = await start([plankItem]);
      final plank = c.exercises.single;
      final entry = c.logNext(plank)!.entry!;
      expect(await c.correctSet(plank, entry.id, seconds: 0), 'Time must be at least 1 second.');
      expect(await c.correctSet(plank, entry.id, seconds: 75), isNull);
      expect((await repo.getSetsForSession(c.session.id)).single.durationSeconds, 75);
      c.dispose();
    });
  });

  test('fitTracking keeps only what a tracking logs, and gives a hold or a run a time to log', () {
    const reps = DraftSeed(reps: 8, weightKg: 60, seconds: 30, metres: 100, source: PrefillSource.previous);
    final hold = ActiveSessionController.fitTracking(reps, ExerciseTracking.duration);
    expect((hold.reps, hold.weightKg, hold.seconds, hold.metres), (0, 60.0, 30, 0.0));
    final run = ActiveSessionController.fitTracking(reps, ExerciseTracking.cardio);
    expect((run.reps, run.weightKg, run.seconds, run.metres), (0, 0.0, 30, 100.0));
    final lift = ActiveSessionController.fitTracking(reps, ExerciseTracking.weightReps);
    expect((lift.reps, lift.seconds, lift.metres), (8, 0, 0.0));
    const nothing = DraftSeed(reps: 10, weightKg: 0, source: PrefillSource.defaults);
    expect(ActiveSessionController.fitTracking(nothing, ExerciseTracking.duration).seconds, 30);
    expect(ActiveSessionController.fitTracking(nothing, ExerciseTracking.cardio).seconds, 600);
  });

  group('the hold timer in the workout (logging.md §14.2)', () {
    test('Start, then Done logs the time held on its row', () async {
      var now = DateTime(2026, 10, 12, 9);
      await withClock(Clock(() => now), () async {
        final c = await start([plankItem]);
        final plank = c.exercises.single;
        expect(c.startHold(plank), row(1));
        expect(c.holds.runOf(plank)!.targetSeconds, 45);
        now = now.add(const Duration(seconds: 52));
        final held = c.stopHold(plank);
        expect(held, row(1));
        expect(c.rowValues(plank, row(1)).seconds, 52, reason: 'the time held, past the 0:45');
        expect(await c.logRow(plank, held!)!.saved, isNull);
        expect((await repo.getSetsForSession(c.session.id)).single.durationSeconds, 52);
        c.dispose();
      });
    });

    test("pauses with the workout, and logging the row another way ends it", () async {
      var now = DateTime(2026, 10, 12, 9);
      await withClock(Clock(() => now), () async {
        final c = await start([plankItem]);
        final plank = c.exercises.single;
        c.startHold(plank);
        now = now.add(const Duration(seconds: 10));
        c.pause();
        now = now.add(const Duration(minutes: 2));
        c.resumeFromPause();
        now = now.add(const Duration(seconds: 5));
        expect(c.holds.runOf(plank)!.elapsedSeconds(clock.now()), 15);
        // "Log without timer": the row's own time, and the hold is over.
        expect(await c.logNext(plank)!.saved, isNull);
        expect(c.holds.isRunning(plank), isFalse);
        expect((await repo.getSetsForSession(c.session.id)).single.durationSeconds, 45);
        c.dispose();
      });
    });

    test('removing a set or the exercise drops its hold', () async {
      final c = await start([plankItem]);
      final plank = c.exercises.single;
      c.startHold(plank);
      c.removeSet(plank, 2);
      expect(c.holds.isRunning(plank), isFalse);
      c.startHold(plank);
      c.takeOutExercise(plank);
      expect(c.holds.isEmpty, isTrue);
      c.dispose();
    });
  });

  group('records by tracking (hevy-reference §2.14)', () {
    SetEntry timed(String id, {int? seconds, double? metres, int reps = 0, double kg = 0}) => SetEntry(
        id: id, sessionId: 'w', exerciseId: 'x', actualReps: reps, actualWeight: kg, setNumber: 1,
        durationSeconds: seconds, distanceM: metres);

    test('a hold: the longest time; a run: the longest distance, then the longest time', () {
      final book = PrRecords()..add(timed('a', seconds: 45), DateTime(2026));
      expect(book.evaluate(timed('b', seconds: 40)), isEmpty);
      expect(book.evaluate(timed('c', seconds: 60)).map((h) => (h.kind, h.value, h.previous)),
          [(PrKind.duration, 60.0, 45.0)]);
      final runs = PrRecords()..add(timed('r', seconds: 1500, metres: 5000), DateTime(2026));
      expect(runs.evaluate(timed('s', seconds: 1800, metres: 6000)).map((h) => h.kind),
          [PrKind.distance, PrKind.duration]);
      expect(PrService.headline(runs.evaluate(timed('t', seconds: 1800, metres: 6000)))!.kind, PrKind.distance);
    });

    test('the first timed set is a baseline; timed and counted sets are apart', () {
      final book = PrRecords()..add(timed('a', reps: 10, kg: 0), DateTime(2026));
      expect(book.evaluate(timed('b', seconds: 60)), isEmpty, reason: 'no hold to beat yet');
      book.add(timed('b', seconds: 60), DateTime(2026));
      expect(book.evaluate(timed('c', reps: 11)).single.kind, PrKind.reps, reason: 'reps are measured by reps');
    });

    test('assisted reps are measured by reps alone: less help is no record', () {
      final book = PrRecords()..add(timed('a', reps: 8, kg: 20), DateTime(2026));
      expect(book.evaluate(timed('b', reps: 8, kg: 30), assisted: true), isEmpty,
          reason: 'more help is not heavier');
      expect(book.evaluate(timed('c', reps: 9, kg: 30), assisted: true).single.kind, PrKind.reps);
    });

    test('records read from history keep a hold\'s longest time', () async {
      final c = await start([plankItem]);
      final plank = c.exercises.single;
      c.updateDraft(plank, seconds: 70);
      await c.logNext(plank)!.saved;
      await c.finish();
      final baseline = await PrBaseline.load(repo, exerciseIds: {'fedb-Plank'});
      expect(baseline.forExercise('fedb-Plank')!.longestSeconds(), 70);
      c.dispose();

      final next = await ActiveSessionController.start(
          repo: repo, routine: routine, items: const [plankItem], library: library, records: baseline);
      final again = next.exercises.single;
      next.updateDraft(again, seconds: 80);
      final outcome = next.logNext(again)!;
      expect(outcome.records.map((h) => h.kind), [PrKind.duration], reason: "beat last week's 1:10");
      await outcome.saved;
      next.dispose();
    });
  });

  test('a finished workout keeps its hold rows as v6 rows', () async {
    final c = await start([plankItem]);
    await c.logNext(c.exercises.single)!.saved;
    expect(await c.finish(), isTrue);
    final rows = await helper.db.query('set_entries');
    expect((rows.single['actual_reps'], rows.single['duration_seconds'], rows.single['distance_m']), (0, 45, null));
    final session = (await repo.getSessions()).single;
    expect(session, isA<WorkoutSession>());
  });
}
