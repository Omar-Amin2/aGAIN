// The coach's read-only view of a client's synced documents (coach-2 T6): the
// decoder from what a phone pushes, the fake source's rules and the fake
// remote's newest-change listener.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/cloud/client_data.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

const client = 'client-1';
const coach = 'coach-1';
const linkId = '${coach}_$client';

/// A document as a phone pushes it: the row through the registry, plus the
/// bookkeeping.
Map<String, Object?> pushed(
  SyncEntity entity,
  Map<String, Object?> row, {
  List<Map<String, Object?>>? items,
  Map<String, Object?> extra = const {},
}) => {
  ...SyncCodec.rowToFields(SyncSchema.of(entity), row, childRows: items),
  ...extra,
  'updatedAt': 1,
  'deviceId': 'phone-1',
  'deleted': false,
};

const tombstone = {'updatedAt': 2, 'deviceId': 'phone-1', 'deleted': true};

final day = DateTime(2026, 11, 3, 18);

Map<String, Object?> sessionDoc(String id, {bool finished = true}) => pushed(
  SyncEntity.session,
  WorkoutSession(
    id: id,
    date: day,
    durationSeconds: 3600,
    finishedAt: finished ? day.add(const Duration(hours: 1)) : null,
    deviceId: 'phone-1',
  ).toMap(),
);

Map<String, Object?> setDoc(String id, String session, int n, double kg) => pushed(
  SyncEntity.set,
  SetEntry(id: id, sessionId: session, exerciseId: 'seed-bench', actualReps: 5, actualWeight: kg, setNumber: n).toMap(),
  extra: {'exerciseName': 'Bench press'},
);

/// Everything in [remote] for [collection], through [records].
Future<void> pull(FakeSyncRemote remote, ClientRecords records, ClientCollection c) async {
  PageToken? after;
  do {
    final page = await remote.changedSince(client, c.collection, sinceMicros: 0, after: after, limit: 500);
    records.apply(c, page.docs);
    after = page.next;
  } while (after != null);
}


/// A check-in document as a phone pushes it.
Map<String, Object?> checkinDoc(String id, int submittedAt, {String link = linkId}) => pushed(
  SyncEntity.checkin,
  Checkin(id: id, linkId: link, submittedAt: DateTime.fromMillisecondsSinceEpoch(submittedAt)).toRow(),
);

CoachLink link({bool active = true, bool body = false, DateTime? at}) => CoachLink(
  id: linkId,
  coachUid: coach,
  clientUid: client,
  active: active,
  shareBody: body,
  createdAt: at ?? DateTime(2026, 11, 1),
);

