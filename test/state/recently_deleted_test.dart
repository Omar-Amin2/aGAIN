import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart';

void main() {
  late SessionRepository repo;
  late HistoryStore history;

  final monday = DateTime(2026, 9, 28, 18);

  setUp(() async {
    final db = await openTestDatabase();
    repo = SessionRepository(db.db);
    history = HistoryStore(repo);
  });

  Future<void> workout(String id, DateTime date, {double kg = 100, int sets = 1,
      bool finished = true}) async {
    await repo.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 0));
    for (var n = 1; n <= sets; n++) {
      await repo.insertSet(SetEntry(
          id: '$id-$n', sessionId: id, exerciseId: 'seed-bench-press', actualReps: 5,
          actualWeight: kg, setNumber: n, loggedAt: date.add(Duration(minutes: n))));
    }
    if (finished) await repo.finishSession(id, 3600, date.add(const Duration(hours: 1)));
  }

  test('a deleted workout leaves History, the sets and every stat, and restore brings it back',
      () async {
    await workout('old', monday.subtract(const Duration(days: 7)));
    await workout('heavy', monday, kg: 140);
    await history.load();

    await history.deleteSession('heavy');
    expect(history.sessions.map((s) => s.id), ['old']);
    expect(history.recentlyDeleted.map((s) => s.id), ['heavy']);
    expect(history.recentlyDeleted.single.deletedAt, isNotNull);
    expect(history.allSets.map((s) => s.sessionId).toSet(), {'old'});
    expect(history.setsFor('heavy'), hasLength(1), reason: 'kept for Restore');

    final now = monday.add(const Duration(days: 2));
    final weekly = StatsService.weeklyVolume(
        sessions: history.sessions, setsBySession: history.setsBySession, now: now, weeks: 2);
    expect(weekly.map((w) => w.volume), [500, 0]);
    final prs = StatsService.personalRecords(
        sessions: history.sessions, setsBySession: history.setsBySession);
    expect(prs.records.single.heaviestWeight, 100);
    final weeklyGoal = StatsService.goalProgress(
        goal: const Goal(id: 'g', type: GoalType.weeklySessionCount, targetValue: 3),
        sessions: history.sessions,
        setsBySession: history.setsBySession,
        now: now);
    expect(weeklyGoal.current, 0);

    await history.restoreSession('heavy');
    expect(history.sessions.map((s) => s.id), ['heavy', 'old']);
    expect(history.recentlyDeleted, isEmpty);
    expect(history.sessions.first.deletedAt, isNull);
    expect(history.allSets, hasLength(2));
  });

  test('Stats ignores workouts in Recently deleted even when they are passed in', () {
    final kept = WorkoutSession(id: 'k', date: monday, durationSeconds: 60);
    final binned = WorkoutSession(
        id: 'b', date: monday.add(const Duration(hours: 1)), durationSeconds: 60,
        deletedAt: monday.add(const Duration(days: 1)));
    SetEntry s(String session, double kg) => SetEntry(
        id: session, sessionId: session, exerciseId: 'x', actualReps: 1, actualWeight: kg,
        setNumber: 1);
    final sets = {'k': [s('k', 100)], 'b': [s('b', 200)]};
    final all = [kept, binned];
    final now = monday.add(const Duration(days: 1));

    expect(StatsService.weeklyVolume(sessions: all, setsBySession: sets, now: now, weeks: 1)
        .single.volume, 100);
    expect(StatsService.personalRecords(sessions: all, setsBySession: sets).records.single
        .heaviestWeight, 100);
    expect(StatsService.oneRepMaxProgression(exerciseId: 'x', sessions: all, setsBySession: sets)
        .map((p) => p.value), [100]);
    expect(StatsService.sessionsInWeekOf(all, now), 1);
    final oneRm = StatsService.goalProgress(
        goal: const Goal(id: 'g', type: GoalType.targetOneRepMax, targetValue: 150,
            targetExerciseId: 'x'),
        sessions: all, setsBySession: sets, now: now);
    expect(oneRm.current, 100);
  });

  test("Home's Discard deletes an unfinished workout for good", () async {
    await workout('open', monday, finished: false);
    await history.load();
    expect(history.inProgress.map((s) => s.id), ['open']);
    await history.deleteSession('open');
    expect(history.inProgress, isEmpty);
    expect(history.recentlyDeleted, isEmpty);
    expect(await repo.getAllSets(), isEmpty);
  });

  test("deleting a workout's last set moves the workout, with that set, to Recently deleted",
      () async {
    await workout('w', monday, sets: 2);
    await history.load();
    await history.deleteSet(history.setsFor('w').last);
    expect(history.setsFor('w').map((s) => s.setNumber), [1], reason: 'an ordinary delete');

    await history.deleteSet(history.setsFor('w').single);
    expect(history.sessions, isEmpty);
    expect(history.recentlyDeleted.map((s) => s.id), ['w']);
    await history.restoreSession('w');
    expect(history.setsFor('w').map((s) => s.id), ['w-1'], reason: 'restored as it was');
  });

  test('Delete now removes a workout from Recently deleted with its sets', () async {
    await workout('w', monday);
    await history.load();
    await history.deleteForever('w');
    expect(await repo.getAllSets(), hasLength(1), reason: 'only from Recently deleted');
    await history.deleteSession('w');
    await history.deleteForever('w');
    expect(history.recentlyDeleted, isEmpty);
    expect(await repo.getDeletedSessions(), isEmpty);
    expect(await repo.getAllSets(), isEmpty);
  });

  test('the startup purge removes workouts 30 days after they were deleted', () async {
    final deletedAt = DateTime(2026, 9, 1, 12);
    await workout('a', DateTime(2026, 8, 30, 18));
    await workout('b', DateTime(2026, 8, 31, 18));
    await withClock(Clock.fixed(deletedAt), () => repo.softDeleteSession('a'));
    await repo.softDeleteSession('b', at: deletedAt.add(const Duration(days: 1)));
    await workout('kept', DateTime(2026, 9, 1, 18));

    final almost = deletedAt.add(SessionRepository.deletedRetention - const Duration(minutes: 1));
    expect(await withClock(Clock.fixed(almost), repo.purgeDeleted), 0);
    expect(await withClock(Clock.fixed(deletedAt.add(const Duration(days: 30))), repo.purgeDeleted),
        1);
    expect((await repo.getDeletedSessions()).map((s) => s.id), ['b']);
    expect((await repo.getAllSets()).map((s) => s.sessionId).toSet(), {'b', 'kept'},
        reason: "the purged workout's sets went with it");
    expect(await repo.purgeDeleted(now: deletedAt.add(const Duration(days: 31))), 1);
    expect((await repo.getSessions()).map((s) => s.id), ['kept'], reason: 'never a live one');
  });

  test('a second delete keeps the first deletion time', () async {
    await workout('w', monday);
    final first = monday.add(const Duration(days: 1));
    await repo.softDeleteSession('w', at: first);
    await repo.softDeleteSession('w', at: first.add(const Duration(days: 5)));
    expect((await repo.getDeletedSessions()).single.deletedAt, first);
  });

  test('prefill ("last time") never reads a deleted workout', () async {
    await workout('old', monday.subtract(const Duration(days: 3)), kg: 90);
    await workout('new', monday, kg: 110);
    await repo.softDeleteSession('new');
    final recent = await repo.recentSetsFor({'seed-bench-press'});
    expect(recent['seed-bench-press']!.map((s) => s.actualWeight), [90]);
  });
}
