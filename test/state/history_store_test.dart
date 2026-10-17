import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart';

/// Counts the reads [HistoryStore.load] makes, to show the incremental
/// updates never make them.
class _CountingRepository extends SessionRepository {
  _CountingRepository(super.db);

  int fullReads = 0;
  int sessionReads = 0;

  @override
  Future<List<WorkoutSession>> getSessions() {
    fullReads++;
    return super.getSessions();
  }

  @override
  Future<List<SetEntry>> getAllSets() {
    fullReads++;
    return super.getAllSets();
  }

  @override
  Future<List<SetEntry>> getSetsForSession(String sessionId) {
    sessionReads++;
    return super.getSetsForSession(sessionId);
  }
}

void main() {
  test('an interrupted workout does not count toward a 1RM goal', () async {
    final db = await openTestDatabase();
    final repo = SessionRepository(db.db);
    final finished = WorkoutSession(
        id: 'done', date: DateTime(2026, 9, 1, 18), durationSeconds: 3600,
        finishedAt: DateTime(2026, 9, 1, 19));
    final interrupted = WorkoutSession(
        id: 'open', date: DateTime(2026, 9, 3, 18), durationSeconds: 0);
    await repo.insertSession(finished);
    await repo.insertSession(interrupted);
    await repo.insertSet(const SetEntry(
        id: 'a', sessionId: 'done', exerciseId: 'seed-bench-press',
        actualReps: 5, actualWeight: 80, setNumber: 1));
    await repo.insertSet(const SetEntry(
        id: 'b', sessionId: 'open', exerciseId: 'seed-bench-press',
        actualReps: 1, actualWeight: 120, setNumber: 1));

    final history = HistoryStore(repo);
    await history.load();
    expect(history.sessions.map((s) => s.id), ['done']);
    expect(history.inProgress.map((s) => s.id), ['open']);
    expect(history.setsBySession.keys, containsAll(['done', 'open']),
        reason: 'resume reads the interrupted sets from here');

    final progress = StatsService.goalProgress(
      goal: const Goal(
          id: 'g', type: GoalType.targetOneRepMax, targetValue: 100,
          targetExerciseId: 'seed-bench-press'),
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      now: DateTime(2026, 9, 4),
    );
    expect(progress.current, closeTo(80 * (1 + 5 / 30), 0.01));
    expect(progress.achieved, isFalse);
  });

  group('incremental updates (roadmap P3 item 9)', () {
    late DatabaseHelper db;
    late _CountingRepository repo;
    late HistoryStore history;

    WorkoutSession finished(String id, int day) => WorkoutSession(
        id: id,
        date: DateTime(2026, 9, day, 18),
        durationSeconds: 3600,
        finishedAt: DateTime(2026, 9, day, 19));

    SetEntry set(String id, String session, int number, {double kg = 100}) => SetEntry(
        id: id, sessionId: session, exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: kg,
        setNumber: number);

    setUp(() async {
      db = await openTestDatabase();
      repo = _CountingRepository(db.db);
      for (final (id, day) in [('a', 1), ('c', 3)]) {
        await repo.insertSession(finished(id, day));
        await repo.insertSet(set('$id-1', id, 1));
        await repo.insertSet(set('$id-2', id, 2));
      }
      history = HistoryStore(repo);
      await history.load();
      repo.fullReads = 0;
    });

    test('a finished workout is read back alone and lands in date order', () async {
      final open = WorkoutSession(id: 'b', date: DateTime(2026, 9, 2, 18), durationSeconds: 0);
      await repo.insertSession(open);
      await repo.insertSet(set('b-1', 'b', 1));
      await history.applyFinished('b');
      expect(history.inProgress.map((s) => s.id), ['b']);
      expect(history.sessions.map((s) => s.id), ['c', 'a']);

      final before = history.sessions;
      final setsBefore = history.setsBySession;
      await repo.finishSession('b', 1800, DateTime(2026, 9, 2, 19));
      await history.applyFinished('b');
      expect(history.inProgress, isEmpty);
      expect(history.sessions.map((s) => s.id), ['c', 'b', 'a']);
      expect(history.setsFor('b').single.id, 'b-1');
      expect(repo.fullReads, 0, reason: 'never the whole history');
      expect(repo.sessionReads, 2);
      expect(before.map((s) => s.id), ['c', 'a'], reason: 'lists handed out are never changed');
      expect(setsBefore.containsKey('b'), isTrue);
      expect(identical(setsBefore, history.setsBySession), isFalse);
    });

    test('a workout with no sets left, or gone, is taken out', () async {
      await repo.deleteSets(['c-1', 'c-2'], const []);
      await history.applyFinished('c');
      expect(history.sessions.map((s) => s.id), ['a']);
      expect(history.setsFor('c'), isEmpty);

      history.applyDelete('a');
      expect(history.sessions, isEmpty);
      expect(history.setsBySession, isEmpty);
    });

    test("History's edits change what was edited, without reloading", () async {
      var notified = 0;
      history.addListener(() => notified++);

      await history.updateSet(set('a-2', 'a', 2, kg: 105));
      expect(history.setsFor('a').map((s) => s.actualWeight), [100, 105]);

      await history.deleteSet(history.setsFor('a').first);
      expect(history.setsFor('a').map((s) => (s.id, s.setNumber)), [('a-2', 1)]);

      // Its last set moves the workout to Recently deleted (main's P6),
      // that set included, so a restore brings it back whole.
      await history.deleteSet(history.setsFor('a').single);
      expect(history.sessions.map((s) => s.id), ['c'], reason: 'its last set deletes the workout');
      expect(history.recentlyDeleted.map((s) => s.id), ['a']);
      expect(history.setsFor('a').single.id, 'a-2');
      expect((await repo.getSession('a'))!.isDeleted, isTrue);

      await history.deleteSession('c');
      expect(history.sessions, isEmpty);
      expect(history.recentlyDeleted.map((s) => s.id), ['c', 'a'], reason: 'most recently deleted first');

      await history.restoreSession('a');
      expect(history.sessions.map((s) => s.id), ['a']);
      expect(history.recentlyDeleted.map((s) => s.id), ['c']);

      await history.deleteForever('c');
      expect(history.recentlyDeleted, isEmpty);
      expect(history.setsFor('c'), isEmpty);
      expect(repo.fullReads, 0);
      expect(notified, 6);

      // What load would find now agrees.
      final fresh = HistoryStore(repo);
      await fresh.load();
      expect(fresh.sessions.map((s) => s.id), ['a']);
      expect(fresh.recentlyDeleted, isEmpty);
      expect(fresh.setsFor('a').map((s) => s.id), history.setsFor('a').map((s) => s.id));
    });

    test('a set added to a finished workout, and a renamed one, go in without reloading (F51, F54)', () async {
      await history.addSets([set('a-3', 'a', 3, kg: 90)]);
      expect(history.setsFor('a').map((s) => (s.id, s.setNumber, s.actualWeight)),
          [('a-1', 1, 100), ('a-2', 2, 100), ('a-3', 3, 90)]);
      expect((await repo.getSetsForSession('a')), hasLength(3));

      await history.updateName('a', '  Heavy day ');
      expect(history.sessionById('a')!.name, 'Heavy day');
      expect((await repo.getSession('a'))!.name, 'Heavy day');
      await history.updateName('a', ' ');
      expect(history.sessionById('a')!.name, isNull);
      expect(repo.fullReads, 0);
    });

    test('a deleted set comes back with Undo (UX round 1): the same entries, the later ones renumbered back',
        () async {
      await repo.insertSet(set('a-3', 'a', 3));
      await history.applyFinished('a');
      final before = [for (final s in await repo.getAllSets()) s.toMap()];

      final removed = await history.deleteSet(history.setsFor('a').first);
      expect(removed.workout, isFalse);
      expect(history.setsFor('a').map((s) => (s.id, s.setNumber)), [('a-2', 1), ('a-3', 2)]);
      await history.restoreSet(removed);
      expect(history.setsFor('a').map((s) => (s.id, s.setNumber)), [('a-1', 1), ('a-2', 2), ('a-3', 3)]);
      expect([for (final s in await repo.getAllSets()) s.toMap()], unorderedEquals(before));
      await history.restoreSet(removed);
      expect(history.setsFor('a'), hasLength(3), reason: 'a second Undo changes nothing');

      // A workout's last set: the workout goes to Recently deleted and Undo
      // brings it back from there.
      for (final id in ['a-2', 'a-3']) {
        await history.deleteSet(history.setsFor('a').firstWhere((s) => s.id == id));
      }
      final last = await history.deleteSet(history.setsFor('a').single);
      expect(last.workout, isTrue);
      expect(history.recentlyDeleted.map((s) => s.id), ['a']);
      await history.restoreSet(last);
      expect(history.recentlyDeleted, isEmpty);
      expect(history.setsFor('a').single.id, 'a-1');
    });

    test('Change date reads back one workout, not the history', () async {
      await history.updateTiming('a', start: DateTime(2026, 9, 4, 18));
      expect(history.sessions.map((s) => s.id), ['a', 'c'], reason: 'moved after c, in date order');
      expect(history.setsFor('a'), hasLength(2));
      expect(repo.fullReads, 0);
    });

    test('linking a workout to a routine changes its row in place', () async {
      // A routine to point at (the column references routines).
      await db.db.insert('routines', {'id': 'legs', 'name': 'Legs', 'created_at': 0});
      await history.linkRoutine('a', 'legs', name: 'Legs');
      final a = history.sessions.firstWhere((s) => s.id == 'a');
      expect((a.routineId, a.name), ('legs', 'Legs'));
      expect((await repo.getSession('a'))!.routineId, 'legs');
      expect(repo.fullReads, 0);
    });
  });

  test("reread: a routine's delete or Undo reads its workouts back one by one, or all past "
      'the limit', () async {
    final db = await openTestDatabase();
    final repo = _CountingRepository(db.db);
    await db.db.insert('routines', {'id': 'r', 'name': 'Push', 'created_at': 0, 'position': 0});
    for (var i = 0; i < HistoryStore.rereadLimit + 1; i++) {
      await repo.insertSession(WorkoutSession(
          id: 'w$i', date: DateTime(2026, 9, 1 + i % 28, 18), durationSeconds: 3600,
          finishedAt: DateTime(2026, 9, 1 + i % 28, 19), routineId: 'r'));
      await repo.insertSet(SetEntry(
          id: 's$i', sessionId: 'w$i', exerciseId: 'seed-bench-press',
          actualReps: 5, actualWeight: 80, setNumber: 1));
    }
    final history = HistoryStore(repo);
    await history.load();
    expect(repo.fullReads, 2);

    await db.db.update('workout_sessions', {'routine_id': null}, where: "id IN ('w0', 'w1')");
    await history.reread(['w0', 'w1', 'w1']);
    expect(repo.fullReads, 2, reason: 'one by one');
    expect(repo.sessionReads, 2);
    final byId = {for (final s in history.sessions) s.id: s};
    expect(byId['w0']!.routineId, isNull);
    expect(byId['w1']!.routineId, isNull);
    expect(byId['w2']!.routineId, 'r');

    await db.db.update('workout_sessions', {'routine_id': null});
    await history.reread([for (var i = 0; i <= HistoryStore.rereadLimit; i++) 'w$i']);
    expect(repo.fullReads, 4, reason: 'the whole history once');
    expect(history.sessions.every((s) => s.routineId == null), isTrue);
    expect(history.sessions, hasLength(HistoryStore.rereadLimit + 1));
  });
}
