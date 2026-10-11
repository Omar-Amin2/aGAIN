// Weekly hard sets per muscle (logging.md §19): primary muscles +1, the
// muscles an exercise also works +0.5; only working and failure sets at RPE
// 7 or more (roadmap E33; or unrated) of exercises that aren't cardio; a single-side pair
// once; exercises without muscle data in their coarse group; the week from
// its first day, so the week under way counts what is done so far (§19.4).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';

const _bench = Exercise(
  id: 'bench',
  name: 'Bench Press',
  muscleGroup: MuscleGroups.chest,
  equipmentType: 'Barbell',
  primaryMuscles: ['chest'],
  secondaryMuscles: ['shoulders', 'triceps'],
);
const _row = Exercise(
  id: 'row',
  name: 'Barbell Row',
  muscleGroup: MuscleGroups.back,
  equipmentType: 'Barbell',
  // Lats and middle back are both Back: the bucket gets 1, not 1.5.
  primaryMuscles: ['middle back'],
  secondaryMuscles: ['lats', 'biceps'],
);
const _split = Exercise(
  id: 'split',
  name: 'Split Squat',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Dumbbell',
  isUnilateral: true,
  primaryMuscles: ['quadriceps'],
  secondaryMuscles: ['glutes', 'hamstrings'],
);
const _plank = Exercise(
  id: 'plank',
  name: 'Plank',
  muscleGroup: MuscleGroups.core,
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.duration,
  primaryMuscles: ['abdominals'],
);
const _bike = Exercise(
  id: 'bike',
  name: 'Bike',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Machine',
  tracking: ExerciseTracking.cardio,
  primaryMuscles: ['quadriceps'],
);
// Custom exercises from before v6: no muscle data.
const _customLegs =
    Exercise(id: 'c-legs', name: 'Sled', muscleGroup: MuscleGroups.legs, equipmentType: 'Other', isCustom: true);
const _customArms =
    Exercise(id: 'c-arms', name: 'Grip', muscleGroup: MuscleGroups.arms, equipmentType: 'Other', isCustom: true);
const _customChest =
    Exercise(id: 'c-chest', name: 'Fly', muscleGroup: MuscleGroups.chest, equipmentType: 'Cable', isCustom: true);
const _customOther = Exercise(
    id: 'c-full', name: 'Burpee complex', muscleGroup: 'Full body', equipmentType: 'Other', isCustom: true);

final _library = {
  for (final e in [_bench, _row, _split, _plank, _bike, _customLegs, _customArms, _customChest, _customOther])
    e.id: e,
};

// Wednesday; weeks start on Monday Sep 28.
final _now = DateTime(2026, 9, 30, 18);
final _monday = DateTime(2026, 9, 28);

var _n = 0;
SetEntry _set(String exercise, int number,
        {SetType type = SetType.normal, double? rpe, Side? side, String session = 'w', int reps = 8}) =>
    SetEntry(
      id: 'set-${_n++}',
      sessionId: session,
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: 50,
      setNumber: number,
      setType: type,
      rpe: rpe,
      side: side,
    );

Map<MuscleBucket, double> _week(List<SetEntry> sets, {DateTime? on, DateTime? weekStart}) {
  final session = WorkoutSession(id: 'w', date: on ?? DateTime(2026, 9, 29, 9), durationSeconds: 60);
  return StatsService.weeklyHardSets(
    sessions: [session],
    setsBySession: {'w': sets},
    exercises: _library,
    weekStart: weekStart ?? _monday,
  );
}

