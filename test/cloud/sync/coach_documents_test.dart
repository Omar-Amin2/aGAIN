// What a coach's program writes into the client's account (the server's
// accept, functions/src/coach/programs.ts), read by the client's own sync
// engine on the app's SQLite database: test/fixtures/coach_program.json is
// a program, one of its days and its new exercise exactly as accept stores
// them (functions/test/coach_programs.test.ts keeps it in step). The other
// days are that day's document under other names. The program must land
// whole, and a newer version must converge with whatever the client did to
// the first one offline, with no set ever lost.

import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart' as pkg show Clock, withClock;
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:flutter_test/flutter_test.dart' as ft show test;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart' show replaceEarlierCoachVersions, seedCoachDoc;
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/state/routine_store.dart';

import 'sync_harness.dart';

Map<String, Object?> _copy(Object? o) => (jsonDecode(jsonEncode(o)) as Map).cast<String, Object?>();

final _fixture = jsonDecode(File('test/fixtures/coach_program.json').readAsStringSync()) as Map<String, Object?>;
final _programDoc = _copy(_fixture['program']);
final _routineDoc = _copy(_fixture['routine']);
final _exerciseDoc = _copy(_fixture['exercise']);
final _linkId = _programDoc['coachLinkId']! as String;

/// The days of a send: the fixture's day ('Push A', bench press and the new
/// face pull), then the same document as 'Pull A' and 'Legs' (squat first).
List<(String, List<Map<String, Object?>>)> _days() {
  final items = [for (final i in _routineDoc['items']! as List) _copy(i)];
  return [
    for (final n in const ['Push A', 'Pull A', 'Legs'])
      (
        n,
        n == 'Legs'
            ? [
                {...items[0], 'exerciseId': 'seed-back-squat', 'exerciseName': 'Barbell Back Squat', 'muscleGroup': 'Legs'},
                items[1],
              ]
            : items,
      ),
  ];
}

/// The server's accept (programs.ts `acceptProgram`) on [remote]: the
/// fixture-shaped program and its days under new ids as the device `coach`,
/// the new exercise made once, then FakeCoachApi's own
/// [replaceEarlierCoachVersions] for the link's current generation.
class _Server {
  _Server(this.remote, this.clock);

  final FakeSyncRemote remote;
  final TestClock clock;

  /// The accepted sends of the link's current generation (Ruling P7).
  final _generation = <String>{};
  static const _exerciseId = 'd17d3e11-4303-4960-9874-915a9880b7d5';

  /// The coach ended the link and the client linked again: what was sent
  /// before is history.
  void relink() => _generation.clear();

  void _put(String collection, String id, Map<String, Object?> data) =>
      seedCoachDoc(remote, uid, collection, id, data, nowMs: clock.ms);