void main() {
  group('decoder', () {
    late FakeSyncRemote remote;
    late ClientRecords records;
    setUp(() {
      remote = FakeSyncRemote();
      records = ClientRecords(linkId: linkId, linkSince: DateTime(2026, 11, 1));
    });

    test('a finished session with three sets decodes into WorkoutSession and SetEntry', () async {
      const id = 's1';
      remote.seed(client, 'sessions', id, sessionDoc(id));
      remote.seed(client, 'sets', 'a', setDoc('a', id, 1, 80));
      remote.seed(client, 'sets', 'b', setDoc('b', id, 2, 80));
      remote.seed(client, 'sets', 'c', setDoc('c', id, 3, 82.5));
      await pull(remote, records, ClientCollection.sessions);
      await pull(remote, records, ClientCollection.sets);
      final s = records.snapshot();
      expect(s.sessions.single.finishedAt, isNotNull);
      expect(s.sessions.single.durationSeconds, 3600);
      expect(s.setsBySession[id]!.map((e) => e.actualWeight), [80, 80, 82.5]);
      expect(s.exerciseNames['seed-bench'], 'Bench press');
    });

    test('a missing optional column takes the model\'s default', () async {
      final doc = sessionDoc('s1')..remove('durationSeconds');
      remote.seed(client, 'sessions', 's1', doc);
      await pull(remote, records, ClientCollection.sessions);
      expect(records.snapshot().sessions.single.durationSeconds, 0);
    });

    test('a routine with items decodes in order', () async {
      final routine = Routine(id: 'r1', name: 'Push', createdAt: day).toMap();
      RoutineExercise item(String id, String ex, int order) => RoutineExercise(
        id: id,
        routineId: 'r1',
        exerciseId: ex,
        targetSets: 3,
        targetReps: 8,
        targetWeight: 60,
        orderInRoutine: order,
      );
      // Pushed out of order: the document lists them by `order`.
      final items = [item('i2', 'seed-ohp', 1).toMap(), item('i1', 'seed-bench', 0).toMap()];
      final doc = pushed(SyncEntity.routine, routine, items: items);
      (doc['items']! as List).cast<Map<String, Object?>>()
        ..[0]['exerciseName'] = 'Bench press'
        ..[1]['exerciseName'] = 'Overhead press';
      remote.seed(client, 'routines', 'r1', doc);
      await pull(remote, records, ClientCollection.routines);
      final s = records.snapshot();
      expect(s.routines.single.name, 'Push');
      expect(s.itemsByRoutine['r1']!.map((i) => i.exerciseId), ['seed-bench', 'seed-ohp']);
      expect(s.itemsByRoutine['r1']!.first.routineId, 'r1');
      expect(s.exerciseNames, {'seed-bench': 'Bench press', 'seed-ohp': 'Overhead press'});
    });

    test('a tombstone removes the session', () async {
      remote.seed(client, 'sessions', 's1', sessionDoc('s1'));
      remote.seed(client, 'sessions', 's2', sessionDoc('s2'));
      await pull(remote, records, ClientCollection.sessions);
      expect(records.snapshot().sessions, hasLength(2));
      remote.seed(client, 'sessions', 's1', tombstone);
      await pull(remote, records, ClientCollection.sessions);
      expect(records.snapshot().sessions.map((s) => s.id), ['s2']);
    });

    test('a newer version that does not decode removes the older one', () async {
      remote.seed(client, 'sessions', 's1', sessionDoc('s1'));
      await pull(remote, records, ClientCollection.sessions);
      expect(records.snapshot().sessions, hasLength(1));
      final print = debugPrint;
      debugPrint = (m, {wrapWidth}) {};
      addTearDown(() => debugPrint = print);
      records.apply(ClientCollection.sessions, [
        RemoteDoc(
          collection: 'sessions',
          id: 's1',
          data: {...sessionDoc('s1'), 'date': 'yesterday'},
          updatedAt: 3,
          deviceId: 'phone-1',
          deleted: false,
          serverMicros: remote.nowMicros,
        ),
      ]);
      expect(records.snapshot().sessions, isEmpty);
    });

    test('a document with a wrong type is skipped, the rest kept', () async {
      remote.seed(client, 'sessions', 'good', sessionDoc('good'));
      remote.seed(client, 'sessions', 'bad', {...sessionDoc('bad'), 'date': 'yesterday'});
      remote.seed(client, 'sets', 'a', setDoc('a', 'good', 1, 80));
      remote.seed(client, 'sets', 'b', {...setDoc('b', 'good', 2, 80), 'reps': 'five'});
      final logged = <String?>[];
      final print = debugPrint;
      debugPrint = (m, {wrapWidth}) => logged.add(m);
      addTearDown(() => debugPrint = print);
      await pull(remote, records, ClientCollection.sessions);
      await pull(remote, records, ClientCollection.sets);
      expect(logged, hasLength(2));
      expect(logged.first, contains('sessions/bad'));
      final s = records.snapshot();
      expect(s.sessions.map((e) => e.id), ['good']);
      expect(s.setsBySession['good']!.map((e) => e.id), ['a']);
    });

    test('coachLinkId marks fromCoach', () async {
      final now = DateTime(2026, 11, 3);
      Map<String, Object?> coachRoutine(String id, DateTime at, String link) => pushed(
        SyncEntity.routine,
        Routine(id: id, name: id, createdAt: at, programId: 'p-$id').toMap(),
        items: const [],
        extra: {'coachLinkId': link, 'coachProgramId': 'send-1'},
      );
      remote.seed(client, 'routines', 'mine', pushed(SyncEntity.routine, Routine(id: 'mine', name: 'Mine', createdAt: now).toMap()));
      remote.seed(client, 'routines', 'his', coachRoutine('his', now, linkId));
      // Accepted from this coach before the link was made again (Ruling P7):
      // an ordinary routine now.
      remote.seed(client, 'routines', 'old', coachRoutine('old', DateTime(2026, 10, 1), linkId));
      remote.seed(client, 'routines', 'other', coachRoutine('other', now, 'coach-2_$client'));
      remote.seed(
        client,
        'programs',
        'p1',
        pushed(
          SyncEntity.program,
          Program(id: 'p1', templateId: 'custom', name: 'Block', startedAt: now).toMap(),
          extra: {'coachLinkId': linkId, 'coachProgramId': 'send-1'},
        ),
      );
      remote.seed(
        client,
        'programs',
        'p2',
        pushed(SyncEntity.program, Program(id: 'p2', templateId: 'ppl', name: 'Own', startedAt: now).toMap()),
      );
      await pull(remote, records, ClientCollection.routines);
      await pull(remote, records, ClientCollection.programs);
      expect(records.snapshot().fromCoach, {'his', 'p1'});
      expect(records.snapshot().routines, hasLength(4));
      // Before the link (and so its generation) is known, none counts.
      records.linkSince = null;
      expect(records.snapshot().fromCoach, isEmpty);
    });
  });

  group('FakeSyncRemote.newestChange', () {
    test('emits now, then after seed, commit and hardDelete', () async {
      final remote = FakeSyncRemote();
      final seen = <int?>[];
      final sub = remote.newestChange(client, 'sessions').listen(seen.add);
      await pumpEventQueue();
      expect(seen, [null]);
      expect(remote.newestListeners(client, 'sessions'), 1);
      remote.seed(client, 'sessions', 's1', sessionDoc('s1'), serverMicros: 10);
      remote.seed(client, 'sessions', 's2', sessionDoc('s2'), serverMicros: 20);
      remote.seed(client, 'sets', 'x', setDoc('x', 's1', 1, 80), serverMicros: 30);
      await remote.hardDelete(client, [('sessions', 's2')]);
      await pumpEventQueue();
      expect(seen, [null, 10, 20, 10]);
      await sub.cancel();
      expect(remote.newestListeners(client, 'sessions'), 0);
    });

    test('counts queries per collection', () async {
      final remote = FakeSyncRemote();
      await remote.changedSince(client, 'sessions', sinceMicros: 0, limit: 10);
      await remote.changedSince(client, 'sessions', sinceMicros: 0, limit: 10);
      await remote.changedSince(client, 'sets', sinceMicros: 0, limit: 10);
      expect(remote.queries, 3);
      expect(remote.queriesBy, {'sessions': 2, 'sets': 1});
    });
  });

  group('FakeClientData', () {
    late FakeSyncRemote remote;
    late FakeCoachLinks links;
    late FakeClientData data;
    String? me = coach;
    setUp(() {
      remote = FakeSyncRemote();
      links = FakeCoachLinks();
      me = coach;
      data = FakeClientData(remote, links: links, coachUid: () => me);
      remote.seed(client, 'sessions', 's1', sessionDoc('s1'));
    });

    Future<SyncErrorKind?> refusal(Future<Object?> f) async {
      try {
        await f;
        return null;
      } on SyncRemoteException catch (e) {
        return e.kind;
      }
    }

    test('reads only with an active link, and measurements only with body', () async {
      Future<RemotePage> read(String c) => data.changedSince(client, c, sinceMicros: 0, limit: 10);
      expect(await refusal(read('sessions')), SyncErrorKind.permissionDenied);
      links.put(link());
      expect((await read('sessions')).docs, hasLength(1));
      expect(await refusal(read('measurements')), SyncErrorKind.permissionDenied);
      expect(await refusal(read('meta')), SyncErrorKind.permissionDenied);
      expect(await refusal(read('photos')), SyncErrorKind.permissionDenied);
      links.put(link(body: true));
      expect(await refusal(read('measurements')), isNull);
      me = 'someone-else';
      expect(await refusal(read('sessions')), SyncErrorKind.permissionDenied);
    });

    test('FakeClientData refuses checkins by changedSince and whereEquals, allows whereEqualsNewest(linkId)',
        () async {
      links.put(link(body: true));
      remote.seed(client, 'checkins', 'c1', checkinDoc('c1', 100));
      expect(
          await refusal(data.changedSince(client, 'checkins', sinceMicros: 0, limit: 10)), SyncErrorKind.permissionDenied);
      expect(await refusal(data.whereEquals(client, 'checkins', 'linkId', linkId, limit: 10)),
          SyncErrorKind.permissionDenied);
      // Not by another link, another field, or another collection's rules.
      expect(
          await refusal(data.whereEqualsNewest(client, 'checkins', 'linkId', 'other_$client',
              orderBy: 'submittedAt', atLeast: 0, limit: 10)),
          SyncErrorKind.permissionDenied);
      expect(
          await refusal(data.whereEqualsNewest(client, 'checkins', 'requestId', linkId,
              orderBy: 'submittedAt', atLeast: 0, limit: 10)),
          SyncErrorKind.permissionDenied);
      final docs = await data.whereEqualsNewest(client, 'checkins', 'linkId', linkId,
          orderBy: 'submittedAt', atLeast: 0, limit: 10);
      expect(docs.map((d) => d.id), ['c1']);
      // Nor without an active link.
      links.put(link(active: false));
      expect(
          await refusal(data.whereEqualsNewest(client, 'checkins', 'linkId', linkId,
              orderBy: 'submittedAt', atLeast: 0, limit: 10)),
          SyncErrorKind.permissionDenied);
    });

    test('a check-ins query without the link generation floor is refused, as the rules refuse it', () async {
      links.put(link());
      remote.seed(client, 'checkins', 'a', checkinDoc('a', 100));
      expect(
          await refusal(data.whereEqualsNewest(client, 'checkins', 'linkId', linkId, orderBy: 'submittedAt', limit: 10)),
          SyncErrorKind.permissionDenied);
    });

    test('atLeast keeps only check-ins submitted at or after the link was made', () async {
      links.put(link());
      remote.seed(client, 'checkins', 'old', checkinDoc('old', 100));
      remote.seed(client, 'checkins', 'edge', checkinDoc('edge', 200));
      remote.seed(client, 'checkins', 'new', checkinDoc('new', 300));
      final docs = await data.whereEqualsNewest(client, 'checkins', 'linkId', linkId,
          orderBy: 'submittedAt', atLeast: 200, limit: 10);
      expect(docs.map((d) => d.id), ['new', 'edge']);
    });

    test('whereEqualsNewest returns submittedAt 300, 200, 100 for three docs written 100, 300, 200', () async {
      links.put(link());
      remote.seed(client, 'checkins', 'a', checkinDoc('a', 100));
      remote.seed(client, 'checkins', 'b', checkinDoc('b', 300));
      remote.seed(client, 'checkins', 'c', checkinDoc('c', 200));
      remote.seed(client, 'checkins', 'x', checkinDoc('x', 400, link: 'someone-else_$client'));
      final docs = await data.whereEqualsNewest(client, 'checkins', 'linkId', linkId,
          orderBy: 'submittedAt', atLeast: 0, limit: 10);
      expect(docs.map((d) => d.data['submittedAt']), [300, 200, 100]);
      final two = await data.whereEqualsNewest(client, 'checkins', 'linkId', linkId,
          orderBy: 'submittedAt', atLeast: 0, limit: 2);
      expect(two.map((d) => d.id), ['b', 'c']);
    });

    test('a live listener fails when the link ends', () async {
      links.put(link());
      final seen = <int?>[];
      Object? error;
      var done = false;
      data.newestChange(client, 'sessions').listen(seen.add, onError: (Object e) => error = e, onDone: () => done = true);
      await pumpEventQueue();
      expect(seen, hasLength(1));
      remote.seed(client, 'sessions', 's2', sessionDoc('s2'), serverMicros: remote.nowMicros + 5);
      await pumpEventQueue();
      expect(seen, hasLength(2));
      links.put(link(active: false));
      await pumpEventQueue();
      expect((error! as SyncRemoteException).kind, SyncErrorKind.permissionDenied);
      expect(done, isTrue);
      expect(remote.newestListeners(client, 'sessions'), 0);
      expect(links.listeners, 0);
    });

    test('a measurements listener fails when body sharing goes off', () async {
      links.put(link(body: true));
      Object? error;
      data.newestChange(client, 'measurements').listen((_) {}, onError: (Object e) => error = e);
      await pumpEventQueue();
      expect(error, isNull);
      links.put(link());
      await pumpEventQueue();
      expect((error! as SyncRemoteException).kind, SyncErrorKind.permissionDenied);
    });
  });

  test('ClientCollection names the Firestore collections', () {
    expect(ClientCollection.values.map((c) => c.collection), [
      'sessions',
      'sets',
      'routines',
      'programs',
      'exercises',
      'goals',
      'measurements',
      'checkins',
    ]);
  });
}
