// UX round 1 (owner feedback): the lifter's own programs, made from their
// routines (ProgramRepository.create / update), renamed, run again, and
// deleted with or without their routines; routines renamed and deleted; and
// every delete undone exactly (RemovedRoutines through
// RoutineRepository.restore): items with their targets and rest plans, the
// folder, the place in the list, the program day, the program, and the
// workouts' link. Workouts are never deleted.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

final _start = DateTime(2026, 3, 1, 9);

RoutineExercise _item(
  String routineId,
  String id, {
  int order = 0,
  String exercise = 'seed-back-squat',
}) => RoutineExercise(
  id: id,
  routineId: routineId,
  exerciseId: exercise,
  targetSets: 4,
  targetReps: 5,
  targetRepsMax: 8,
  targetWeight: 100,
  orderInRoutine: order,
  restSeconds: 150,
  setRestOverrides: const [null, 180, 200],
  nextRestSeconds: 240,
  warmupSets: 2,
);

void main() {
  late Database db;
  late RoutineRepository routines;
  late ProgramRepository programs;
  late SessionRepository sessions;
  late RoutineStore store;

  Future<int> count(String table) async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table'))!;

  /// [table]'s rows without `updated_at`: sync's version stamp (v7), which
  /// an Undo moves on as any write does, so other phones get it back too.
  Future<List<Map<String, Object?>>> rows(String table, {String orderBy = 'id'}) async => [
        for (final r in await db.query(table, orderBy: orderBy)) {...r}..remove('updated_at'),
      ];

  /// A finished workout of [routineId] with one set.
  Future<void> workout(String id, String? routineId) async {
    await sessions.insertSession(
      WorkoutSession(id: id, date: _start, durationSeconds: 0, routineId: routineId, name: 'W $id'),
    );
    await sessions.insertSet(
      SetEntry(
        id: '$id-1',
        sessionId: id,
        exerciseId: 'seed-back-squat',
        actualReps: 5,
        actualWeight: 100,
        setNumber: 1,
      ),
    );
    await sessions.finishSession(id, 3600, _start.add(const Duration(hours: 1)));
  }

  setUp(() async {
    db = (await openTestDatabase()).db;
    routines = RoutineRepository(db);
    programs = ProgramRepository(db);
    sessions = SessionRepository(db);
    // The repositories' own moves, routines in no program among them: not
    // filed in programs at each load (file_loose_test.dart has that).
    store = RoutineStore(routines, fileLoose: false);
    // Push, Pull, Legs in list order (saved last first), Arms in "Summer".
    for (final id in ['arms', 'legs', 'pull', 'push']) {
      await store.save(
        Routine(
          id: id,
          name: id[0].toUpperCase() + id.substring(1),
          createdAt: DateTime(2026),
          folder: id == 'arms' ? 'Summer' : null,
        ),
        [_item(id, '$id-1'), _item(id, '$id-2', order: 1, exercise: 'seed-bench-press')],
      );
    }
    expect(store.routines.map((r) => r.id), ['push', 'pull', 'legs', 'arms']);
  });

  group('the lifter\'s own program', () {
    test('create: the routines become its days in order, it runs, the running one ends', () async {
      await programs.enroll(
        Program(id: 'starter', templateId: 'beg_full_body', name: 'Starter', startedAt: _start),
        [(Routine(id: 'fb-a', name: 'Full Body A', createdAt: _start), const [])],
      );
      final made = await store.createProgram(
        'PPL',
        ['legs', 'push', 'pull'],
        daysPerWeek: 3,
        now: _start.add(const Duration(days: 1)),
      );

      expect(made.isCustom, isTrue);
      expect(made.templateId, 'custom:3');
      expect(made.daysPerWeek, 3);
      expect(store.activeProgram?.id, made.id);
      expect(store.findProgram('starter')!.archivedAt, _start.add(const Duration(days: 1)));
      expect(store.routinesIn(made.id).map((r) => (r.id, r.programDay)), [
        ('legs', 0),
        ('push', 1),
        ('pull', 2),
      ]);
      // Exercises, folders and places in the list are the routines' own.
      expect(store.itemsFor('push'), hasLength(2));
      final mine = [
        for (final r in store.routines)
          if (store.isOwn(r)) r.id,
      ];
      expect(mine, ['arms'], reason: 'the days now show with their program');
      // A day from another program moves; one left with no days ended already.
      expect(store.routinesIn('starter').map((r) => r.id), ['fb-a']);
    });

    test(
      'create skips unknown ids; with none left it ends at once; a blank name is refused',
      () async {
        final ghost = await store.createProgram('Ghost', ['nope'], now: _start);
        expect(ghost.isActive, isFalse, reason: 'no program runs with no day');
        expect(ghost.daysPerWeek, isNull);
        expect(ghost.templateId, Program.customTemplateId);
        await expectLater(store.createProgram('  ', ['push']), throwsArgumentError);
        expect(await count('programs'), 1, reason: 'nothing written for the blank name');
      },
    );

    test('update renames, sets the days a week, reorders, adds and takes days out', () async {
      final made = await store.createProgram('PPL', ['push', 'pull', 'legs'], now: _start);
      await store.updateProgram(
        made.copyWith(name: 'Push Pull', templateId: Program.customTemplate(daysPerWeek: 4)),
        ['pull', 'arms', 'push'],
      );
      final p = store.findProgram(made.id)!;
      expect(p.name, 'Push Pull');
      expect(p.daysPerWeek, 4);
      expect(store.routinesIn(made.id).map((r) => (r.id, r.programDay)), [
        ('pull', 0),
        ('arms', 1),
        ('push', 2),
      ]);
      final legs = store.find('legs')!;
      expect((legs.programId, legs.programDay), (null, null), reason: 'back to the lifter\'s own');
      expect(store.isOwn(legs), isTrue);
      expect(store.itemsFor('legs'), hasLength(2));

      // Every day taken out: a running program with none left ends.
      await store.updateProgram(store.findProgram(made.id)!, const []);
      expect(store.activeProgram, isNull);
      expect(store.routines.where((r) => r.programId != null), isEmpty);
    });

    test('rename and resume (Start again, End program\'s Undo)', () async {
      final a = await store.createProgram('A', ['push'], now: _start);
      await store.renameProgram(a.id, 'Upper');
      expect(store.findProgram(a.id)!.name, 'Upper');
      await expectLater(store.renameProgram(a.id, ' '), throwsArgumentError);

      await store.endProgram(a.id, at: _start.add(const Duration(days: 1)));
      final b = await store.createProgram('B', ['legs'], now: _start.add(const Duration(days: 2)));
      expect(store.activeProgram?.id, b.id);
      await store.resumeProgram(a.id, at: _start.add(const Duration(days: 3)));
      expect(store.activeProgram?.id, a.id);
      expect(store.findProgram(b.id)!.archivedAt, _start.add(const Duration(days: 3)));
      expect(store.routinesIn(a.id).map((r) => r.id), ['push'], reason: 'its days as they were');

      // One with no day left stays ended.
      await store.updateProgram(store.findProgram(b.id)!, const []);
      await store.resumeProgram(b.id);
      expect(store.activeProgram?.id, a.id);
    });
  });

  group('routines', () {
    test('rename changes the name only, at once', () async {
      final seen = <String>[];
      store.addListener(() => seen.add(store.find('pull')!.name));
      final renaming = store.rename('pull', 'Back day');
      expect(seen.first, 'Back day', reason: 'the list changes before it is saved');
      await renaming;
      final pull = store.find('pull')!;
      expect((pull.name, pull.position, pull.folder), ('Back day', 1, null));
      expect(
        (await RoutineRepository(db).getAll()).firstWhere((r) => r.id == 'pull').name,
        'Back day',
      );
      await expectLater(store.rename('pull', '   '), throwsArgumentError);
      expect(store.find('pull')!.name, 'Back day');
    });

    test(
      'delete leaves the list at once; Undo puts the routine back exactly, history untouched',
      () async {
        await workout('w1', 'arms');
        await workout('w2', 'push');
        final before = {
          'routines': await rows('routines'),
          'routine_exercises': await rows('routine_exercises'),
          'workout_sessions': await rows('workout_sessions'),
          'set_entries': await rows('set_entries'),
        };

        final seen = <List<String>>[];
        store.addListener(() => seen.add([for (final r in store.routines) r.id]));
        final deleting = store.delete('arms');
        expect(seen.first, ['push', 'pull', 'legs'], reason: 'gone before anything is written');
        final removed = await deleting;

        expect(removed.routineNames, ['Arms']);
        expect(removed.items, hasLength(2));
        expect(removed.workouts, 1);
        expect(store.find('arms'), isNull);
        expect(await count('routine_exercises'), 6);
        // The workout stays, with its set, no longer named after the routine.
        expect(await count('workout_sessions'), 2);
        expect(await count('set_entries'), 2);
        expect(
          (await db.query(
            'workout_sessions',
            where: 'id = ?',
            whereArgs: ['w1'],
          )).single['routine_id'],
          isNull,
        );

        // The list moves on meanwhile.
        await store.reorder(['legs', 'push', 'pull']);
        await store.restore(removed);
        expect(store.routines.map((r) => r.id), [
          'legs',
          'arms',
          'push',
          'pull',
        ], reason: 'back after the routine it came after');
        expect(store.find('arms')!.folder, 'Summer');
        expect(
          await rows('routine_exercises'),
          before['routine_exercises'],
          reason: 'targets, warm-ups, per-set rest and → Next as they were',
        );
        expect(await rows('workout_sessions'), before['workout_sessions'], reason: 'relinked');
        expect(await rows('set_entries'), before['set_entries']);

        // A second restore changes nothing.
        await store.restore(removed);
        expect(await count('routines'), 4);
        expect(await count('routine_exercises'), 8);
      },
    );

    test('Undo puts a deleted routine back where it was in the list', () async {
      final removed = await store.delete('pull');
      expect(store.routines.map((r) => r.id), ['push', 'legs', 'arms']);
      await store.restore(removed);
      expect(store.routines.map((r) => r.id), ['push', 'pull', 'legs', 'arms']);
      final first = await store.delete('push');
      await store.restore(first);
      expect(store.routines.map((r) => r.id).first, 'push', reason: 'first again');
    });

    test("deleting a program's last day ends it, and Undo runs it again as its day", () async {
      final made = await store.createProgram('PPL', ['push', 'pull'], now: _start);
      await workout('w1', 'pull');
      final one = await store.delete('push');
      expect(store.activeProgram?.id, made.id, reason: 'a day is left');
      expect(one.ended, isEmpty);
      final last = await store.delete('pull');
      expect(store.activeProgram, isNull);
      expect(last.ended, [made.id]);

      await store.restore(last);
      expect(store.activeProgram?.id, made.id, reason: 'running again');
      await store.restore(one);
      expect(store.routinesIn(made.id).map((r) => (r.id, r.programDay)), [
        ('push', 0),
        ('pull', 1),
      ]);
      expect(
        (await db.query(
          'workout_sessions',
          where: 'id = ?',
          whereArgs: ['w1'],
        )).single['routine_id'],
        'pull',
      );
    });

    test('an exercise deleted since takes its row; a program deleted since leaves the day as the '
        "lifter's own", () async {
      // A custom exercise only Arms uses.
      await db.insert('exercises', {
        'id': 'custom-curl',
        'name': 'My curl',
        'muscle_group': 'Arms',
        'equipment_type': 'Dumbbell',
        'is_custom': 1,
      });
      await store.save(store.find('arms')!, [
        ...store.itemsFor('arms'),
        _item('arms', 'arms-3', order: 2, exercise: 'custom-curl'),
      ]);
      final made = await store.createProgram('Arms only', ['arms'], now: _start);
      final removed = await store.delete('arms');
      await db.delete('exercises', where: 'id = ?', whereArgs: ['custom-curl']);
      await programs.delete(made.id);
      await store.load();

      await store.restore(removed);
      final arms = store.find('arms')!;
      expect((arms.programId, arms.programDay), (null, null));
      expect(store.isOwn(arms), isTrue);
      expect(store.itemsFor('arms').map((i) => i.id), ['arms-1', 'arms-2']);
    });
  });

  group('deleting a program', () {
    test(
      'keeping its routines: they are the lifter\'s own; Undo makes them its days again',
      () async {
        final made = await store.createProgram(
          'PPL',
          ['push', 'pull', 'legs'],
          daysPerWeek: 3,
          now: _start,
        );
        await workout('w1', 'push');
        final removed = await store.deleteProgram(made.id);
        expect(removed.programName, 'PPL');
        expect(removed.routines, isEmpty);
        expect(store.programs, isEmpty);
        expect(store.activeProgram, isNull);
        expect(
          [
            for (final r in store.routines)
              if (store.isOwn(r)) r.id,
          ],
          ['push', 'pull', 'legs', 'arms'],
        );
        expect(
          (await db.query('workout_sessions')).single['routine_id'],
          'push',
          reason: 'history untouched',
        );

        await store.restore(removed);
        expect(store.activeProgram?.id, made.id);
        expect(store.findProgram(made.id)!.daysPerWeek, 3);
        expect(store.routinesIn(made.id).map((r) => (r.id, r.programDay)), [
          ('push', 0),
          ('pull', 1),
          ('legs', 2),
        ]);
      },
    );

    test('with its routines: they go, their workouts stay; Undo brings back all of it', () async {
      final made = await store.createProgram('PPL', ['push', 'pull'], now: _start);
      await workout('w1', 'push');
      await workout('w2', 'pull');
      await workout('w3', 'legs');
      final before = {
        for (final t in [
          'programs',
          'routines',
          'routine_exercises',
          'workout_sessions',
          'set_entries',
        ])
          t: await rows(t),
      };

      final removed = await store.deleteProgram(made.id, withRoutines: true);
      expect(removed.routineNames, ['Push', 'Pull']);
      expect(store.programs, isEmpty);
      expect(store.routines.map((r) => r.id), ['legs', 'arms']);
      expect(await count('routine_exercises'), 4);
      expect(await count('workout_sessions'), 3, reason: 'no workout is deleted');
      expect(await count('set_entries'), 3);
      expect(
        {for (final r in await db.query('workout_sessions')) r['id']: r['routine_id']},
        {'w1': null, 'w2': null, 'w3': 'legs'},
      );

      await store.restore(removed);
      for (final MapEntry(:key, :value) in before.entries) {
        expect(await rows(key), value, reason: key);
      }
      expect(store.activeProgram?.id, made.id);
      expect(store.routines.map((r) => r.id).take(2), ['push', 'pull']);
    });

    test('Undo after another program started: only the newest runs', () async {
      final made = await store.createProgram('PPL', ['push'], now: _start);
      final removed = await store.deleteProgram(made.id, withRoutines: true);
      final other = await store.createProgram('Legs', [
        'legs',
      ], now: _start.add(const Duration(days: 1)));
      await store.restore(removed);
      expect(store.activeProgram?.id, other.id);
      expect(store.findProgram(made.id)!.archivedAt, _start.add(const Duration(days: 1)));
      expect(store.routinesIn(made.id).map((r) => r.id), ['push']);
    });

    test('a starter program installed is deleted the same way', () async {
      await programs.enroll(
        Program(
          id: 'starter',
          templateId: 'beg_full_body',
          name: 'Starter Full Body',
          startedAt: _start,
        ),
        [
          (Routine(id: 'fb-a', name: 'Full Body A', createdAt: _start), [_item('fb-a', 'fb-a-1')]),
        ],
      );
      await store.load();
      final removed = await store.deleteProgram('starter', withRoutines: true);
      expect(store.find('fb-a'), isNull);
      await store.restore(removed);
      expect(store.findProgram('starter')!.templateId, 'beg_full_body');
      expect(store.routinesIn('starter').single.id, 'fb-a');
    });

    test('an unknown program deletes nothing', () async {
      final removed = await programs.deleteForUndo('nope', withRoutines: true);
      expect(removed.program, isNull);
      expect(removed.routines, isEmpty);
      expect(await count('routines'), 4);
    });
  });
}