  /// Accepts send [sendId]; returns the program id and the new days' ids by
  /// name.
  ({String programId, Map<String, String> days}) accept(String sendId) {
    if (remote.doc(uid, 'exercises', _exerciseId) == null) {
      _put('exercises', _exerciseId, {...(Map.of(_exerciseDoc)..remove('id'))});
    }
    final programId = const Uuid().v4();
    _put('programs', programId, {
      ...(Map.of(_programDoc)..remove('id')),
      'startedAt': clock.ms,
      'coachProgramId': sendId,
    });
    final ids = <String, String>{};
    for (final (i, (name, items)) in _days().indexed) {
      final id = const Uuid().v4();
      ids[name] = id;
      _put('routines', id, {
        ...(Map.of(_routineDoc)..remove('id')),
        'name': name,
        'createdAt': clock.ms,
        'position': i,
        'programId': programId,
        'programDay': i,
        'items': [for (final it in items) {...it, 'id': const Uuid().v4()}],
        'coachProgramId': sendId,
      });
    }
    replaceEarlierCoachVersions(remote, uid,
        linkId: _linkId, generation: _generation, newProgramId: programId, nowMs: clock.ms);
    _generation.add(sendId);
    return (programId: programId, days: ids);
  }
}

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;
  late _Server server;

  // The store's Recently deleted retention reads the app's `clock`: run each
  // test on the test clock (Oct 2026) so the real date never ages entries out.
  void test(String description, Future<void> Function() body) =>
      ft.test(description, () => pkg.withClock(pkg.Clock(() => clock.now()), body));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    clock = TestClock();
    remote = fakeRemote(clock);
    server = _Server(remote, clock);
  });

  /// A signed-in phone on the app's database, and its routine store (with
  /// Recently deleted).
  Future<(Device, SqliteTestDb, RoutineStore)> phone(String name) async {
    final db = await SqliteTestDb.open(clock: clock.now);
    addTearDown(db.close);
    final d = Device(name, remote: remote, clock: clock, db: db);
    await d.install();
    await d.signIn();
    return (d, db, RoutineStore(RoutineRepository(db.db), prefs: await SharedPreferences.getInstance()));
  }

  /// A sync as the app runs it: what it deleted elsewhere goes to Recently
  /// deleted (SyncController), and the store reloads.
  Future<SyncReport> sync(Device d, RoutineStore routines) async {
    final report = await d.sync();
    await routines.keepDeletedElsewhere(report.routinesDeletedElsewhere);
    await routines.load();
    return report;
  }

  Future<void> later(SqliteTestDb db) async {
    clock.advance(const Duration(minutes: 1));
    await db.tick();
  }

  Map<String, Map<String, Object?>> live(String collection) => {
    for (final e in remote.docs(uid, collection).entries)
      if (e.value['deleted'] != true) e.key: e.value,
  };

  test("the fixture's program lands whole: running, days in order, folder, items, the new exercise as the "
      "lifter's own", () async {
    final (a, db, routines) = await phone('A');
    final sent = server.accept('send-1');
    final report = await sync(a, routines);
    expect(report.malformed, 0);
    expect(report.rejected, 0);

    expect(routines.activeProgram!.id, sent.programId);
    expect(routines.activeProgram!.name, 'Strength');
    final days = routines.routinesIn(sent.programId);
    expect(days.map((r) => r.name), ['Push A', 'Pull A', 'Legs']);
    expect(days.map((r) => r.programDay), [0, 1, 2]);
    expect(days.map((r) => r.folder).toSet(), {'From Coach Karim'});
    expect([for (final i in routines.itemsFor(days[0].id)) i.exerciseId],
        ['seed-bench-press', 'd17d3e11-4303-4960-9874-915a9880b7d5']);
    expect([for (final i in routines.itemsFor(days[2].id)) i.exerciseId],
        ['seed-back-squat', 'd17d3e11-4303-4960-9874-915a9880b7d5']);
    expect([for (final i in routines.itemsFor(days[0].id)) (i.targetSets, i.targetReps, i.restSeconds)],
        [(3, 8, 90), (3, 15, 90)]);

    final made = (await ExerciseRepository(db.db).getAll()).singleWhere((e) => e.id == _Server._exerciseId);
    expect((made.name, made.muscleGroup, made.equipmentType, made.isCustom, made.tracking),
        ('Banded Face Pull', 'Shoulders', 'Band', true, ExerciseTracking.weightReps));

    // A pulled program sends nothing back: the cloud keeps the coach's.
    await sync(a, routines);
    for (final id in sent.days.values) {
      expect(remote.doc(uid, 'routines', id)!['deviceId'], 'coach');
    }
  });

  test('a new version while the client edits the old routine offline', () async {
    final (a, db, routines) = await phone('A');
    final first = server.accept('send-1');
    await sync(a, routines);
    final oldPush = first.days['Push A']!;

    // Offline, A edits Push A: a new name and a set more on the bench.
    remote.offline = true;
    await later(db);
    final repo = RoutineRepository(db.db);
    final items = routines.itemsFor(oldPush);
    await repo.save(routines.find(oldPush)!.copyWith(name: 'Push A (mine)'),
        [items[0].copyWith(targetSets: 4), items[1]]);
    final failed = await a.sync();
    expect(failed.ok, isFalse, reason: 'offline');

    clock.advance(const Duration(minutes: 1));
    final second = server.accept('send-2');
    remote.offline = false;
    final report = await sync(a, routines);
    expect(report.rejected, 0);
    final elsewhere = report.routinesDeletedElsewhere.singleWhere(
        (d) => (d.removed['routines']! as List).any((r) => (r as Map)['id'] == oldPush));
    expect(elsewhere.deviceId, 'coach');

    expect(routines.find(oldPush), isNull, reason: 'replaced by the new version');
    expect(remote.doc(uid, 'routines', oldPush)!['deleted'], isTrue, reason: 'the tombstone is final');
    expect(remote.doc(uid, 'routines', oldPush)!['deviceId'], 'coach');
    expect(routines.routines.where((r) => r.name == 'Push A').map((r) => r.id), [second.days['Push A']]);
    expect(routines.activeProgram!.id, second.programId);
    expect(routines.routinesIn(second.programId).map((r) => r.name), ['Push A', 'Pull A', 'Legs']);
    expect(routines.findProgram(first.programId), isNull, reason: 'the old program is tombstoned too');

    // What the client had made of it is in Recently deleted, as the coach's.
    final kept = routines.recentlyDeleted.singleWhere((d) => d.id == oldPush);
    expect(kept.name, 'Push A (mine)');
    expect(kept.deletedByCoach, isTrue);
    expect(kept.deletedNote, 'Replaced by your coach');

    // Converged: another sync moves nothing.
    final quiet = await a.sync();
    expect((quiet.pushed, quiet.pulled, quiet.rejected), (0, 0, 0));
  });

  test('a workout in progress from the old routine keeps every set', () async {
    final (b, db, routines) = await phone('B');
    final first = server.accept('send-1');
    await sync(b, routines);
    final oldPush = first.days['Push A']!;

    remote.offline = true;
    await later(db);
    final session = await b.startSession(routineId: oldPush);
    final sets = [
      for (var n = 1; n <= 3; n++) await b.logSet(session, exerciseId: 'seed-bench-press', setNumber: n, reps: 8),
    ];
    clock.advance(const Duration(minutes: 1));
    server.accept('send-2');
    remote.offline = false;
    final report = await sync(b, routines);
    expect(report.rejected, 0);

    expect(remote.doc(uid, 'routines', oldPush)!['deleted'], isTrue);
    expect({for (final id in sets) id: remote.doc(uid, 'sets', id)?['sessionId']},
        {for (final id in sets) id: session});
    expect(remote.doc(uid, 'sessions', session)!['routineId'], isNull);
    expect((await b.allSessions())[session]!.fields['routineId'], isNull);
    expect((await b.allSets()).keys.toSet().containsAll(sets), isTrue);

    await later(db);
    await b.finishSession(session);
    final finished = await sync(b, routines);
    expect(finished.rejected, 0);
    expect(remote.doc(uid, 'sessions', session)!['finishedAt'], isNotNull);
    expect(live('sets').keys.toSet(), sets.toSet());
  });

  test('a copy the client made of a coach routine is untouched by the new version', () async {
    final (a, db, routines) = await phone('A');
    final first = server.accept('send-1');
    await sync(a, routines);

    await later(db);
    final copy = await routines.duplicate(routines.find(first.days['Push A'])!, now: clock.now());
    final own = await a.saveRoutine('My arms', ['seed-bench-press']);
    await sync(a, routines);
    final copyDoc = remote.doc(uid, 'routines', copy.id)!;
    expect(copyDoc['coachProgramId'], isNull, reason: "a copy is the lifter's own");

    clock.advance(const Duration(minutes: 1));
    final second = server.accept('send-2');
    await sync(a, routines);

    expect(remote.doc(uid, 'routines', copy.id), copyDoc, reason: 'the server did not touch it');
    expect(routines.find(copy.id)?.name, 'Push A (copy)');
    expect(routines.find(own)?.name, 'My arms');
    for (final id in first.days.values) {
      expect(routines.find(id), isNull);
    }
    expect(routines.routinesIn(second.programId).length, 3);
  });

  test('a second version after the client edited, copied and deleted the first one\'s days: the deleted one stays '
      'deleted, the edited one is replaced, the copy, their own routines and every set unchanged', () async {
    final (a, db, routines) = await phone('A');
    final first = server.accept('send-1');
    await sync(a, routines);
    final push = first.days['Push A']!, pull = first.days['Pull A']!, legs = first.days['Legs']!;

    // A finished workout from Legs, and the lifter's own routine.
    await later(db);
    final workout = await a.startSession(routineId: legs);
    await a.logSet(workout, exerciseId: 'seed-back-squat');
    await a.logSet(workout, exerciseId: 'seed-back-squat', setNumber: 2);
    await a.finishSession(workout);
    final own = await a.saveRoutine('My arms', ['seed-bench-press']);
    await sync(a, routines);

    // Pull A deleted, Legs edited, Push A copied, all synced.
    await later(db);
    await RoutineRepository(db.db).delete(pull);
    await RoutineRepository(db.db).rename(legs, 'Legs (heavy)');
    final copy = await routines.duplicate(routines.find(push)!, now: clock.now());
    await sync(a, routines);
    expect(remote.doc(uid, 'routines', pull)!['deleted'], isTrue);
    final pullTombstone = remote.doc(uid, 'routines', pull);
    final copyDoc = remote.doc(uid, 'routines', copy.id);
    final ownDoc = remote.doc(uid, 'routines', own);
    final setsBefore = remote.docs(uid, 'sets');
    final localSetsBefore = {for (final e in (await a.allSets()).entries) e.key: {...e.value.fields, 'updatedAt': e.value.updatedAt}};
    expect(localSetsBefore, hasLength(2));
    final sessionBefore = remote.doc(uid, 'sessions', workout);
    expect(sessionBefore!['routineId'], legs);

    clock.advance(const Duration(minutes: 1));
    final second = server.accept('send-2');
    final report = await sync(a, routines);
    expect(report.rejected, 0);

    expect(remote.doc(uid, 'routines', pull), pullTombstone, reason: 'already deleted: stays as the client left it');
    expect(remote.doc(uid, 'routines', legs)!['deleted'], isTrue);
    expect(routines.find(legs), isNull);
    final kept = routines.recentlyDeleted.singleWhere((d) => d.id == legs);
    expect((kept.name, kept.deletedNote), ('Legs (heavy)', 'Replaced by your coach'));
    expect(routines.recentlyDeleted.where((d) => d.id == pull && d.deletedByCoach), isEmpty);
    expect(remote.doc(uid, 'routines', copy.id), copyDoc);
    expect(remote.doc(uid, 'routines', own), ownDoc);
    expect(remote.docs(uid, 'sets'), setsBefore, reason: 'no set changes');
    expect({for (final e in (await a.allSets()).entries) e.key: {...e.value.fields, 'updatedAt': e.value.updatedAt}}, localSetsBefore,
        reason: 'nor on the phone');
    expect(remote.doc(uid, 'sessions', workout)!['finishedAt'], sessionBefore['finishedAt']);
    expect(routines.routinesIn(second.programId).map((r) => r.name), ['Push A', 'Pull A', 'Legs']);
    // The lifter's own, filed in My workouts (owner, 4 Dec).
    expect([for (final r in routines.routinesIn(ProgramRepository.holdingId(null))) r.name]..sort(),
        ['My arms', 'Push A (copy)']);
  });

  test("an earlier link generation's program is left alone by the new link's send (Ruling P7)", () async {
    final (a, db, routines) = await phone('A');
    final before = server.accept('send-0');
    await sync(a, routines);

    // Coaching ended and the client linked again: send-0 is history, its
    // days the lifter's own.
    server.relink();
    clock.advance(const Duration(minutes: 1));
    final oldDocs = {for (final id in before.days.values) id: remote.doc(uid, 'routines', id)};
    final next = server.accept('send-1');
    final report = await sync(a, routines);
    expect(report.rejected, 0);
    expect(report.routinesDeletedElsewhere, isEmpty);

    for (final id in before.days.values) {
      expect(remote.doc(uid, 'routines', id), oldDocs[id], reason: 'not tombstoned');
      expect(routines.find(id), isNotNull);
    }
    expect(remote.doc(uid, 'programs', before.programId)!['deleted'], isFalse);
    expect(remote.doc(uid, 'programs', before.programId)!['archivedAt'], clock.ms, reason: 'ended, not deleted');
    expect(routines.activeProgram!.id, next.programId);
    expect(routines.routines.where((r) => r.name == 'Push A'), hasLength(2));
    expect(routines.recentlyDeleted, isEmpty);
  });
}
