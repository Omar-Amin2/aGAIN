// "Log a past workout" (hevy-reference H19): a freeform workout started
// from an empty past day of History's calendar is done now, and moved to
// that day as it is finished (in the finish's own write, as History's
// "Change date" moves one): its start at the time of day it was started,
// its sets with it. The day is kept with the workout's tables, so a
// workout reopened after the app was closed still goes there. Typed in
// after the fact, it runs no rest between its sets and is saved as long as
// the lifter says it took.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/rest_resolver.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/session_layout_store.dart';

import '../support/harness.dart';

void main() {
  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late SessionLayoutStore layouts;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    layouts = SessionLayoutStore(await SharedPreferences.getInstance());
    helper = await openTestDatabase();
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
  });

  final now = DateTime(2026, 10, 11, 18, 30);
  final day = DateTime(2026, 10, 3);

  Future<ActiveSessionController> pastWorkout() async {
    final c = await ActiveSessionController.start(
        repo: repo, library: library, layouts: layouts, loggedFor: DateTime(2026, 10, 3, 14, 5));
    expect(c.loggedFor, day, reason: 'a date');
    expect(c.isFreeform, isTrue);
    final squat = c.addExercise(library['seed-back-squat']!);
    c.updateDraft(squat, reps: 5, weight: 100);
    expect(await c.logNext(squat)!.saved, isNull);
    return c;
  }

  test('finished, it is saved on its day at the time it was started, its sets with it', () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await pastWorkout();
      clock.advance(const Duration(minutes: 40));
      expect(await c.finish(), isTrue);
      final s = (await repo.getSession(c.session.id))!;
      expect(s.date, DateTime(2026, 10, 3, 18, 30));
      expect(s.durationSeconds, 40 * 60);
      expect(s.finishedAt, DateTime(2026, 10, 3, 19, 10));
      expect((await repo.getAllSets()).single.loggedAt, DateTime(2026, 10, 3, 18, 30),
          reason: 'its sets moved with it: logged as it started');
    });
  });

  test('the day is kept with the tables: reopened after the app closed, it still goes there', () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await pastWorkout();
      await c.idle;
      expect(layouts.load(c.session.id)!.loggedFor, day);
      final back = ActiveSessionController.resume(
        repo: repo,
        session: (await repo.getSession(c.session.id))!,
        sets: await repo.getAllSets(),
        library: library,
        layout: layouts.load(c.session.id),
        layouts: layouts,
      );
      expect(back.loggedFor, day);
      expect(back.finalPlan.loggedFor, day);
      expect(await back.finish(), isTrue);
      expect((await repo.getSession(c.session.id))!.date.day, 3);
    });
  });

  test('if moving it fails nothing is saved: the workout stays open, and Finish again saves it on its day',
      () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await pastWorkout();
      repo.failTiming = true;
      await expectLater(c.finish(), throwsStateError);
      final open = (await repo.getSession(c.session.id))!;
      expect(open.isFinished, isFalse, reason: 'not finished today: one write, the move with it');
      expect(open.date, now, reason: 'still where it was started');
      expect((await repo.getAllSets()).single.loggedAt, now);
      repo.failTiming = false;
      expect(await c.finish(), isTrue);
      expect((await repo.getSession(c.session.id))!.date, DateTime(2026, 10, 3, 18, 30));
    });
  });

  test('typed in after the fact: no rest runs after its sets, and it is saved as long as the lifter says',
      () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await ActiveSessionController.start(
          repo: repo, library: library, layouts: layouts, loggedFor: DateTime(2026, 10, 3));
      final squat = c.addExercise(library['seed-back-squat']!);
      c.setRest(squat, 120);
      c.updateDraft(squat, reps: 5, weight: 100);
      for (var i = 0; i < 3; i++) {
        final out = c.logNext(squat)!;
        expect(out.decision!.startsTimer, isFalse);
        expect(out.decision!.source, RestSource.timersOff);
        expect(await out.saved, isNull);
      }
      // Three sets of 40 s and two 2:00 rests between them: 6 min, about 5.
      expect(c.estimatedLength, const Duration(minutes: 5));
      clock.advance(const Duration(minutes: 2));
      expect(await c.finish(lengthSeconds: 50 * 60), isTrue);
      final s = (await repo.getSession(c.session.id))!;
      expect(s.durationSeconds, 50 * 60, reason: 'not the 2 minutes spent typing it in');
      expect(s.date, DateTime(2026, 10, 3, 18, 30));
      expect(s.finishedAt, DateTime(2026, 10, 3, 19, 20));
    });
  });

  test('the time it started, as the lifter says, is its time of day on its day (F59)', () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await ActiveSessionController.start(
          repo: repo, library: library, layouts: layouts, loggedFor: DateTime(2026, 10, 3));
      final squat = c.addExercise(library['seed-back-squat']!);
      expect(await c.logNext(squat)!.saved, isNull);
      expect(await c.finish(lengthSeconds: 50 * 60, startTime: (hour: 7, minute: 15)), isTrue);
      final s = (await repo.getSession(c.session.id))!;
      expect(s.date, DateTime(2026, 10, 3, 7, 15), reason: 'not 18:30, when it was typed in');
      expect(s.finishedAt, DateTime(2026, 10, 3, 8, 5));
      expect((await repo.getSetsForSession(c.session.id)).single.loggedAt!.day, 3, reason: 'its set moves with it');
    });
  });

  test('a workout done now keeps its rest and its own length', () async {
    final clock = FakeClock(now);
    await clock.run(() async {
      final c = await ActiveSessionController.start(repo: repo, library: library, layouts: layouts);
      final squat = c.addExercise(library['seed-back-squat']!);
      final out = c.logNext(squat)!;
      expect(out.decision!.startsTimer, isTrue);
      expect(await out.saved, isNull);
      clock.advance(const Duration(minutes: 10));
      expect(await c.finish(lengthSeconds: 3600), isTrue);
      expect((await repo.getSession(c.session.id))!.durationSeconds, 10 * 60,
          reason: 'its length is the time it took');
    });
  });

  test('a workout done now has no day, and its tables say none', () async {
    final c = await ActiveSessionController.start(repo: repo, library: library, layouts: layouts);
    expect(c.loggedFor, isNull);
    expect(c.finalPlan.toJson().containsKey('for'), isFalse);
    expect(SessionPlan.fromJson({'v': 1, 'exercises': [], 'for': '2026-2-30'})!.loggedFor, isNull,
        reason: 'a day that doesn\'t exist is none');
    expect(SessionPlan.fromJson({'v': 1, 'exercises': [], 'for': '2026-10-3'})!.loggedFor, day);
  });
}
