import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/summary_bands.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/bodyweight_timeline.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/services/stats/volume_rules.dart';
import 'package:workout_tracker/services/workout_summary.dart';

/// The workout summary's numbers (roadmap P3 item 7): Lab 2's weighted
/// score and its bands, the totals against last time, one record per
/// exercise.
void main() {
  final today = DateTime(2026, 10, 6, 18);

  var n = 0;
  SetEntry set(
    String exerciseId,
    int setNumber, {
    double kg = 100,
    int reps = 5,
    SetType type = SetType.normal,
    Side? side,
    String session = 'today',
    DateTime? at,
  }) =>
      SetEntry(
        id: 'set-${n++}',
        sessionId: session,
        exerciseId: exerciseId,
        actualReps: reps,
        actualWeight: kg,
        setNumber: setNumber,
        setType: type,
        side: side,
        loggedAt: at ?? today.add(Duration(minutes: n)),
      );

  RoutineExercise item(String exerciseId, int sets, {int order = 0}) => RoutineExercise(
        id: 'item-$exerciseId-$order',
        routineId: 'legs',
        exerciseId: exerciseId,
        targetSets: sets,
        targetReps: 5,
        targetWeight: 100,
        orderInRoutine: order,
      );

  WorkoutSession session(String id, DateTime date, {String? routineId = 'legs', bool deleted = false}) =>
      WorkoutSession(
        id: id,
        date: date,
        durationSeconds: 3600,
        routineId: routineId,
        finishedAt: date.add(const Duration(hours: 1)),
        deletedAt: deleted ? date : null,
      );

  /// [done] working sets of exercise `x` against a target of [target].
  int scoreFor(int done, int target) => WorkoutScore.of(
        [item('x', target)],
        [for (var i = 1; i <= done; i++) set('x', i)],
      )!.score;

  test('an exercise switched in for an item counts for it, up to its target (roadmap §4.9)', () {
    final items = [item('press', 3), item('curl', 2, order: 1)];
    final sets = [
      set('press', 1),
      set('hack', 1),
      set('hack', 2),
      set('hack', 3), // one more than the item planned
      set('curl', 1),
    ];
    const plan = SessionPlan([
      PlannedExercise(exerciseId: 'press', itemId: 'item-press-0', rows: [SetType.normal], restSeconds: 90),
      PlannedExercise(exerciseId: 'hack', replaces: 'item-press-0', rows: [SetType.normal, SetType.normal], restSeconds: 90),
      PlannedExercise(exerciseId: 'curl', itemId: 'item-curl-1', rows: [SetType.normal, SetType.normal], restSeconds: 90),
    ]);
    final score = WorkoutScore.of(items, sets, plan: plan)!;
    expect((score.done, score.planned, score.score), (4, 5, 80));
    expect(WorkoutScore.of(items, sets)!.done, 2, reason: 'without the tables, only the items\' own');

    // Switched before the first set: the item's card shows the other one.
    final inPlace = WorkoutScore.of([item('press', 3)], [for (var i = 1; i <= 3; i++) set('hack', i)],
        plan: const SessionPlan([
      PlannedExercise(exerciseId: 'hack', itemId: 'item-press-0', rows: [SetType.normal], restSeconds: 90),
    ]))!;
    expect(inPlace.score, 100);
  });

  group('bands', () {
    test('the edges: 49 / 50, 74 / 75, 99 / 100', () {
      const expected = {
        0: 'Good start: every session counts',
        49: 'Good start: every session counts',
        50: 'Solid session',
        74: 'Solid session',
        75: 'On target',
        99: 'On target',
        100: 'Full session',
      };
      expected.forEach((score, label) {
        expect(bandLabel(summaryBandFor(score)), label, reason: '$score');
      });
    });

    test('each score from 0 to 100 is in exactly one band, and the bands are data', () {
      for (var s = 0; s <= 100; s++) {
        final holding = summaryBands.where((b) => s >= (b['min'] as int) && s <= (b['max'] as int));
        expect(holding, hasLength(1), reason: '$s');
      }
      expect(summaryBands, isA<List<Map<String, Object>>>());
    });

    test('scores land on the band edges as the Lab 2 formula rounds them', () {
      expect(bandLabel(summaryBandFor(scoreFor(49, 100))), 'Good start: every session counts');
      expect(bandLabel(summaryBandFor(scoreFor(50, 100))), 'Solid session');
      expect(bandLabel(summaryBandFor(scoreFor(74, 100))), 'Solid session');
      expect(bandLabel(summaryBandFor(scoreFor(75, 100))), 'On target');
      expect(bandLabel(summaryBandFor(scoreFor(99, 100))), 'On target');
      expect(bandLabel(summaryBandFor(scoreFor(100, 100))), 'Full session');
    });
  });

  group('score', () {
    test("weighted by each exercise's target sets, each capped at its own plan", () {
      // Squat 2 of 4, bench 2 of 2: (4 × 0.5 + 2 × 1) / 6 = 67%.
      final s = WorkoutScore.of(
        [item('squat', 4), item('bench', 2, order: 1)],
        [set('squat', 1), set('squat', 2), set('bench', 1), set('bench', 2)],
      )!;
      expect((s.score, s.done, s.planned), (67, 4, 6));

      // Extra sets on one exercise never make up for another.
      final extra = WorkoutScore.of(
        [item('squat', 3), item('bench', 3, order: 1)],
        [for (var i = 1; i <= 6; i++) set('squat', i)],
      )!;
      expect(extra.score, 50);
    });

    test("warm-ups and drops don't count; a single-side set counts once both sides are done", () {
      final s = WorkoutScore.of([item('lunge', 3)], [
        set('lunge', 1, type: SetType.warmup),
        set('lunge', 2, side: Side.left),
        set('lunge', 2, side: Side.right),
        set('lunge', 3, side: Side.left), // the right side is still to do
        set('lunge', 4, type: SetType.drop),
        set('lunge', 5, type: SetType.failure),
      ])!;
      expect((s.done, s.score), (2, 67));
    });

    test('a skipped exercise counts as 0 done; added exercises count toward nothing', () {
      final s = WorkoutScore.of(
        [item('squat', 3), item('curl', 3, order: 1)],
        [for (var i = 1; i <= 3; i++) set('squat', i), set('calf', 1)],
      )!;
      expect(s.score, 50);
    });

    test('nothing planned: no score', () {
      expect(WorkoutScore.of(const [], [set('squat', 1)]), isNull);
    });
  });

  group('summary', () {
    test('a freeform workout has no score', () {
      final s = WorkoutSummary.build(
        session: session('today', today, routineId: null),
        sets: [set('squat', 1)],
        items: [item('squat', 3)],
        history: const [],
        setsBySession: const {},
      );
      expect(s.isFreeform, isTrue);
      expect(s.score, isNull);
      expect(s.previousVolume, isNull);
    });

    test('totals leave warm-ups out; volume is against the last workout of the same routine', () {
      final week = today.subtract(const Duration(days: 7));
      final older = today.subtract(const Duration(days: 14));
      final history = [
        session('push', today.subtract(const Duration(days: 2)), routineId: 'push'),
        session('deleted', today.subtract(const Duration(days: 3)), deleted: true),
        session('week', week),
        session('older', older),
        session('today', today),
      ];
      final sets = {
        'push': [set('bench', 1, kg: 999, session: 'push')],
        'deleted': [set('squat', 1, kg: 999, session: 'deleted')],
        'week': [set('squat', 1, kg: 100, session: 'week', at: week)],
        'older': [set('squat', 1, kg: 50, session: 'older', at: older)],
      };
      final s = WorkoutSummary.build(
        session: history.last,
        sets: [set('squat', 1, kg: 60, type: SetType.warmup), set('squat', 2, kg: 110)],
        items: [item('squat', 1)],
        history: history,
        setsBySession: sets,
      );
      expect(s.sets, 1);
      expect(s.volume, 550);
      expect(s.previousVolume, 500, reason: "last week's Legs, not Push or the deleted one");
      expect(s.volumeChangePercent, 10);
      expect(s.workoutNumber, 4, reason: 'the 4th finished workout, deleted ones aside');
    });

    // The merge of main into p8ui: the summary's volume is the app's
    // (logging.md §17), as the workout's header, History, Home and Trends
    // count it; the last workout's on its own day's body weight.
    test('volume and the last time by the volume rules, each workout on its own day', () {
      const pullUp = Exercise(
        id: 'pullup',
        name: 'Pull-up',
        muscleGroup: MuscleGroups.back,
        equipmentType: 'Bodyweight',
        tracking: ExerciseTracking.bodyweight,
        bodyweightFactor: 1,
      );
      const assisted = Exercise(
        id: 'assisted',
        name: 'Assisted Pull-up',
        muscleGroup: MuscleGroups.back,
        equipmentType: 'Machine',
        tracking: ExerciseTracking.assisted,
        bodyweightFactor: 1,
      );
      const press = Exercise(
          id: 'press', name: 'Dumbbell Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Dumbbell', loadCount: 2);
      final week = today.subtract(const Duration(days: 7));
      final rules = VolumeRules(
        exercises: {for (final e in [pullUp, assisted, press]) e.id: e},
        bodyweight: BodyweightTimeline([
          BodyMeasurement(id: 'w1', kind: MeasurementKind.weight, value: 80, measuredAt: week),
          BodyMeasurement(id: 'w2', kind: MeasurementKind.weight, value: 78, measuredAt: today),
        ]),
      );
      final history = [session('week', week), session('today', today)];
      final sets = [
        set('pullup', 1, kg: 0, reps: 10), // 78 × 10
        set('pullup', 2, kg: 10, reps: 5, type: SetType.warmup), // nothing
        set('assisted', 1, kg: 28, reps: 8), // (78 − 28) × 8
        set('press', 1, kg: 20, reps: 10), // 20 × 10 × 2
      ];
      final s = WorkoutSummary.build(
        session: history.last,
        sets: sets,
        items: [item('pullup', 1)],
        history: history,
        setsBySession: {
          'week': [set('pullup', 1, kg: 0, reps: 10, session: 'week', at: week)], // 80 × 10
        },
        rules: rules,
      );
      expect(s.volume, 780 + 400 + 400);
      expect(s.previousVolume, 800, reason: "last week's pull-ups at last week's 80 kg");
      expect(s.volumeChangePercent, 98);

      final plain = WorkoutSummary.build(
        session: history.last,
        sets: sets,
        items: [item('pullup', 1)],
        history: history,
        setsBySession: {
          'week': [set('pullup', 1, kg: 0, reps: 10, session: 'week', at: week)],
        },
      );
      expect((plain.volume, plain.previousVolume), (28 * 8 + 20 * 10, 0),
          reason: 'without rules: reps × weight, as logged');
    });

    test("one record per exercise, the headline kind first at the day's best; warm-ups never", () {
      final week = today.subtract(const Duration(days: 7));
      final history = [session('week', week), session('today', today)];
      final before = {
        'week': [
          set('squat', 1, kg: 100, reps: 5, session: 'week', at: week),
          set('bench', 1, kg: 80, reps: 5, session: 'week', at: week),
        ],
      };
      final s = WorkoutSummary.build(
        session: history.last,
        sets: [
          set('squat', 1, kg: 105, reps: 5),
          set('squat', 2, kg: 107.5, reps: 5),
          set('bench', 1, kg: 200, reps: 5, type: SetType.warmup),
          set('bench', 2, kg: 80, reps: 5),
          set('row', 1, kg: 60, reps: 10), // its first workout: the baseline,
          set('row', 2, kg: 65, reps: 10), // even where it beats set 1 (F266)
        ],
        items: const [],
        history: history,
        setsBySession: before,
      );
      expect(s.records.map((r) => r.exerciseId), ['squat']);
      final squat = s.records.single;
      expect(squat.hit.kind, PrKind.e1rm);
      expect(squat.hit.value, closeTo(PrService.epley(107.5, 5), 1e-9), reason: "the day's best");
      expect(squat.hit.previous, closeTo(PrService.epley(100, 5), 1e-9), reason: 'against before today');
      expect(squat.others, 2, reason: 'heaviest weight and best set volume too');
    });

    test('only workouts before this one are records to beat', () {
      final week = today.subtract(const Duration(days: 7));
      final later = today.add(const Duration(days: 1));
      final history = [session('week', week), session('today', today), session('later', later)];
      final s = WorkoutSummary.build(
        session: history[1],
        sets: [set('squat', 1, kg: 100), set('squat', 2, kg: 110)],
        items: const [],
        history: history,
        setsBySession: {
          'week': [set('squat', 1, kg: 105, session: 'week', at: week)],
          'later': [set('squat', 1, kg: 200, session: 'later', at: later)],
        },
      );
      expect(s.records.single.hit.kind, PrKind.e1rm, reason: 'set 2 beat last week; tomorrow is not before');
      expect(s.records.single.hit.previous, closeTo(PrService.epley(105, 5), 1e-9));
      expect(s.workoutNumber, 2);
    });

    test("an exercise's first workout is its baseline: no record, though set 2 beat set 1 (F266)", () {
      final s = WorkoutSummary.build(
        session: session('today', today),
        sets: [set('squat', 1, kg: 100), set('squat', 2, kg: 110)],
        items: const [],
        history: [session('today', today)],
        setsBySession: const {},
      );
      expect(s.records, isEmpty);
      expect(
          WorkoutSummary.recordCounts(sessions: [session('today', today)], setsBySession: {
            'today': [set('squat', 1, kg: 100), set('squat', 2, kg: 110)],
          }),
          isEmpty,
          reason: "History's tile counts none either");
    });
  });
}
