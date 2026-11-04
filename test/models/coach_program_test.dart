import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';

const _bench = Exercise(id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: 'Chest', equipmentType: 'Barbell');
const _row = Exercise(id: 'seed-row', name: 'Barbell Row', muscleGroup: 'Back', equipmentType: 'Barbell');

RoutineExercise _item(String routine, Exercise e, int order, {double weight = 0}) => RoutineExercise(
  id: '$routine-$order',
  routineId: routine,
  exerciseId: e.id,
  targetSets: 3,
  targetReps: 8,
  targetWeight: weight,
  orderInRoutine: order,
);

CoachProgramPayload _payload({int? perWeek = 3}) => CoachProgramPayload.fromRoutines(
  name: 'Strength',
  daysPerWeek: perWeek,
  library: {for (final e in [_bench, _row]) e.id: e},
  days: [
    (Routine(id: 'r1', name: 'Push A', createdAt: DateTime(2026)), [_item('r1', _bench, 0, weight: 60), _item('r1', _row, 1)]),
    (Routine(id: 'r2', name: 'Pull A', createdAt: DateTime(2026)), [_item('r2', _row, 0, weight: 50)]),
  ],
);

void main() {
  test('fromRoutines then toJson then fromJson keeps names, order, weights and days a week', () {
    final back = CoachProgramPayload.fromJson(_payload().toJson());
    expect(back.name, 'Strength');
    expect(back.daysPerWeek, 3);
    expect(back.days.map((d) => d.name), ['Push A', 'Pull A']);
    expect(back.days[0].exercises.map((e) => e.name), ['Barbell Bench Press', 'Barbell Row']);
    expect(back.days[0].exercises.map((e) => e.weightKg), [60, 0]);
    expect(back.days[1].exercises.single.weightKg, 50);
    expect(back.days[0].includesWeights, isTrue);
  });

  test('each day carries program {name, day, days_per_week}', () {
    final days = _payload().toJson()['days']! as List;
    expect([for (final d in days) (d as Map)['program']], [
      {'name': 'Strength', 'day': 0, 'days_per_week': 3},
      {'name': 'Strength', 'day': 1, 'days_per_week': 3},
    ]);
    final open = (_payload(perWeek: null).toJson()['days']! as List).first as Map;
    expect(open['program'], {'name': 'Strength', 'day': 0});
  });

  test('fromJson of a day without exercises throws', () {
    final json = _payload().toJson();
    ((json['days']! as List).first as Map<String, Object?>)['exercises'] = <Object?>[];
    expect(() => CoachProgramPayload.fromJson(json), throwsFormatException);
    expect(() => CoachProgramPayload.fromJson({'name': 'X', 'days': <Object?>[]}), throwsFormatException);
  });

  test('a pending program reads as the server stores it', () {
    final p = PendingProgram.fromJson('s1', {
      ..._payload().toJson(),
      'linkId': 'c_k',
      'coachUid': 'c',
      'coachName': 'Karim',
      'status': 'accepted',
      'update': true,
      'sentAt': 1793696400000,
      'acceptedAt': 1793696500000,
    });
    expect((p.id, p.linkId, p.coachName, p.status, p.update), ('s1', 'c_k', 'Karim', PendingStatus.accepted, true));
    expect(p.sentAt, DateTime.fromMillisecondsSinceEpoch(1793696400000));
    expect(p.acceptedAt, DateTime.fromMillisecondsSinceEpoch(1793696500000));
    expect(() => PendingProgram.fromJson('s2', {..._payload().toJson(), 'status': 'x'}), throwsFormatException);
  });
}
