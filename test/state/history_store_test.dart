import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart';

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
}
