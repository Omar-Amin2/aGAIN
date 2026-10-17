import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';

/// Personal records (roadmap P3 item 5): the kinds, the baseline, sides,
/// ε, set types, and the rep-max table the PREVIOUS cell's "Best" reads.
void main() {
  var ids = 0;
  SetEntry set(double kg, int reps, {SetType type = SetType.normal, Side? side, String exercise = 'squat'}) =>
      SetEntry(
        id: 'e${ids++}',
        sessionId: 's',
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: 1,
        setType: type,
        side: side,
      );
  final day = DateTime(2026, 3, 1);

  /// Records after [history], each done on [day].
  PrRecords after(List<SetEntry> history) {
    final r = PrRecords();
    for (final s in history) {
      r.add(s, day);
    }
    return r;
  }

  Set<PrKind> kinds(List<PrHit> hits) => {for (final h in hits) h.kind};

  group('kinds', () {
    test('a heavier set breaks weight, e1RM, set volume and its rep max', () {
      final r = after([set(100, 5)]);
      final hits = r.evaluate(set(105, 5));
      expect(kinds(hits), {PrKind.weight, PrKind.e1rm, PrKind.setVolume, PrKind.repMax});
      final weight = hits.firstWhere((h) => h.kind == PrKind.weight);
      expect((weight.previous, weight.value), (100.0, 105.0));
      final repMax = hits.firstWhere((h) => h.kind == PrKind.repMax);
      expect(repMax.reps, 5, reason: 'the most reps it beat a best at');
    });

    test('more reps at the same weight: e1RM, volume and a rep max, but not weight', () {
      final hits = after([set(100, 5)]).evaluate(set(100, 6));
      expect(kinds(hits), {PrKind.e1rm, PrKind.setVolume});
      expect(hits.where((h) => h.kind == PrKind.repMax), isEmpty,
          reason: 'there is no 6-rep best to beat yet: an empty row is not a record');
    });

    test('e1RM counts only sets of 1–12 reps', () {
      final r = after([set(60, 10)]); // e1RM 80
      expect(kinds(r.evaluate(set(60, 13))), isNot(contains(PrKind.e1rm)), reason: '13 reps: no e1RM');
      expect(kinds(r.evaluate(set(60, 12))), contains(PrKind.e1rm));
      expect(r.bestE1rm(), closeTo(80, 0.001));
      final hi = after([set(60, 15)]);
      expect(hi.bestE1rm(), 0, reason: 'a 15-rep set has no estimate');
      expect(kinds(hi.evaluate(set(50, 10))), isNot(contains(PrKind.e1rm)),
          reason: 'no e1RM to beat yet: the first is a baseline');
    });

    test('a lighter set breaking a rep max is a record, but a quiet one', () {
      final r = after([set(100, 5), set(60, 12)]);
      final hits = r.evaluate(set(65, 8));
      expect(kinds(hits), {PrKind.repMax});
      expect(hits.single.reps, 8);
      expect(hits.single.previous, 60, reason: 'the best for 8+ reps was 60 × 12');
      expect(PrService.headline(hits), isNull, reason: 'no medal or toast for a rep max alone');
    });

    test('rep maxes run to 20 reps; past that the 20-rep row is the one beaten', () {
      final r = after([set(40, 25)]);
      final hits = r.evaluate(set(45, 30));
      expect(hits.firstWhere((h) => h.kind == PrKind.repMax).reps, PrService.repMaxLimit);
    });

    test('bodyweight work: more reps with no added weight is a record', () {
      final r = after([set(0, 12, exercise: 'pullup'), set(10, 6, exercise: 'pullup')]);
      final hits = r.evaluate(set(0, 13, exercise: 'pullup'));
      expect(kinds(hits), {PrKind.reps});
      expect((hits.single.previous, hits.single.value), (12.0, 13.0));
      expect(r.evaluate(set(0, 12, exercise: 'pullup')), isEmpty, reason: 'a tie is not a record');
      expect(kinds(r.evaluate(set(12.5, 6, exercise: 'pullup'))), contains(PrKind.weight),
          reason: 'heavier added weight is a weight record');
    });

    test('the headline is named in kind order: e1RM, weight, set volume, reps', () {
      final hits = after([set(100, 5)]).evaluate(set(110, 5));
      expect(PrService.headline(hits)!.kind, PrKind.e1rm);
      expect(PrService.headline([
        const PrHit(PrKind.setVolume, value: 1, previous: 0),
        const PrHit(PrKind.weight, value: 1, previous: 0),
      ])!.kind, PrKind.weight);
    });
  });

  group('rules', () {
    test("an exercise's first-ever set is a baseline, not a record", () {
      final r = PrRecords();
      expect(r.record(set(100, 5), day), isEmpty);
      expect(kinds(r.record(set(105, 5), day)), contains(PrKind.weight), reason: 'the second can be');
    });

    test("an exercise's first workout is its baseline; its bests are the next one's to beat (F266)", () {
      final first = PrRecords.forWorkout(null);
      expect(first.record(set(100, 5), day), isEmpty);
      expect(first.record(set(105, 5), day), isEmpty, reason: 'beating set 1 of a first workout is no record');
      final next = PrRecords.forWorkout(first);
      expect(next.record(set(105, 5), day), isEmpty, reason: "the first workout's best");
      expect(kinds(next.record(set(107.5, 5), day)), contains(PrKind.weight));
      expect(first.heaviest(), 105, reason: 'a workout is replayed on a copy');
    });

    test('warm-ups and drop sets never break a record, nor count as the baseline', () {
      final r = after([set(140, 1, type: SetType.warmup), set(60, 20, type: SetType.drop)]);
      expect(r.isEmpty, isTrue);
      expect(r.record(set(100, 5), day), isEmpty, reason: 'still the first set that counts');
      expect(r.evaluate(set(150, 5, type: SetType.warmup)), isEmpty);
      expect(r.evaluate(set(150, 5, type: SetType.drop)), isEmpty);
      expect(kinds(r.evaluate(set(102.5, 5, type: SetType.failure))), contains(PrKind.weight),
          reason: 'a failure set is a working set');
    });

    test('weights compare within 0.01 kg, so the same lb load is never a record', () {
      final lb225 = WeightUnit.lb.toKg(225);
      final r = after([set(lb225, 5)]);
      expect(r.evaluate(set(WeightUnit.lb.toKg(225), 5)), isEmpty);
      expect(r.evaluate(set(lb225 + 0.009, 5)), isEmpty, reason: 'within ε');
      expect(kinds(r.evaluate(set(WeightUnit.lb.toKg(230), 5))), contains(PrKind.weight));
    });

    test('single-side sets are measured per side; two-sided sets count for both', () {
      final r = after([set(40, 10, side: Side.right), set(45, 10, side: Side.right)]);
      expect(r.evaluate(set(30, 10, side: Side.left)), isEmpty,
          reason: "the left side's first set is its baseline, whatever the right did");
      r.add(set(30, 10, side: Side.left), day);
      expect(kinds(r.evaluate(set(32.5, 10, side: Side.left))), contains(PrKind.weight),
          reason: 'the weaker side sets its own record');
      expect(r.evaluate(set(42.5, 10, side: Side.right)), isEmpty, reason: 'the right is at 45');

      final both = after([set(40, 10)]);
      expect(kinds(both.evaluate(set(42.5, 10, side: Side.left))), contains(PrKind.weight),
          reason: 'measured against the two-sided set');
      both.add(set(50, 10, side: Side.right), day);
      expect(both.evaluate(set(45, 10)), isEmpty, reason: 'a two-sided set is measured against every set');
    });
  });

  group('rep max (the PREVIOUS cell\'s "Best")', () {
    final march = PrBaseline.fromHistory(
      sessions: [
        WorkoutSession(id: 'a', date: DateTime(2026, 3, 1), durationSeconds: 3600, finishedAt: DateTime(2026, 3, 1, 1)),
        WorkoutSession(id: 'b', date: DateTime(2026, 3, 12), durationSeconds: 3600, finishedAt: DateTime(2026, 3, 12, 1)),
        WorkoutSession(id: 'open', date: DateTime(2026, 3, 20), durationSeconds: 0),
      ],
      setsBySession: {
        'a': [set(70, 8), set(80, 5), set(100, 8, type: SetType.warmup)],
        'b': [
          set(70, 10),
          set(90, 3, type: SetType.drop),
          set(40, 12, side: Side.left),
          set(45, 12, side: Side.right),
        ],
        'open': [set(200, 10)],
      },
    ).forExercise('squat')!;

    test('the heaviest for at least those reps; more reps, then the earlier day, break ties', () {
      final eight = march.repMax(8)!;
      expect((eight.weightKg, eight.reps, eight.date.day), (70.0, 10, 12), reason: '70 × 10 beats 70 × 8');
      expect(march.repMax(5)!.weightKg, 80);
      expect(march.repMax(20), isNull);
    });

    test('warm-ups, drops and workouts in progress never count', () {
      expect(march.repMax(1)!.weightKg, 80, reason: 'not the 100 kg warm-up, the 90 kg drop or the open 200');
    });

    test('a side counts only its own sets and two-sided ones', () {
      expect(march.repMax(12, side: Side.left)!.weightKg, 40);
      expect(march.repMax(12, side: Side.right)!.weightKg, 45);
    });

    test('a tie keeps the day it was first done', () {
      final r = PrRecords()
        ..add(set(100, 5), DateTime(2026, 5, 2))
        ..add(set(100, 5), DateTime(2026, 5, 1))
        ..add(set(100.004, 5), DateTime(2026, 5, 3));
      expect(r.repMax(5)!.date, DateTime(2026, 5, 1));
    });
  });

  group('the database', () {
    late DatabaseHelper helper;
    late SessionRepository repo;

    setUp(() async {
      sqfliteFfiInit();
      helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      repo = SessionRepository(helper.db);
    });
    tearDown(() => helper.close());

    Future<void> workout(String id, DateTime date, List<SetEntry> sets,
        {bool finished = true, bool deleted = false}) async {
      await repo.insertSession(WorkoutSession(
        id: id,
        date: date,
        durationSeconds: 3600,
        finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
        deletedAt: deleted ? date : null,
      ));
      var n = 1;
      for (final s in sets) {
        await repo.insertSet(SetEntry(
          id: '$id-$n',
          sessionId: id,
          exerciseId: s.exerciseId,
          actualReps: s.actualReps,
          actualWeight: s.actualWeight,
          setNumber: n++,
          side: s.side,
          setType: s.setType,
          loggedAt: date,
        ));
      }
    }

    test('records read from the database match records built from history', () async {
      const bench = 'seed-bench-press';
      await workout('a', DateTime(2026, 3, 1), [
        set(60, 10, type: SetType.warmup, exercise: bench),
        set(80, 5, exercise: bench),
        set(80, 5, exercise: bench),
        set(70, 8, exercise: bench),
      ]);
      await workout('b', DateTime(2026, 3, 8), [
        set(82.5, 5, exercise: bench),
        set(60, 15, type: SetType.drop, exercise: bench),
        set(40, 12, side: Side.left, exercise: bench),
      ]);
      await workout('open', DateTime(2026, 3, 10), [set(200, 1, exercise: bench)], finished: false);
      await workout('gone', DateTime(2026, 3, 11), [set(150, 1, exercise: bench)], deleted: true);

      final loaded = (await PrBaseline.load(repo, exerciseIds: {bench, 'seed-back-squat'}));
      expect(loaded.exerciseIds, {bench}, reason: 'no history, no records');
      final r = loaded.forExercise(bench)!;
      expect(r.length, 5, reason: 'the two 80 × 5 sets counted twice; no warm-up, drop, open or deleted set');
      expect(r.heaviest(), 82.5);
      expect(r.repMax(5)!.date, DateTime(2026, 3, 8));
      expect(r.repMax(8)!.weightKg, 70);
      expect(r.repMax(12, side: Side.left)!.weightKg, 40);
      expect(r.repMax(12, side: Side.right), isNull, reason: 'the right side has no 12s');
      expect(r.evaluate(set(85, 5, exercise: bench)).map((h) => h.kind), contains(PrKind.weight));
    });

    test('the records query reads through an exercise index, never every set', () async {
      final plan = [
        for (final row in await helper.db.rawQuery(
          'EXPLAIN QUERY PLAN ${SessionRepository.setBestsSql(2)}',
          ['seed-bench-press', 'normal', 'failure'],
        ))
          row['detail'],
      ].join('; ');
      expect(plan, contains('USING INDEX idx_set_entries_exercise'), reason: plan);
      expect(plan, isNot(contains('SCAN s')), reason: plan);
    });
  });

  group('Trends uses the same rules', () {
    WorkoutSession session(String id, int d) =>
        WorkoutSession(id: id, date: DateTime(2026, 4, d), durationSeconds: 1800, finishedAt: DateTime(2026, 4, d, 1));

    test('one event per exercise per session, for headline records only', () {
      final prs = StatsService.personalRecords(
        sessions: [session('a', 1), session('b', 8), session('c', 15)],
        setsBySession: {
          'a': [set(100, 5), set(60, 8)],
          // Every set beats the one before: one event.
          'b': [set(102.5, 5), set(105, 5), set(107.5, 5)],
          // Only a rep max (65 × 8 over 60 × 8): no event.
          'c': [set(65, 8)],
        },
      );
      expect(prs.prEvents, 1);
    });

    test('a weaker side and a bodyweight rep count, as in the workout', () {
      final prs = StatsService.personalRecords(
        sessions: [session('a', 1), session('b', 8)],
        setsBySession: {
          'a': [set(40, 10, side: Side.right), set(30, 10, side: Side.left), set(0, 10, exercise: 'pullup')],
          'b': [set(32.5, 10, side: Side.left), set(0, 11, exercise: 'pullup')],
        },
      );
      expect(prs.prEvents, 2, reason: 'the left side beat its own best; 11 pull-ups beat 10');
    });

    test("an exercise's first workout sets no record, though its bests count (F266)", () {
      final prs = StatsService.personalRecords(
        sessions: [session('a', 1), session('b', 8)],
        setsBySession: {
          'a': [set(100, 5), set(110, 5)],
          'b': [set(105, 5), set(112.5, 5)],
        },
      );
      expect(prs.prEvents, 1, reason: "only b's 112.5: a's 110 beat a's own 100");
      expect(prs.records.single.heaviestWeight, 112.5);
      final first = StatsService.personalRecords(sessions: [session('a', 1)], setsBySession: {
        'a': [set(100, 5), set(110, 5)],
      });
      expect((first.prEvents, first.records.single.heaviestWeight), (0, 110.0));
    });
  });

  // F252: what a 5/3/1 "+" set did, against the routine's last workout.
  group('the "+" set', () {
    final item = RoutineExercise(
      id: 'i',
      routineId: 'r',
      exerciseId: 'squat',
      targetSets: 3,
      targetReps: 5,
      targetWeight: 0,
      orderInRoutine: 0,
      setPlan: SetPlan(const [
        PlannedSet(reps: 5, percent: 65),
        PlannedSet(reps: 5, percent: 75),
        PlannedSet(reps: 5, percent: 85, amrap: true),
      ]),
      trainingMaxKg: 100,
    );
    SetEntry set(int n, double kg, int reps, {String session = 'today', SetType type = SetType.normal}) => SetEntry(
        id: '$session-$n', sessionId: session, exerciseId: 'squat', actualReps: reps, actualWeight: kg,
        setNumber: n, setType: type);
    SetSlot slot(int n, int ordinal) => SetSlot(setNumber: n, type: SetType.normal, ordinal: ordinal);
    PreviousSession last(int reps, {double kg = 85, bool fromRoutine = true}) => PreviousSession(
        sessionId: 'last',
        sets: [set(1, 65, 5, session: 'last'), set(2, 75, 5, session: 'last'), set(3, kg, reps, session: 'last')],
        fromRoutine: fromRoutine);
    String text(PlusSetResult? r) => plusSetText(r!, WeightUnit.kg);

    test('only a plan\'s "+" set, found by working set; last time only from the routine', () {
      expect(PlusSetResult.of(item, slot(2, 2), set(2, 75, 8), last(9)), isNull, reason: 'not the "+" set');
      expect(PlusSetResult.of(item.copyWith(setPlan: () => null), slot(3, 3), set(3, 85, 8), last(9)), isNull);
      final afterWarmup = PlusSetResult.of(item, slot(4, 3), set(4, 85, 10), last(9))!;
      expect((afterWarmup.planned, afterWarmup.last?.actualReps, afterWarmup.trainingMax), (5, 9, true));
      expect(PlusSetResult.of(item, slot(3, 3), set(3, 85, 10), last(9, fromRoutine: false))!.last, isNull,
          reason: "another routine's set is another plan's");
    });

    test('a miss says to keep the training max; a beaten set compares like with like', () {
      expect(text(PlusSetResult.of(item, slot(3, 3), set(3, 85, 3), last(9))),
          'Short of 5+: keep this training max next cycle');
      expect(text(PlusSetResult.of(item, slot(3, 3), set(3, 85, 10), null)), '10 reps on the 5+ set');
      expect(text(PlusSetResult.of(item, slot(3, 3), set(3, 85, 10), last(9))),
          '10 reps on the 5+ set, 1 rep more than last time');
      expect(text(PlusSetResult.of(item, slot(3, 3), set(3, 85, 7), last(9))),
          '7 reps on the 5+ set, 2 reps fewer than last time');
      expect(text(PlusSetResult.of(item, slot(3, 3), set(3, 85, 9), last(9))), '9 reps on the 5+ set, as last time');
      final heavier = PlusSetResult.of(item, slot(3, 3), set(3, 87.5, 10), last(9))!;
      expect(text(heavier), '10 × 87.5 kg · last time 9 × 85 kg', reason: 'not "1 more" at another weight');
      expect(spokenPlusSet(heavier, WeightUnit.kg), '87.5 kilograms for 10 reps, last time 85 kilograms for 9 reps');
      final gzclp = PlusSetResult(exerciseId: 'squat', planned: 3, done: set(5, 100, 2));
      expect(plusSetText(gzclp, WeightUnit.kg), '2 reps, short of 3+', reason: 'no training max to keep');
    });

    test('in Arabic "5+" is kept left to right, and a screen reader gets no marks', () {
      L10n.apply(AppLanguage.arabic);
      addTearDown(L10n.reset);
      final r = PlusSetResult.of(item, slot(3, 3), set(3, 85, 3), last(9))!;
      expect(plusSetText(r, WeightUnit.kg), contains('\u20665+\u2069'));
      expect(spokenPlusSet(r, WeightUnit.kg), isNot(contains('\u2066')));
    });

    test("a workout's \"+\" sets, each against the routine's last workout", () {
      final today = [set(1, 40, 5, type: SetType.warmup), set(2, 65, 5), set(3, 75, 5), set(4, 85, 3)];
      final plus = PlusSetResult.ofWorkout([item], today, last(9).sets);
      expect([for (final r in plus) (r.done.actualReps, r.last?.actualReps, r.short)], [(3, 9, true)]);
      expect(PlusSetResult.ofWorkout([item], today.take(3).toList(), const []), isEmpty, reason: 'not logged');
    });
  });
}
