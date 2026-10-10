import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/bodyweight_timeline.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/stats/volume_rules.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';

/// The workout's running total by P8's volume rules (logging.md §17; the
/// merge of main into p8ui): `ActiveSessionController.totalVolume` counts
/// as the summary, History, Home and Trends do, the body weight taken on
/// the workout's day. Without rules (no screen) it is reps × weight.
void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Pull', createdAt: DateTime(2026));

  RoutineExercise item(String exerciseId, int order, {int reps = 10, double kg = 0}) => RoutineExercise(
        id: 'i-$exerciseId',
        routineId: 'r1',
        exerciseId: exerciseId,
        targetSets: 2,
        targetReps: reps,
        targetWeight: kg,
        orderInRoutine: order,
        restSeconds: 60,
      );

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    await helper.db.insert('exercises', {
      'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
      'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
    });
    await helper.db.insert('exercises', {
      'id': 'assisted', 'name': 'Assisted Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Machine',
      'is_custom': 1, 'tracking': 'assisted', 'bodyweight_factor': 1.0,
    });
    await helper.db.insert('exercises', {
      'id': 'dbrow', 'name': 'Dumbbell Row', 'muscle_group': 'Back', 'equipment_type': 'Dumbbell',
      'is_custom': 1, 'load_count': 2,
    });
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  test('bodyweight, assisted and per-dumbbell sets count by the rules; warm-ups never', () async {
    final c = await ActiveSessionController.start(
      repo: SessionRepository(helper.db),
      routine: routine,
      items: [item('pullup', 0), item('assisted', 1, reps: 8, kg: 30), item('dbrow', 2, kg: 20)],
      library: library,
      previous: PreviousPerformance.empty,
    );
    final [pullUp, assisted, row] = c.exercises;
    for (final e in [pullUp, assisted, row]) {
      expect(await c.logRow(e, (setNumber: 1, side: null))!.saved, isNull);
    }
    expect(await c.setSetType(pullUp, 2, SetType.warmup), isNull);
    expect(await c.logRow(pullUp, (setNumber: 2, side: null))!.saved, isNull);
    expect(c.totalVolume, 0 + 30 * 8 + 20 * 10, reason: 'no screen yet: reps × weight, as logged');

    final day = c.session.date;
    final rules = VolumeRules(
      exercises: library,
      bodyweight: BodyweightTimeline([
        BodyMeasurement(
            id: 'before', kind: MeasurementKind.weight, value: 75, measuredAt: day.subtract(const Duration(days: 3))),
        BodyMeasurement(
            id: 'after', kind: MeasurementKind.weight, value: 90, measuredAt: day.add(const Duration(days: 2))),
      ]),
    );
    c.volumeRules = rules;
    expect(c.totalVolume, 75 * 10 + (75 - 30) * 8 + 20 * 10 * 2,
        reason: "the body weight of the workout's day, not a later weigh-in; the warm-up adds nothing");
    final logged = [for (final e in c.exercises) ...e.sets];
    expect(c.totalVolume, StatsService.totalVolume(logged, rules: rules, on: day),
        reason: 'what the summary and History count for it');

    c.volumeRules = VolumeRules(exercises: library, bodyweight: rules.bodyweight, countBodyweight: false);
    expect(c.totalVolume, 0 + 0 + 20 * 10 * 2, reason: "Settings' switch off: added weight only, no help counted");
  });
}
