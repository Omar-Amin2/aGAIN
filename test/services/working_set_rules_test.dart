// The merge of main (P5b) into p8ui: one rule for which sets are working
// sets. P5b's progression and the summary's score read the working sets
// (`SetType.countsTowardTarget`); P8's hard sets per muscle (logging.md
// §19.1), the exercise page's records and Set records read the same sets:
// warm-ups and drop sets never count, a failure set does.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/services/workout_summary.dart';

const _bench = Exercise(
  id: 'bench',
  name: 'Barbell Bench Press',
  muscleGroup: MuscleGroups.chest,
  equipmentType: 'Barbell',
  primaryMuscles: ['chest'],
);

void main() {
  test('working sets, records and hard sets are the same set types', () {
    final working = [for (final t in SetType.values) if (t.countsTowardTarget) t];
    expect(working, [SetType.normal, SetType.failure]);
    expect([for (final t in SetType.values) if (t.countsForPr) t], working);
    expect([for (final t in SetType.values) if (t.countsAsHardSet) t], working);
  });

  test('a warm-up, a working set, a failure set and a drop: every reader counts the same two', () {
    final day = DateTime(2026, 10, 6, 18);
    final session = WorkoutSession(id: 'w', date: day, durationSeconds: 3600, finishedAt: day);
    var n = 0;
    SetEntry set(int number, double kg, int reps, SetType type, {double? rpe}) => SetEntry(
          id: 'set-${n++}',
          sessionId: 'w',
          exerciseId: 'bench',
          actualReps: reps,
          actualWeight: kg,
          setNumber: number,
          setType: type,
          rpe: rpe,
          loggedAt: day.add(Duration(minutes: n)),
        );
    final sets = [
      set(1, 60, 10, SetType.warmup),
      set(2, 100, 5, SetType.normal, rpe: 8),
      set(3, 100, 6, SetType.failure),
      set(4, 70, 12, SetType.drop),
    ];

    // P5b: the score's sets done and what progression reads.
    expect(WorkoutScore.doneWorkingSets(sets), {(exerciseId: 'bench', occurrence: 0): 2},
        reason: 'by card (P7: the same exercise twice is two)');
    final read = ProgressionService.sessionsFrom(sets.reversed).single;
    expect([for (final g in read.groups) g.setNumber], [2, 3]);

    // P8: hard sets per muscle.
    expect(
        StatsService.weeklyHardSets(
          sessions: [session],
          setsBySession: {'w': sets},
          exercises: {'bench': _bench},
          weekStart: StatsService.startOfWeek(day),
        ),
        {MuscleBucket.chest: 2.0});

    // P8: the exercise page's records and Set records.
    final records = PrRecords();
    for (final s in sets) {
      records.add(s, day);
    }
    expect(records.heaviest(), 100);
    expect(records.repMax(12), isNull, reason: "the drop's 12 reps are no record");
    final table = StatsService.repMaxTable(
        exerciseId: 'bench', sessions: [session], setsBySession: {'w': sets}, estimates: false);
    expect([for (final r in table) (r.reps, r.loadKg, r.fromReps)], [
      for (var r = 1; r <= 5; r++) (r, 100.0, 6),
      (6, 100.0, 6),
    ], reason: 'the failure set is the best set to 6 reps; the warm-up and the drop make no rows');
  });
}
