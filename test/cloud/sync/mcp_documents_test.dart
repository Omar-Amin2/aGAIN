// What the MCP server writes (functions/src/mcp, ux3), read by a phone's own
// sync engine on the app's v7 SQLite database: test/fixtures/mcp_routine.json
// is a routine and its new exercise exactly as the server's create_routine
// stores them (functions/test/mcp.test.ts keeps it in step). The routine
// must land whole, its new exercise as the lifter's own, and the phone must
// still be able to edit it afterwards.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';

import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;

  setUp(() {
    clock = TestClock();
    remote = fakeRemote(clock);
  });

  final fixture = jsonDecode(File('test/fixtures/mcp_routine.json').readAsStringSync()) as Map<String, Object?>;
  final routineDoc = Map<String, Object?>.of(fixture['routine']! as Map<String, Object?>);
  final exerciseDoc = Map<String, Object?>.of(fixture['exercise']! as Map<String, Object?>);
  final routineId = routineDoc.remove('id')! as String;
  final exerciseId = exerciseDoc.remove('id')! as String;

  test("a routine the MCP server made lands on the phone whole, with its new exercise as the lifter's own", () async {
    final db = await SqliteTestDb.open(clock: clock.now);
    addTearDown(db.close);
    final a = Device('A', remote: remote, clock: clock, db: db);
    await a.install();
    // The app's database has the core exercises it names (seed_data.dart).
    await a.signIn();

    // Stamped by the server's clock, which is the phone's here.
    final at = clock.now().millisecondsSinceEpoch;
    remote.seed(uid, 'exercises', exerciseId, {...exerciseDoc, 'updatedAt': at});
    remote.seed(uid, 'routines', routineId, {...routineDoc, 'updatedAt': at});
    remote.seedHead(uid, {...?remote.headData(uid), 'lastWriteAt': remote.nowMicros, 'lastWriteDevice': 'mcp'});
    final report = await a.pull();
    expect(report.malformed, 0);

    final routines = RoutineRepository(db.db);
    final routine = (await routines.getAll()).singleWhere((r) => r.id == routineId);
    expect((routine.name, routine.folder), ('Push Day', 'PPL'));
    final items = await routines.getItems(routineId);
    expect([for (final i in items) i.exerciseId], ['seed-bench-press', 'seed-overhead-press', exerciseId]);
    expect([for (final i in items) (i.targetSets, i.targetReps, i.targetRepsMax, i.restSeconds, i.warmupSets)],
        [(3, 6, 10, 150, 1), (3, 8, null, 90, 0), (3, 15, null, 90, 0)]);
    expect([for (final i in items) i.supersetGroup], [0, 0, null]);
    expect([for (final i in items) i.targetWeight], [0, 0, 0], reason: "the phone's history fills them");

    final made = (await ExerciseRepository(db.db).getAll()).singleWhere((e) => e.id == exerciseId);
    expect((made.name, made.muscleGroup, made.equipmentType, made.isCustom, made.tracking),
        ('Banded Face Pull', 'Shoulders', 'Band', true, ExerciseTracking.weightReps));

    // The phone edits it after: its stamp passes the server's, and the push
    // is taken.
    clock.advance(const Duration(minutes: 1));
    await db.tick();
    await routines.save(routine.copyWith(name: 'Push Day (heavy)'), items);
    final pushed = await a.push();
    expect(pushed.pushed, greaterThan(0));
    final stored = remote.doc(uid, 'routines', routineId)!;
    expect(stored['name'], 'Push Day (heavy)');
    expect(stored['deviceId'], isNot('mcp'));
    expect(stored['updatedAt'] as int, greaterThan(at));
  });
}
