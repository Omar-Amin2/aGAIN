import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/next_workout.dart';

final push = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026), position: 0);
final pull = Routine(id: 'pull', name: 'Pull', createdAt: DateTime(2026), position: 1);
final legs = Routine(id: 'legs', name: 'Legs', createdAt: DateTime(2026), position: 2);
final ppl = [push, pull, legs];

/// Monday 5 January 2026, 18:00.
final now = DateTime(2026, 1, 5, 18);

var _n = 0;

/// A workout finished [daysAgo] days before [now], at the same time of day.
WorkoutSession done(Routine? r, {double daysAgo = 1, bool finished = true, bool deleted = false}) {
  final date = now.subtract(Duration(minutes: (daysAgo * 24 * 60).round()));
  return WorkoutSession(
    id: 's${_n++}',
    date: date,
    durationSeconds: 3600,
    routineId: r?.id,
    finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
    deletedAt: deleted ? now : null,
  );
}

NextWorkout? resolve(List<WorkoutSession> sessions,
        {List<Routine>? routines, Set<String>? withExercises}) =>
    NextWorkout.resolve(
      routines: routines ?? ppl,
      withExercises: withExercises ?? {for (final r in routines ?? ppl) r.id},
      sessions: sessions,
      now: now,
    );

void main() {
  test('no routines: nothing to offer', () {
    expect(resolve([], routines: []), isNull);
  });

  test('nothing finished yet: the first routine', () {
    final next = resolve([])!;
    expect(next.routine, push);
    expect(next.lastDone, isNull);
    expect(next.needsExercises, isFalse);
  });

  group('push / pull / legs rotation', () {
    test('after Pull comes Legs, not the last one done', () {
      final next = resolve([done(push, daysAgo: 3), done(pull, daysAgo: 1)])!;
      expect(next.routine, legs);
    });

    test('after Legs it wraps round to Push', () {
      final next = resolve([done(push, daysAgo: 5), done(pull, daysAgo: 3), done(legs, daysAgo: 1)])!;
      expect(next.routine, push);
      expect(next.lastDone, now.subtract(const Duration(days: 5)));
    });

    test('the sessions may come in any order', () {
      final next = resolve([done(pull, daysAgo: 1), done(legs, daysAgo: 9), done(push, daysAgo: 3)])!;
      expect(next.routine, legs);
    });

    test('a routine done out of turn in the last 20 h is skipped', () {
      // Pull last night (18 h ago), then Push this morning: Pull is next
      // in the rotation but was just done, so Legs.
      final next = resolve([done(pull, daysAgo: 0.75), done(push, daysAgo: 0.3)])!;
      expect(next.routine, legs);
    });

    test('20 h or more ago is due again', () {
      final next = resolve([done(pull, daysAgo: 20 / 24), done(push, daysAgo: 0.3)])!;
      expect(next.routine, pull);
    });

    test('when everything was done in the last 20 h: the one done longest ago', () {
      final next = resolve([
        done(legs, daysAgo: 0.7),
        done(pull, daysAgo: 0.5),
        done(push, daysAgo: 0.1),
      ])!;
      expect(next.routine, legs);
    });

    test('a single routine done days ago comes round again', () {
      expect(resolve([done(push, daysAgo: 3)], routines: [push])!.routine, push);
    });

    test('routines without exercises are passed over', () {
      final next = resolve([done(push, daysAgo: 1)], withExercises: {'push', 'legs'})!;
      expect(next.routine, legs);
    });

    test('a routine emptied since it was done still keeps its place', () {
      final next = resolve([done(push, daysAgo: 3), done(pull, daysAgo: 1)],
          withExercises: {'push', 'legs'})!;
      expect(next.routine, legs);
    });
  });

  group('freeform last', () {
    test('routines never done come first, in list order', () {
      final next = resolve([done(push, daysAgo: 3), done(null, daysAgo: 1)])!;
      expect(next.routine, pull);
    });

    test('then the routine done longest ago', () {
      final next = resolve([
        done(legs, daysAgo: 6),
        done(push, daysAgo: 4),
        done(pull, daysAgo: 2),
        done(null, daysAgo: 1),
      ])!;
      expect(next.routine, legs);
    });

    test('a workout whose routine was deleted counts as freeform', () {
      final gone = Routine(id: 'gone', name: 'Arms', createdAt: DateTime(2026));
      final next = resolve([done(push, daysAgo: 3), done(gone, daysAgo: 1)])!;
      expect(next.routine, pull);
    });
  });

  test('unfinished and deleted workouts are ignored', () {
    final next = resolve([
      done(push, daysAgo: 3),
      done(pull, daysAgo: 1, finished: false),
      done(legs, daysAgo: 0.5, deleted: true),
    ])!;
    expect(next.routine, pull, reason: 'Push was the last one finished');
    expect(next.lastDone, isNull);
  });

  test('no routine has exercises: the first one, with an "add exercises" CTA', () {
    final next = resolve([done(pull, daysAgo: 1)], withExercises: {})!;
    expect(next.routine, push);
    expect(next.needsExercises, isTrue);
  });

  test('lastDoneByRoutine keeps the newest finished workout per routine', () {
    final last = NextWorkout.lastDoneByRoutine([
      done(push, daysAgo: 1),
      done(push, daysAgo: 8),
      done(pull, daysAgo: 0.2, finished: false),
      done(null, daysAgo: 0.1),
    ]);
    expect(last, {'push': now.subtract(const Duration(days: 1))});
  });
}
