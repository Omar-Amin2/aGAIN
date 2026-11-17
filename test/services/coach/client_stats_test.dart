// What the coach's Clients rows and client page work out of a client's synced
// data (coach-2 T7).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/cloud/client_data.dart';
import 'package:workout_tracker/services/coach/client_stats.dart';

// Wednesday.
final now = DateTime(2026, 11, 4, 12);

WorkoutSession session(
  String id,
  DateTime date, {
  bool finished = true,
  bool deleted = false,
}) => WorkoutSession(
  id: id,
  date: date,
  durationSeconds: 3600,
  finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
  deletedAt: deleted ? date : null,
  deviceId: 'phone-1',
);

Program program(String template, {String id = 'p1', DateTime? archived}) =>
    Program(
      id: id,
      templateId: template,
      name: 'Plan',
      startedAt: DateTime(2026, 10, 1),
      archivedAt: archived,
    );

List<Routine> days(String programId, int n) => [
  for (var i = 0; i < n; i++)
    Routine(
      id: '$programId-$i',
      name: 'Day $i',
      createdAt: DateTime(2026, 10, 1),
      programId: programId,
      programDay: i,
    ),
];

ClientWeek week(ClientSnapshot s, {int firstWeekday = DateTime.monday}) =>
    ClientStats.week(s, now, firstWeekday: firstWeekday);

void main() {
  group('week', () {
    test('two this week of a custom:4 program: done 2, planned 4', () {
      final w = week(
        ClientSnapshot(
          sessions: [
            session('b', DateTime(2026, 11, 3, 18)),
            session('a', DateTime(2026, 11, 2, 18)),
          ],
          programs: [program('custom:4')],
          routines: days('p1', 3),
        ),
      );
      expect(w.done, 2);
      expect(w.planned, 4);
      expect(w.lastWorkout, DateTime(2026, 11, 3, 18));
    });

    test('no running program: planned null', () {
      final s = ClientSnapshot(
        sessions: [session('a', DateTime(2026, 11, 2))],
        programs: [program('custom:4', archived: DateTime(2026, 10, 20))],
        routines: days('p1', 4),
      );
      expect(week(s).planned, isNull);
      expect(week(const ClientSnapshot()).done, 0);
      expect(week(const ClientSnapshot()).lastWorkout, isNull);
    });

    test('a starter program of 5 days: planned 5, of 9 days: 7', () {
      ClientSnapshot of(int n) =>
          ClientSnapshot(programs: [program('ppl')], routines: days('p1', n));
      expect(week(of(5)).planned, 5);
      expect(week(of(9)).planned, 7);
    });

    test('a running program with no days plans nothing', () {
      expect(week(ClientSnapshot(programs: [program('ppl')])).planned, isNull);
    });

    test('a deleted or unfinished workout does not count', () {
      final w = week(
        ClientSnapshot(
          sessions: [
            session('live', DateTime(2026, 11, 3)),
            session('gone', DateTime(2026, 11, 3, 20), deleted: true),
            session('open', DateTime(2026, 11, 4, 9), finished: false),
          ],
        ),
      );
      expect(w.done, 1);
      expect(w.lastWorkout, DateTime(2026, 11, 3));
    });

    test(
      'a workout last Sunday with weeks starting Saturday counts this week',
      () {
        final s = ClientSnapshot(
          sessions: [session('a', DateTime(2026, 11, 1, 10))],
        );
        expect(week(s).done, 0);
        expect(week(s, firstWeekday: DateTime.saturday).done, 1);
      },
    );

    test(
      'last workout is the newest finished one, even from an earlier week',
      () {
        final w = week(
          ClientSnapshot(
            sessions: [
              session('a', DateTime(2026, 10, 20, 8)),
              session('b', DateTime(2026, 10, 10)),
            ],
          ),
        );
        expect(w.done, 0);
        expect(w.lastWorkout, DateTime(2026, 10, 20, 8));
      },
    );
  });

  group('currentProgram', () {
    test(
      'the newest running program with its days in order, and whether the coach sent it',
      () {
        final p = ClientStats.currentProgram(
          ClientSnapshot(
            programs: [
              program('custom:3', id: 'new'),
              program('ppl', id: 'old'),
            ],
            routines: [...days('new', 2).reversed, ...days('old', 1)],
            fromCoach: const {'new'},
          ),
        )!;
        expect(p.program.id, 'new');
        expect(p.days.map((r) => r.programDay), [0, 1]);
        expect(p.fromCoach, isTrue);
      },
    );

    test('none when every program is archived or there are none', () {
      expect(ClientStats.currentProgram(const ClientSnapshot()), isNull);
      expect(
        ClientStats.currentProgram(
          ClientSnapshot(
            programs: [program('ppl', archived: DateTime(2026, 10, 2))],
          ),
        ),
        isNull,
      );
    });
  });

  group('lifts', () {
    SetEntry set(String id, String session, double kg, int reps) => SetEntry(
      id: id,
      sessionId: session,
      exerciseId: 'bench',
      actualReps: reps,
      actualWeight: kg,
      setNumber: 1,
    );

    final s = ClientSnapshot(
      sessions: [
        session('late', DateTime(2026, 11, 3)),
        session('open', DateTime(2026, 11, 4), finished: false),
        session('early', DateTime(2026, 10, 20)),
      ],
      setsBySession: {
        'early': [set('a', 'early', 60, 5)],
        'late': [set('b', 'late', 80, 5)],
        'open': [set('c', 'open', 200, 5)],
      },
    );

    test('records and the series ignore a workout still in progress', () {
      expect(ClientStats.records(s).records.single.heaviestWeight, 80);
      final series = ClientStats.liftSeries(s, 'bench');
      expect(series.map((p) => p.date), [
        DateTime(2026, 10, 20),
        DateTime(2026, 11, 3),
      ]);
      expect(ClientStats.liftSeries(s, 'squat'), isEmpty);
    });
  });

  group('exerciseName', () {
    Exercise ex(String id, String name) => Exercise(
      id: id,
      name: name,
      muscleGroup: 'Chest',
      equipmentType: 'Barbell',
    );

    test(
      'their own exercise, then the library, then the name copied into their sets',
      () {
        final s = ClientSnapshot(
          exercises: {'mine': ex('mine', 'My curl')},
          exerciseNames: const {'mine': 'Old', 'seed': 'Copied'},
        );
        Exercise? library(String id) =>
            id == 'seed' ? ex('seed', 'Library name') : null;
        expect(ClientStats.exerciseName(s, 'mine', library), 'My curl');
        expect(ClientStats.exerciseName(s, 'seed', library), 'Library name');
        expect(ClientStats.exerciseName(s, 'seed', (_) => null), 'Copied');
        expect(ClientStats.exerciseName(s, 'unknown', (_) => null), 'Exercise');
      },
    );
  });
}
