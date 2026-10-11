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

  group('program rotation (roadmap §4.9)', () {
    // A running program's days, listed out of day order on purpose, plus
    // the lifter's own Push / Pull / Legs.
    final a = Routine(id: 'a', name: 'Full Body A', createdAt: DateTime(2026), programId: 'p', programDay: 0);
    final b = Routine(id: 'b', name: 'Full Body B', createdAt: DateTime(2026), programId: 'p', programDay: 1);
    final c = Routine(id: 'c', name: 'Full Body C', createdAt: DateTime(2026), programId: 'p', programDay: 2);
    final all = [c, a, b, ...ppl];

    NextWorkout? inProgram(List<WorkoutSession> sessions,
            {List<Routine>? routines, Set<String>? withExercises}) =>
        NextWorkout.resolve(
          routines: routines ?? all,
          withExercises: withExercises ?? {for (final r in routines ?? all) r.id},
          sessions: sessions,
          now: now,
          activeProgramId: 'p',
        );

    test('nothing done yet: day 0, whatever the list order', () {
      expect(inProgram([])!.routine, a);
    });

    test('after a day comes the next by program_day, cyclic', () {
      expect(inProgram([done(a, daysAgo: 2)])!.routine, b);
      expect(inProgram([done(a, daysAgo: 4), done(b, daysAgo: 2)])!.routine, c);
      expect(inProgram([done(a, daysAgo: 6), done(b, daysAgo: 4), done(c, daysAgo: 2)])!.routine, a,
          reason: 'wraps round to day 0');
    });

    test('a day done in the last 20 h does not hold the rotation back', () {
      expect(inProgram([done(a, daysAgo: 0.2)])!.routine, b);
    });

    test("the lifter's own workouts and freeform ones don't move it", () {
      final next = inProgram([done(a, daysAgo: 3), done(push, daysAgo: 1), done(null, daysAgo: 0.5)])!;
      expect(next.routine, b);
      expect(next.lastDone, isNull);
    });

    test('a deleted day is skipped: it is no longer in the list', () {
      final withoutB = [c, a, ...ppl];
      expect(inProgram([done(a, daysAgo: 2)], routines: withoutB)!.routine, c);
      // A workout of the deleted day no longer names it (routine_id NULL).
      expect(inProgram([done(c, daysAgo: 5), done(null, daysAgo: 1)], routines: withoutB)!.routine, a);
    });

    test('a day with no exercises is passed over, and the last one done can come round again',
        () {
      expect(inProgram([done(a, daysAgo: 2)], withExercises: {'a', 'c', 'push'})!.routine, c);
      expect(inProgram([done(a, daysAgo: 2)], withExercises: {'a', 'push'})!.routine, a,
          reason: 'the only day left with exercises');
    });

    test("with no day that has exercises, the lifter's own rotation applies", () {
      final next = inProgram([done(push, daysAgo: 1)], withExercises: {'push', 'pull', 'legs'})!;
      expect(next.routine, pull);
    });

    test("once it ends, the lifter's own routines come back, wherever its days are", () {
      NextWorkout? ended(List<WorkoutSession> sessions, {List<Routine>? routines}) =>
          NextWorkout.resolve(
            routines: routines ?? [b, a, c, ...ppl],
            withExercises: {for (final r in all) r.id},
            sessions: sessions,
            now: now,
          );
      expect(ended([done(a, daysAgo: 2)])!.routine, push,
          reason: "the ended day was last; Push hasn't been done");
      expect(ended([done(pull, daysAgo: 9), done(legs, daysAgo: 8), done(push, daysAgo: 7), done(a, daysAgo: 2)])!
              .routine,
          pull,
          reason: 'the own routine done longest ago, as the rotation would have it');
      expect(ended([done(a, daysAgo: 3), done(push, daysAgo: 2)])!.routine, pull,
          reason: 'after an own routine, the next own one');
      expect(ended([done(a, daysAgo: 3), done(push, daysAgo: 2)], routines: [...ppl, b, a, c])!.routine,
          pull,
          reason: 'its days after the own ones change nothing');
      expect(
          NextWorkout.resolve(
            routines: [b, a, c, ...ppl],
            withExercises: {'a', 'b', 'c'},
            sessions: [done(a, daysAgo: 2)],
            now: now,
          )!.routine,
          c,
          reason: "no own routine to start: its days rotate in the list's order (C follows A)");
    });

    test('only workouts finished since the program started count (UX round 1 verification, option a)', () {
      // Its days were the lifter's routines, done before it started: day 0
      // first, in the order set, whatever was done last before.
      final started = now.subtract(const Duration(days: 1));
      NextWorkout? since(List<WorkoutSession> sessions) => NextWorkout.resolve(
            routines: all,
            withExercises: {for (final r in all) r.id},
            sessions: sessions,
            now: now,
            activeProgramId: 'p',
            programStartedAt: started,
          );
      expect(since([done(a, daysAgo: 4), done(b, daysAgo: 2)])!.routine, a,
          reason: 'both before the start');
      expect(inProgram([done(a, daysAgo: 4), done(b, daysAgo: 2)])!.routine, c,
          reason: 'without a start, everything counts');
      expect(since([done(b, daysAgo: 2), done(a, daysAgo: 0.5)])!.routine, b, reason: 'A after the start');
      // Started before the program, finished after it: done in it.
      final across = WorkoutSession(
        id: 'across',
        date: started.subtract(const Duration(minutes: 30)),
        durationSeconds: 3600,
        routineId: 'b',
        finishedAt: started.add(const Duration(minutes: 30)),
      );
      expect(since([done(a, daysAgo: 3), across])!.routine, c);
      expect(
          NextWorkout.programDay(
              days: [a, b, c], withExercises: {'a', 'b', 'c'}, sessions: [done(a, daysAgo: 2)], since: started),
          a);
    });

    test('programDay alone', () {
      expect(
          NextWorkout.programDay(days: [b, a], withExercises: {'a', 'b'}, sessions: [done(b, daysAgo: 1)]),
          a);
      expect(NextWorkout.programDay(days: [a, b], withExercises: const {}, sessions: const []), isNull);
      expect(NextWorkout.programDay(days: const [], withExercises: const {}, sessions: const []), isNull);
    });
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
