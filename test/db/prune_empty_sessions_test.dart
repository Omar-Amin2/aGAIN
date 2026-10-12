import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';

/// `pruneEmptySessions` at launch (money.md §3.4): a prune is a delete, and
/// with backup on a delete reaches the account, so it removes only empty
/// workouts no other phone (and no unfinished download) can still fill.
void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late SessionRepository repo;
  final now = DateTime(2026, 10, 10, 18);
  final old = now.subtract(const Duration(hours: 2));
  const me = 'install-me';

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfiNoIsolate, path: inMemoryDatabasePath);
    repo = SessionRepository(helper.db);
  });

  tearDown(() => helper.close());

  Future<void> session(String id, {DateTime? date, String? writer, bool finished = false}) =>
      repo.insertSession(WorkoutSession(
        id: id,
        date: date ?? old,
        durationSeconds: 0,
        finishedAt: finished ? (date ?? old).add(const Duration(minutes: 40)) : null,
        deviceId: writer,
      ));

  Future<Set<String>> left() async => {for (final s in await repo.getSessions()) s.id};

  Future<void> bind({required int? lastPulledHead}) => helper.db.update(
        'sync_state',
        {'owner_uid': 'uid-1', 'last_pulled_head': lastPulledHead},
        where: 'id = 1',
      );

  test("this phone's empty, unfinished workouts older than an hour go", () async {
    await session('mine', writer: me);
    await session('no-writer');
    await session('just-started', date: now.subtract(const Duration(minutes: 20)), writer: me);
    await session('finished', writer: me, finished: true);
    await session('with-a-set', writer: me);
    await repo.insertSet(SetEntry(
      id: 'set-1',
      sessionId: 'with-a-set',
      exerciseId: 'seed-bench-press',
      actualReps: 5,
      actualWeight: 60,
      setNumber: 1,
    ));

    expect(await repo.pruneEmptySessions(deviceId: me, now: now), 2);
    expect(await left(), {'just-started', 'finished', 'with-a-set'},
        reason: 'a workout started minutes ago can still be resumed; a finished one is history');
  });

  test("another phone's empty workout stays: its sets may still be on the way", () async {
    await session('theirs', writer: 'install-other');
    await session('theirs-finished', writer: 'install-other', finished: true);
    expect(await repo.pruneEmptySessions(deviceId: me, now: now), 0);
    expect(await left(), {'theirs', 'theirs-finished'});
  });

  test('without the install id only workouts nobody claimed go', () async {
    await session('mine', writer: me);
    await session('no-writer');
    expect(await repo.pruneEmptySessions(now: now), 1);
    expect(await left(), {'mine'});
  });

  test("nothing goes while the account's first download is unfinished", () async {
    // Erased, then signed in again: this phone's own workouts come back
    // before their sets, which are in a later collection.
    await session('downloaded', writer: me);
    await bind(lastPulledHead: null);
    expect(await repo.pruneEmptySessions(deviceId: me, now: now), 0);
    expect(await left(), {'downloaded'});

    await bind(lastPulledHead: now.microsecondsSinceEpoch);
    expect(await repo.pruneEmptySessions(deviceId: me, now: now), 1, reason: 'the download finished');
    expect(await left(), isEmpty);
  });
}
