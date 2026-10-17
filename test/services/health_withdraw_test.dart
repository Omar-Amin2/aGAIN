// A workout deleted in the app leaves the health app too, and comes back
// with it when the delete is undone or the workout restored (F272).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/health_exporter.dart';

import '../support/harness.dart';

void main() {
  group('HealthExport', () {
    late SharedPreferences prefs;
    late FakeHealthExporter exporter;
    late HealthExport health;
    final workout =
        HealthWorkout(id: 'w1', title: 'Legs', start: DateTime(2026, 10, 12, 18), end: DateTime(2026, 10, 12, 19));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      exporter = FakeHealthExporter();
      health = HealthExport(prefs, exporter);
      await health.setEnabled(true);
    });

    test('remove takes the copy out; restore puts back only what it took out', () async {
      await health.send(workout);
      expect(await health.remove('w1'), isTrue);
      expect(exporter.saved, isEmpty);
      expect(prefs.getStringList(HealthExport.withdrawnKey), ['w1']);
      expect(await health.restore(workout), isTrue);
      expect(exporter.saved.map((w) => w.id), ['w1']);
      expect(prefs.getStringList(HealthExport.withdrawnKey), isEmpty);

      // Never in Health (finished before the switch went on): nothing to
      // take out, and a restore sends nothing.
      final other = HealthWorkout(id: 'w2', title: '', start: workout.start, end: workout.end);
      expect(await health.remove('w2'), isFalse);
      expect(await health.restore(other), isFalse);
      expect(exporter.saved.map((w) => w.id), ['w1']);
    });

    test('a removal runs with the switch off too; a restore waits for it to be on', () async {
      await health.send(workout);
      await health.setEnabled(false);
      expect(await health.remove('w1'), isTrue, reason: "the lifter's own copy of a workout they deleted");
      expect(await health.restore(workout), isFalse);
      expect(exporter.saved, isEmpty);
    });

    test('a workout waiting to go, deleted meanwhile, goes once it is restored', () async {
      exporter.grants = false; // access off in the Health app: it waits
      expect(await health.send(workout), isFalse);
      exporter.grants = true;
      expect(await health.remove('w1'), isFalse, reason: 'no copy in Health to take out');
      // The next retry finds it in Recently deleted: it isn't sent, and isn't lost.
      final deleted = WorkoutSession(
          id: 'w1', date: workout.start, durationSeconds: 3600, finishedAt: workout.end, deletedAt: workout.end);
      await health.retry(const [], read: (_) async => deleted);
      expect(prefs.getStringList(HealthExport.pendingKey), isNull);
      expect(exporter.saved, isEmpty);
      expect(await health.restore(workout), isTrue);
      expect(exporter.saved.map((w) => w.id), ['w1']);
      expect(prefs.getStringList(HealthExport.sentKey), ['w1']);
      expect(prefs.getStringList(HealthExport.withdrawnKey), isEmpty);
      expect(await health.send(workout), isFalse, reason: 'sent: not twice');
    });

    test('restored with the switch off, a workout taken out counts as never sent: a later backfill offers it',
        () async {
      await health.send(workout);
      await health.setEnabled(false);
      expect(await health.remove('w1'), isTrue);
      expect(await health.restore(workout), isFalse);
      expect(prefs.getStringList(HealthExport.withdrawnKey), isEmpty);
      expect(prefs.getStringList(HealthExport.sentKey), isEmpty);
      await health.setEnabled(true);
      final session = WorkoutSession(id: 'w1', date: workout.start, durationSeconds: 3600, finishedAt: workout.end);
      expect(health.earlier([session]).map((s) => s.id), ['w1']);
    });

    test('a delete and its Undo straight after run one after the other', () async {
      await health.send(workout);
      final removing = health.remove('w1');
      final restoring = health.restore(workout);
      expect(await removing, isTrue);
      expect(await restoring, isTrue, reason: 'after the removal, not before it');
      expect(exporter.saved.map((w) => w.id), ['w1']);
    });

    test("a finish's send, a retry and a delete of one workout run one after the other: one copy, then none",
        () async {
      final slow = _SlowHealthExporter();
      final health = HealthExport(prefs, slow);
      final session = WorkoutSession(id: 'w1', date: workout.start, durationSeconds: 3600, finishedAt: workout.end);
      final gate = slow.gate = Completer<void>();
      final sending = health.send(workout);
      await Future<void>.delayed(Duration.zero);
      // Back in the app while the finish's save is on its way.
      final retrying = health.retry([session]);
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      expect(await sending, isTrue);
      await retrying;
      expect(slow.calls, ['w1'], reason: 'two saves at once would each find no copy and add one');

      // Deleted while its save is on its way: the removal waits for it.
      slow.gate = Completer<void>();
      final again = HealthWorkout(id: 'w2', title: 'Legs', start: workout.start, end: workout.end);
      final saving = health.send(again);
      await Future<void>.delayed(Duration.zero);
      final removing = health.remove('w2');
      slow.gate!.complete();
      await saving;
      expect(await removing, isTrue);
      expect(slow.saved.map((w) => w.id), ['w1']);
    });
  });

  testWidgets("History's delete takes the workout out of Health; Undo and Restore put it back", (tester) async {
    final exporter = FakeHealthExporter();
    final app = await pumpApp(tester, health: exporter, prefs: {HealthExport.enabledKey: true});
    final date = DateTime(2026, 9, 28, 18);
    await app.sessions.insertSession(WorkoutSession(id: 'w', date: date, durationSeconds: 1800));
    await app.sessions.insertSet(const SetEntry(
        id: 'w-1', sessionId: 'w', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1));
    await app.sessions.finishSession('w', 1800, date.add(const Duration(minutes: 30)));
    await app.history.load();
    final health = app.history.health!;
    await health.send(HealthWorkout.of(app.history.sessions.single, title: 'Legs'));

    await app.history.deleteSession('w');
    await tester.pump();
    expect(exporter.removed, ['w']);
    expect(exporter.saved, isEmpty);

    await app.history.restoreSession('w');
    await tester.pump();
    expect(exporter.saved.single.id, 'w');
    expect(exporter.saved.single.start, date);

    // Its only set deleted: the workout goes, from Health too; Undo brings
    // both back.
    final removed = await app.history.deleteSet(app.history.setsFor('w').single);
    await tester.pump();
    expect(exporter.saved, isEmpty);
    unawaited(app.history.restoreSet(removed));
    await tester.pump();
    await tester.pump();
    expect(exporter.saved.single.id, 'w');
  });
}

/// Saves only once [gate] opens, and counts each save asked for.
class _SlowHealthExporter extends FakeHealthExporter {
  final calls = <String>[];
  Completer<void>? gate;

  @override
  Future<bool> save(HealthWorkout workout) async {
    calls.add(workout.id);
    await gate?.future;
    return super.save(workout);
  }
}
