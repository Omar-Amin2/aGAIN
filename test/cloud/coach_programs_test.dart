// The Firestore layer of coach programs (coach-2 T5): what a document becomes.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';

Map<String, Object?> _day(String name) {
  const bench = Exercise(id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: 'Chest', equipmentType: 'Barbell');
  final payload = CoachProgramPayload.fromRoutines(
    name: 'Strength',
    daysPerWeek: 3,
    library: {bench.id: bench},
    days: [
      (
        Routine(id: 'r1', name: name, createdAt: DateTime(2026)),
        [
          const RoutineExercise(
            id: 'i1',
            routineId: 'r1',
            exerciseId: 'seed-bench-press',
            targetSets: 3,
            targetReps: 8,
            targetWeight: 60,
            orderInRoutine: 0,
          ),
        ],
      ),
    ],
  );
  return (payload.toJson()['days']! as List).single as Map<String, Object?>;
}

Map<String, Object?> _doc({Object? sentAt, Object? acceptedAt, Object? days, String status = 'pending'}) => {
  'linkId': 'coach-1_me',
  'coachUid': 'coach-1',
  'coachName': 'Karim',
  'name': 'Strength',
  'daysPerWeek': 3,
  'days': days ?? [_day('Push A')],
  'status': status,
  'update': false,
  'sentAt': sentAt,
  'acceptedAt': acceptedAt,
};

void main() {
  group('FirestoreCoachPrograms.parsePrograms', () {
    test('converts Timestamps to DateTimes (Ruling P20)', () {
      final sent = DateTime.utc(2026, 11, 2, 9);
      final accepted = DateTime.utc(2026, 11, 3, 9);
      final out = FirestoreCoachPrograms.parsePrograms([
        ('p1', _doc(sentAt: Timestamp.fromDate(sent), acceptedAt: Timestamp.fromDate(accepted), status: 'accepted')),
      ]);
      expect(out.single.sentAt.toUtc(), sent);
      expect(out.single.acceptedAt!.toUtc(), accepted);
      expect(out.single.status, PendingStatus.accepted);
      expect(out.single.program.days.single.name, 'Push A');
    });

    test('skips a document without days', () {
      final out = FirestoreCoachPrograms.parsePrograms([
        ('bad', _doc(sentAt: Timestamp.fromDate(DateTime(2026, 11, 2)), days: <Object?>[])),
        ('good', _doc(sentAt: Timestamp.fromDate(DateTime(2026, 11, 2)))),
      ]);
      expect(out.map((p) => p.id), ['good']);
    });

    test('skips a document whose days are not a list, without throwing', () {
      final out = FirestoreCoachPrograms.parsePrograms([
        ('bad', _doc(sentAt: Timestamp.fromDate(DateTime(2026, 11, 2)), days: 'nope')),
        ('worse', _doc(sentAt: Timestamp.fromDate(DateTime(2026, 11, 2)), days: [5, 'x'])),
        ('good', _doc(sentAt: Timestamp.fromDate(DateTime(2026, 11, 2)))),
      ]);
      expect(out.map((p) => p.id), ['good']);
    });

    test('skips a document that is not a send at all', () {
      expect(FirestoreCoachPrograms.parsePrograms([('x', <String, Object?>{'hello': 1})]), isEmpty);
    });
  });

  group('FirestoreCoachTemplates.parseTemplates', () {
    test('reads name, days and updatedAt, newest first, skipping odd documents', () {
      final out = FirestoreCoachTemplates.parseTemplates([
        ('old', {'name': 'A', 'daysPerWeek': 3, 'days': [_day('Push A')], 'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 1))}),
        ('new', {'name': 'B', 'daysPerWeek': null, 'days': [_day('Push B')], 'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 3))}),
        ('bad', {'name': 'C', 'days': <Object?>[], 'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 4))}),
      ]);
      expect(out.map((t) => t.id), ['new', 'old']);
      expect(out.first.updatedAt.toUtc(), DateTime.utc(2026, 11, 3));
      expect(out.first.program.name, 'B');
      expect(FirestoreCoachTemplates.parseTemplates([('x', {'name': 'A', 'days': 'nope', 'updatedAt': 1})]), isEmpty);
    });
  });
}
