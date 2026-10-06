import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/session_clock.dart';
import 'package:workout_tracker/state/active_session_controller.dart';

import '../support/harness.dart' show FakeClock, FlakySessionRepository;

/// Honest duration (roadmap P3 item 6): pauses and long time away are left
/// out, and a workout finished the morning after is as long as it was.
void main() {
  final start = DateTime(2026, 1, 5, 18);
  DateTime at(int minutes) => start.add(Duration(minutes: minutes));

  group('SessionClock', () {
    test('active time is now − start − paused time − the open pause', () {
      final c = SessionClock(start: start);
      expect(c.activeSeconds(at(10)), 600);
      expect(c.pause(at(10)), isTrue);
      expect(c.pause(at(11)), isFalse, reason: 'already paused');
      expect(c.activeSeconds(at(25)), 600, reason: 'the clock stops while paused');
      expect(c.pausedSecondsAt(at(25)), 900);
      expect(c.resume(at(25)), isTrue);
      expect(c.resume(at(26)), isFalse);
      expect(c.pausedSeconds, 900);
      expect(c.activeSeconds(at(40)), 25 * 60, reason: 'a pause is excluded');
      expect(c.lastActiveAt, at(25), reason: 'resuming is activity');
    });

    test('resuming after 14 h away excludes the gap; a short gap stays', () {
      final c = SessionClock(start: start)..touch(at(60));
      expect(c.excludeAway(at(60 + 29)), Duration.zero, reason: 'under 30 minutes is a long rest');
      expect(c.activeSeconds(at(89)), 89 * 60);
      final back = at(60 + 14 * 60);
      expect(c.excludeAway(back), const Duration(hours: 14));
      expect(c.activeSeconds(back), 3600);
      expect(c.lastActiveAt, back);
      expect(c.excludeAway(back.add(const Duration(minutes: 1))), Duration.zero, reason: 'only once');
    });

    test('while paused there is no away gap: the pause already leaves it out', () {
      final c = SessionClock(start: start)
        ..touch(at(30))
        ..pause(at(30));
      final back = at(30 + 14 * 60);
      expect(c.awayGap(back), Duration.zero);
      expect(c.excludeAway(back), Duration.zero);
      expect(c.activeSeconds(back), 1800);
    });

    test('finishing while paused closes the pause, so it stays excluded', () {
      final c = SessionClock(start: start)..pause(at(50));
      expect(c.finish(at(70)), 50 * 60);
      expect(c.isPaused, isFalse);
      expect(c.pausedSeconds, 20 * 60);
    });

    test('a clock moved back never gives a negative time', () {
      final c = SessionClock(start: start)..pause(at(10));
      expect(c.activeSeconds(at(-5)), 0);
      expect(c.openPauseSeconds(at(5)), 0);
      expect(c.excludeAway(at(-60)), Duration.zero);
      c.touch(at(-60));
      expect(c.lastActiveAt, start, reason: 'touch never moves back');
    });

    test('moving the start later leaves out the pause before it; moving it earlier keeps every pause', () {
      // Opened at 0, paused 20 minutes waiting, then the start is set to 25
      // (when the lifter began).
      final c = SessionClock(start: start)
        ..pause(at(0))
        ..resume(at(20));
      c.moveStart(at(25));
      expect(c.pausedSeconds, 0, reason: 'the 20 minutes fell before the new start');
      expect(c.activeSeconds(at(30)), 5 * 60, reason: 'not stuck at 0 until the pause is used up');
      expect(c.lastActiveAt, at(25));

      final longer = SessionClock(start: start)
        ..pause(at(10))
        ..resume(at(40));
      longer.moveStart(at(20));
      expect(longer.pausedSeconds, 10 * 60, reason: 'only the 20 minutes before the new start go');
      longer.moveStart(at(-15));
      expect(longer.pausedSeconds, 10 * 60, reason: 'earlier: every pause still counts');
      expect(longer.activeSeconds(at(60)), 75 * 60 - 10 * 60);
    });

    test('a stored workout carries on: paused, with its paused time and last activity', () {
      final stored = WorkoutSession(
        id: 's',
        date: start,
        durationSeconds: 0,
        pausedAt: at(40),
        pausedSeconds: 120,
        lastActiveAt: at(40),
      );
      final c = SessionClock.of(stored);
      expect(c.isPaused, isTrue);
      expect(c.activeSeconds(at(100)), 40 * 60 - 120);
      expect(SessionClock(start: start).lastActiveAt, start, reason: 'a new workout is active from its start');
    });
  });

  group('the workout', () {
    late DatabaseHelper helper;
    late FlakySessionRepository repo;
    late Map<String, Exercise> library;
    late FakeClock time;
    final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));
    const squat = RoutineExercise(
      id: 'i1',
      routineId: 'r1',
      exerciseId: 'seed-back-squat',
      targetSets: 3,
      targetReps: 5,
      targetWeight: 100,
      orderInRoutine: 0,
      restSeconds: 120,
    );

    setUp(() async {
      sqfliteFfiInit();
      helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      repo = FlakySessionRepository(helper.db);
      library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
      await helper.db.insert('routines', routine.toMap());
      time = FakeClock(start);
    });
    tearDown(() => helper.close());

    Future<T> onClock<T>(Future<T> Function() body) => time.run(body);

    Future<ActiveSessionController> begin() => onClock(() => ActiveSessionController.start(
          repo: repo,
          routine: routine,
          items: const [squat],
          library: library,
        ));

    Future<void> log(ActiveSessionController c) => onClock(() async {
          final outcome = c.logNext(c.exercises.single)!;
          expect(await outcome.saved, isNull);
        });

    Future<WorkoutSession> stored(ActiveSessionController c) async =>
        (await repo.getSession(c.session.id))!;

    test('a pause is excluded from the saved duration, and survives in the database', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 10));
      await log(c);
      time.run(c.pause);
      expect(c.isPaused, isTrue);
      await c.idle;
      time.advance(const Duration(minutes: 15));
      expect(time.run(() => c.activeSeconds), 600, reason: 'the clock stopped');
      expect((await stored(c)).pausedAt, at(10), reason: 'saved at once, in case the app is killed');
      time.run(c.resumeFromPause);
      time.advance(const Duration(minutes: 20));
      await log(c);
      expect(await onClock(c.finish), isTrue);
      final s = await stored(c);
      expect(s.durationSeconds, 30 * 60, reason: '45 minutes, 15 of them paused');
      expect((s.pausedSeconds, s.pausedAt), (15 * 60, null));
    });

    test('resuming after 14 h excludes the gap: the 20-hour workout is gone', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 50));
      await log(c);
      time.advance(const Duration(minutes: 5));
      // The phone goes in the bag.
      time.run(c.touch);
      time.advance(const Duration(hours: 14));
      final gap = time.run(c.excludeTimeAway);
      expect(gap, const Duration(hours: 14));
      expect(time.run(c.excludeTimeAway), isNull, reason: 'only once');
      time.advance(const Duration(minutes: 1));
      expect(await onClock(c.finish), isTrue);
      final s = await stored(c);
      expect(s.durationSeconds, 56 * 60, reason: 'not 14 h 56 m');
      expect(s.pausedSeconds, 14 * 3600);
    });

    test('finishing while paused saves the active time and ends the pause', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 30));
      await log(c);
      time.run(c.pause);
      time.advance(const Duration(hours: 3));
      expect(await onClock(c.finish), isTrue);
      final s = await stored(c);
      expect(s.durationSeconds, 30 * 60);
      expect(s.pausedAt, isNull, reason: 'a finished workout is never paused');
      expect(s.pausedSeconds, 3 * 3600);
    });

    test('logging while paused resumes the workout', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 5));
      time.run(c.pause);
      time.advance(const Duration(minutes: 7));
      final outcome = time.run(() => c.logNext(c.exercises.single))!;
      expect(outcome.resumed, isTrue);
      expect(c.isPaused, isFalse);
      expect(await outcome.saved, isNull);
      await c.idle;
      expect(time.run(() => c.activeSeconds), 5 * 60);
      final next = time.run(() => c.logNext(c.exercises.single))!;
      expect(next.resumed, isFalse);
      await next.saved;
      await onClock(c.finish);
      final s = await stored(c);
      expect((s.pausedSeconds, s.pausedAt), (7 * 60, null));
    });

    test('a workout reopened later is still paused, and resuming adds the time', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 20));
      await log(c);
      time.run(c.pause);
      await c.idle;
      // The app is killed; the workout is reopened from Home 2 h later.
      time.advance(const Duration(hours: 2));
      final session = (await repo.getSession(c.session.id))!;
      final sets = await repo.getAllSets();
      final again = time.run(() => ActiveSessionController.resume(
            repo: repo,
            session: session,
            sets: sets,
            routine: routine,
            items: const [squat],
            library: library,
          ));
      expect(again.isPaused, isTrue);
      expect(time.run(again.excludeTimeAway), isNull, reason: 'the pause already leaves it out');
      expect(time.run(() => again.activeSeconds), 20 * 60);
      time.run(again.resumeFromPause);
      time.advance(const Duration(minutes: 10));
      await onClock(again.finish);
      expect((await stored(again)).durationSeconds, 30 * 60);
    });

    test('a touch writes only the local heartbeat; a later start must stay before the first set', () async {
      final c = await begin();
      time.advance(const Duration(minutes: 3));
      time.run(c.touch);
      await c.idle;
      expect((await stored(c)).lastActiveAt, at(3));
      expect((await stored(c)).pausedAt, isNull);

      expect(await onClock(() => c.changeStart(at(-15))), isNull);
      expect(c.startedAt, at(-15));
      expect((await stored(c)).date, at(-15));
      expect(time.run(() => c.activeSeconds), 18 * 60);
      await log(c);
      time.advance(const Duration(minutes: 10));
      expect(await onClock(() => c.changeStart(at(5))), 'The start can\'t be after your first set.');
      expect(await onClock(() => c.changeStart(at(60))), 'The start can\'t be in the future.');
      expect(await onClock(() => c.changeStart(at(-25 * 60))), 'The start must be within the last 24 hours.');
      expect(c.startedAt, at(-15));
      final sets = await repo.getAllSets();
      expect(sets.single.loggedAt, at(3), reason: 'moving the start never moves the sets');
    });

    test('a start moved past a pause saves the paused time that is left, or puts both back', () async {
      final c = await begin();
      time.run(c.pause);
      time.advance(const Duration(minutes: 20));
      time.run(c.resumeFromPause);
      time.advance(const Duration(minutes: 5));
      await c.idle;
      expect(await onClock(() => c.changeStart(at(20))), isNull);
      expect(time.run(() => c.activeSeconds), 5 * 60);
      final s = await stored(c);
      expect((s.date, s.pausedSeconds), (at(20), 0));

      repo.failUpdateStart = true;
      expect(await onClock(() => c.changeStart(at(15))), 'Couldn\'t change the start. Please try again.');
      expect((c.startedAt, time.run(() => c.activeSeconds)), (at(20), 5 * 60), reason: 'as the database has it');
      expect(c.session.pausedSeconds, 0);
    });
  });

  group('SessionRepository', () {
    late DatabaseHelper helper;
    late SessionRepository repo;

    setUp(() async {
      sqfliteFfiInit();
      helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      repo = SessionRepository(helper.db);
      await repo.insertSession(WorkoutSession(id: 's', date: start, durationSeconds: 0));
    });
    tearDown(() => helper.close());

    test('updateClock writes the whole pause state; last activity never moves back', () async {
      await repo.updateClock('s', pausedAt: at(10), pausedSeconds: 60, lastActiveAt: at(10));
      var s = (await repo.getSession('s'))!;
      expect((s.pausedAt, s.pausedSeconds, s.lastActiveAt), (at(10), 60, at(10)));
      await repo.updateClock('s', pausedAt: null, pausedSeconds: 300, lastActiveAt: at(5));
      s = (await repo.getSession('s'))!;
      expect((s.pausedAt, s.pausedSeconds, s.lastActiveAt), (null, 300, at(10)));
      await repo.updateClock('s', pausedAt: null, pausedSeconds: 300);
      expect((await repo.getSession('s'))!.lastActiveAt, at(10), reason: 'no activity given: unchanged');
      expect(() => repo.updateClock('s', pausedAt: null, pausedSeconds: -1), throwsArgumentError);
    });

    test('finishSession clears an open pause and saves the paused time', () async {
      await repo.updateClock('s', pausedAt: at(30), pausedSeconds: 0);
      await repo.finishSession('s', 1800, at(60), pausedSeconds: 1800);
      final s = (await repo.getSession('s'))!;
      expect((s.durationSeconds, s.pausedAt, s.pausedSeconds, s.finishedAt), (1800, null, 1800, at(60)));
      await repo.finishSession('s', 1700, at(61));
      expect((await repo.getSession('s'))!.pausedSeconds, 1800, reason: 'kept when not given');
      expect(await repo.getSession('missing'), isNull);
    });
  });
}