void main() {
  test('a primary muscle counts 1, a secondary one 0.5', () {
    final sets = _week([_set('bench', 1), _set('bench', 2), _set('bench', 3)]);
    expect(sets, {MuscleBucket.chest: 3, MuscleBucket.shoulders: 1.5, MuscleBucket.triceps: 1.5});
  });

  test('a bucket a set works as primary and secondary counts once, at 1', () {
    expect(StatsService.hardSetShares(_row), {MuscleBucket.back: 1, MuscleBucket.biceps: 0.5});
    expect(_week([_set('row', 1), _set('row', 2)]), {MuscleBucket.back: 2, MuscleBucket.biceps: 1});
  });

  test('warm-ups, drop sets and RPE below 7 are left out; RPE 7, unrated and failure count (E33)', () {
    final sets = _week([
      _set('bench', 1, type: SetType.warmup),
      _set('bench', 2, type: SetType.drop),
      _set('bench', 3, rpe: 6),
      _set('bench', 4, rpe: 6.5),
      _set('bench', 5, rpe: 7),
      _set('bench', 6),
      _set('bench', 7, type: SetType.failure, rpe: 10),
    ]);
    expect(sets[MuscleBucket.chest], 3);
    expect(StatsService.hardSetMinRpe, 7);
    expect(StatsService.isHardSet(_set('bench', 1, rpe: 6), _bench), isFalse, reason: '4 in reserve');
    expect(StatsService.isHardSet(_set('bench', 1, rpe: 6.5), _bench), isFalse);
    expect(StatsService.isHardSet(_set('bench', 1, rpe: 7), _bench), isTrue);
  });

  test('cardio never counts; a hold does', () {
    final sets = _week([_set('bike', 1), _set('plank', 1, reps: 1)]);
    expect(sets, {MuscleBucket.abs: 1});
  });

  test('a single-side pair counts once, and it is hard if either side is', () {
    final sets = _week([
      _set('split', 1, side: Side.left),
      _set('split', 1, side: Side.right),
      _set('split', 2, side: Side.left, rpe: 5),
      _set('split', 2, side: Side.right, rpe: 7),
      _set('split', 3, side: Side.left, rpe: 5),
      _set('split', 3, side: Side.right, rpe: 5),
    ]);
    expect(sets, {MuscleBucket.quads: 2, MuscleBucket.glutes: 1, MuscleBucket.hamstrings: 1});
  });

  test('the same set number in two cards of one exercise counts twice', () {
    final second = SetEntry(
        id: 'occ', sessionId: 'w', exerciseId: 'bench', actualReps: 5, actualWeight: 60, setNumber: 1, occurrence: 1);
    expect(_week([_set('bench', 1), second])[MuscleBucket.chest], 2);
  });

  test('exercises without muscle data fall back on their coarse group', () {
    final sets = _week([
      _set('c-legs', 1),
      _set('c-arms', 1),
      _set('c-chest', 1),
      _set('c-full', 1),
      _set('unknown', 1),
    ]);
    expect(sets, {
      MuscleBucket.legsUnspecified: 1,
      MuscleBucket.armsUnspecified: 1,
      MuscleBucket.chest: 1,
      MuscleBucket.other: 2,
    });
    expect(MuscleBucket.legsUnspecified.isMuscle, isFalse);
    expect(MuscleBucket.legsUnspecified.label, 'Legs (unspecified)');
  });

  test('a partial current week counts what is done so far; the week before is left out', () {
    final sessions = [
      WorkoutSession(id: 'sun', date: DateTime(2026, 9, 27, 20), durationSeconds: 60),
      WorkoutSession(id: 'mon', date: DateTime(2026, 9, 28, 0, 30), durationSeconds: 60),
      WorkoutSession(id: 'wed', date: _now, durationSeconds: 60),
    ];
    final sets = {
      'sun': [_set('bench', 1, session: 'sun'), _set('bench', 2, session: 'sun')],
      'mon': [_set('bench', 1, session: 'mon')],
      'wed': [_set('row', 1, session: 'wed')],
    };
    final thisWeek = StatsService.weeklyHardSets(
        sessions: sessions, setsBySession: sets, exercises: _library, weekStart: _monday);
    expect(thisWeek, {
      MuscleBucket.chest: 1,
      MuscleBucket.shoulders: 0.5,
      MuscleBucket.triceps: 0.5,
      MuscleBucket.back: 1,
      MuscleBucket.biceps: 0.5,
    });
    final lastWeek = StatsService.weeklyHardSets(
        sessions: sessions, setsBySession: sets, exercises: _library, weekStart: DateTime(2026, 9, 21));
    expect(lastWeek[MuscleBucket.chest], 2);
    // A week that starts on Sunday (Settings' week start) takes Sunday's.
    final fromSunday = StatsService.weeklyHardSets(
        sessions: sessions, setsBySession: sets, exercises: _library, weekStart: DateTime(2026, 9, 27));
    expect(fromSunday[MuscleBucket.chest], 3);
  });

  test('workouts in Recently deleted never count', () {
    final sessions = [
      WorkoutSession(id: 'w', date: DateTime(2026, 9, 29), durationSeconds: 60, deletedAt: _now),
    ];
    expect(
      StatsService.weeklyHardSets(
          sessions: sessions, setsBySession: {'w': [_set('bench', 1)]}, exercises: _library, weekStart: _monday),
      isEmpty,
    );
  });

  test('the 4-week average leaves the week under way out', () {
    final sessions = [
      for (var w = 0; w <= 4; w++)
        WorkoutSession(id: 'w$w', date: DateTime(2026, 9, 29 - 7 * w, 9), durationSeconds: 60),
    ];
    final sets = {
      // This week 9 sets (left out); then 4, 4, 2 and none.
      'w0': [for (var i = 1; i <= 9; i++) _set('bench', i, session: 'w0')],
      'w1': [for (var i = 1; i <= 4; i++) _set('bench', i, session: 'w1')],
      'w2': [for (var i = 1; i <= 4; i++) _set('bench', i, session: 'w2')],
      'w3': [for (var i = 1; i <= 2; i++) _set('bench', i, session: 'w3')],
    };
    final avg = StatsService.averageHardSets(
        sessions: sessions, setsBySession: sets, exercises: _library, thisWeekStart: _monday);
    expect(avg[MuscleBucket.chest], 2.5);
    expect(avg[MuscleBucket.triceps], 1.25);
  });

  test('a history shorter than 4 weeks averages the full weeks trained in, at least one', () {
    // Started 10 days before this Wednesday (a Sunday): two full weeks.
    final sessions = [
      WorkoutSession(id: 'w0', date: DateTime(2026, 9, 20, 9), durationSeconds: 60),
      WorkoutSession(id: 'w1', date: DateTime(2026, 9, 22, 9), durationSeconds: 60),
    ];
    final sets = {
      'w0': [_set('bench', 1, session: 'w0')],
      'w1': [for (var i = 1; i <= 11; i++) _set('bench', i, session: 'w1')],
    };
    expect(StatsService.averageWeeks(sessions: sessions, thisWeekStart: _monday), 2);
    expect(
        StatsService.averageHardSets(
            sessions: sessions, setsBySession: sets, exercises: _library, thisWeekStart: _monday)[MuscleBucket.chest],
        6, reason: '12 sets over 2 weeks, not 4');
    // Only last week: that week.
    expect(StatsService.averageWeeks(sessions: [sessions[1]], thisWeekStart: _monday), 1);
    // Only this week, or nothing: 1, so nothing is divided by 0.
    expect(StatsService.averageWeeks(
        sessions: [WorkoutSession(id: 'x', date: DateTime(2026, 9, 29), durationSeconds: 60)],
        thisWeekStart: _monday), 1);
    expect(StatsService.averageWeeks(sessions: const [], thisWeekStart: _monday), 1);
    // A deleted first workout doesn't count as history.
    expect(
        StatsService.averageWeeks(sessions: [
          WorkoutSession(id: 'd', date: DateTime(2026, 8, 1), durationSeconds: 60, deletedAt: _now),
          sessions[1],
        ], thisWeekStart: _monday),
        1);
  });

  group('muscles as stored', () {
    test('the dataset\'s 17 names, each in one of 14 buckets', () {
      expect(Muscle.values, hasLength(17));
      expect(MuscleBucket.muscles, hasLength(14));
      for (final m in Muscle.values) {
        expect(Muscle.fromName(m.dbName), m);
        expect(m.bucket.isMuscle, isTrue);
        expect(m.bucket.members, contains(m));
      }
      expect(Muscle.fromName(' Lower Back '), Muscle.lowerBack);
      expect(Muscle.fromName('obliques'), isNull, reason: 'a newer dataset\'s name');
    });

    test('a muscle listed as primary is never secondary too, and unknown names are skipped', () {
      const e = Exercise(
        id: 'x',
        name: 'X',
        muscleGroup: MuscleGroups.legs,
        equipmentType: 'Barbell',
        primaryMuscles: ['quadriceps', 'quadriceps', 'wings'],
        secondaryMuscles: ['quadriceps', 'glutes'],
      );
      expect(e.primaryMuscleList, [Muscle.quadriceps]);
      expect(e.secondaryMuscleList, [Muscle.glutes]);
      expect(e.hasMuscleData, isTrue);
      expect(_customLegs.hasMuscleData, isFalse);
    });

    test('the band is 10 to 20 sets', () {
      expect(StatsService.hardSetBand, (low: 10.0, high: 20.0));
    });
  });
}
