// Routines went (owner, 4 Dec): every routine is a program's day. A routine
// in no program is filed in one at each load (ProgramRepository.fileLoose):
// a folder's in a program of the folder's name, the rest in "My workouts".
// Nothing is copied or deleted, the programs it makes never ran (what runs
// and Up next don't change), and their ids come from the folder, so two
// phones make one program.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/up_next_pick.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

final _at = DateTime(2026, 12, 4, 9);

Routine _routine(String id, {String? folder, int created = 0}) =>
    Routine(id: id, name: 'Routine $id', createdAt: DateTime(2026, 1, 1).add(Duration(days: created)), folder: folder);

RoutineExercise _item(String routineId) => RoutineExercise(
      id: '$routineId-item',
      routineId: routineId,
      exerciseId: 'seed-leg-press',
      targetSets: 3,
      targetReps: 8,
      targetWeight: 40,
      orderInRoutine: 0,
    );

void main() {
  late Database db;
  late ProgramRepository programs;
  late RoutineRepository routines;

  setUp(() async {
    db = (await openTestDatabase()).db;
    programs = ProgramRepository(db);
    routines = RoutineRepository(db);
  });

  Future<int> count(String table) async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table'))!;

  Future<Map<String, (String?, int?, String?)>> rows() async => {
        for (final r in await routines.getAll()) r.id: (r.programId, r.programDay, r.folder),
      };

  /// Saved newest last: each goes to the top of the list, so the list reads
  /// [ids] backwards.
  Future<void> save(List<Routine> list) async {
    for (final r in list) {
      await routines.save(r, [_item(r.id)]);
    }
  }

  test("a folder's routines become a program of its name, the rest My workouts; nothing is copied", () async {
    await programs.enroll(
        Program(id: 'plan', templateId: 'beg_full_body', name: 'Starter Full Body', startedAt: DateTime(2026, 11)),
        [(_routine('plan-a'), const []), (_routine('plan-b'), const [])]);
    await save([
      _routine('d'),
      _routine('c', folder: 'Upper body'),
      _routine('b', folder: 'Upper body'),
      _routine('a'),
    ]);
    final items = await count(RoutineRepository.items);

    expect(await programs.fileLoose(mineName: 'My workouts', at: _at), 4);

    final upper = ProgramRepository.holdingId('Upper body');
    final mine = ProgramRepository.holdingId(null);
    expect(await rows(), {
      'plan-a': ('plan', 0, null),
      'plan-b': ('plan', 1, null),
      // In list order (a, b, c, d), each keeping its folder.
      'a': (mine, 0, null),
      'd': (mine, 1, null),
      'b': (upper, 0, 'Upper body'),
      'c': (upper, 1, 'Upper body'),
    });
    expect(await count(RoutineRepository.routines), 6);
    expect(await count(RoutineRepository.items), items);

    // The plan still runs; the new programs never ran, and say so.
    expect((await programs.active())?.id, 'plan');
    final made = {for (final p in await programs.getAll()) p.id: p};
    expect(made.length, 3);
    // As the tab had them, folders A–Z then My workouts: each a millisecond
    // older than the one above, as the list goes newest first.
    final before = _at.subtract(const Duration(milliseconds: 1));
    for (final (id, name, at) in [(upper, 'Upper body', _at), (mine, 'My workouts', before)]) {
      final p = made[id]!;
      expect((p.name, p.isActive, p.neverRan, p.isCustom), (name, false, true, true), reason: name);
      expect((p.startedAt, p.archivedAt), (at, at));
    }
    expect(made['plan']!.neverRan, isFalse);
    expect([for (final r in await routines.getAll()) r.id], ['plan-a', 'plan-b', 'b', 'c', 'a', 'd']);
  });

  test('with nothing in no program it writes nothing; one arriving later joins its program after the last day',
      () async {
    await save([_routine('b', folder: 'Upper body'), _routine('a', folder: 'Upper body')]);
    await programs.fileLoose(mineName: 'My workouts', at: _at);
    final before = await db.query(ProgramRepository.table);

    expect(await programs.fileLoose(mineName: 'My workouts'), 0);
    expect(await db.query(ProgramRepository.table), before);

    // As from an older version of the app on another phone, or a backup.
    await save([_routine('c', folder: 'Upper body', created: 5)]);
    expect(await programs.fileLoose(mineName: 'My workouts'), 1);
    expect((await rows())['c'], (ProgramRepository.holdingId('Upper body'), 2, 'Upper body'));
    expect(await count(ProgramRepository.table), 1);
  });

  test('a folder gets the same program on every phone, so sync merges them', () async {
    final other = (await openTestDatabase(own: true)).db;
    for (final d in [db, other]) {
      await RoutineRepository(d).save(_routine('x', folder: 'Legs'), const []);
      await ProgramRepository(d).fileLoose(mineName: 'My workouts', at: _at);
    }
    final here = await db.query(ProgramRepository.table, columns: ['id', 'name']);
    expect(await other.query(ProgramRepository.table, columns: ['id', 'name']), here);
    expect(here.single['id'], ProgramRepository.holdingId('Legs'));
    expect(ProgramRepository.holdingId('Legs'), isNot(ProgramRepository.holdingId('Arms')));
    expect(ProgramRepository.holdingId('Legs'), isNot(ProgramRepository.holdingId(null)));
    expect(ProgramRepository.holdingId('Legs', 2), isNot(ProgramRepository.holdingId('Legs')));
  });

  test("a program deleted is never made again under its id (a delete is final in the account): the next id is",
      () async {
    await save([_routine('a')]);
    await programs.fileLoose(mineName: 'My workouts', at: _at);
    final first = ProgramRepository.holdingId(null);
    await programs.delete(first);
    expect(await db.query('sync_tombstones', where: 'entity_id = ?', whereArgs: [first]), hasLength(1));
    expect((await rows())['a']!.$1, isNull, reason: 'ON DELETE SET NULL');

    expect(await programs.fileLoose(mineName: 'My workouts', at: _at), 1);
    final second = ProgramRepository.holdingId(null, 2);
    expect((await rows())['a'], (second, 0, null));
    expect([for (final p in await programs.getAll()) p.id], [second]);
  });

  test('Program.neverRan: ended the moment it began', () {
    final p = Program(id: 'p', templateId: 'custom', name: 'P', startedAt: _at);
    expect(p.neverRan, isFalse, reason: 'running');
    expect(p.copyWith(archivedAt: () => _at).neverRan, isTrue);
    expect(p.copyWith(archivedAt: () => _at.add(const Duration(days: 3))).neverRan, isFalse, reason: 'ended');
    final section = RoutineSection.group([_routine('a').copyWith(programId: () => 'p')],
        [p.copyWith(archivedAt: () => _at)]).single;
    expect(section.collapsedByDefault, isFalse, reason: 'the lifter\'s routines, filed, start open');
  });

  group('RoutineStore', () {
    late RoutineStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = RoutineStore(routines, programs: programs, prefs: await SharedPreferences.getInstance());
    });

    test('load files every routine in a program, and a new one is filed at its save', () async {
      await save([_routine('b', folder: 'Push'), _routine('a')]);
      await store.load();
      expect(store.routines.where((r) => r.programId == null), isEmpty);
      expect({for (final p in store.programs) p.name}, {'Push', 'My workouts'});
      expect(store.activeProgram, isNull, reason: 'nothing starts running');

      await store.save(_routine('c', created: 9), const []);
      expect(store.find('c')!.programId, ProgramRepository.holdingId(null));
      expect(store.routinesIn(ProgramRepository.holdingId(null)).map((r) => r.id), ['a', 'c']);
    });

    test("a program deleted with its days kept, then Undo: they're its days again, out of My workouts", () async {
      await store.enroll(
          Program(id: 'plan', templateId: 'beg_full_body', name: 'Starter Full Body', startedAt: DateTime(2026, 11)),
          [(_routine('plan-a'), const []), (_routine('plan-b'), const [])]);
      final removed = await store.deleteProgram('plan');
      // Filed at the load the delete ends with.
      expect(store.find('plan-a')!.programId, ProgramRepository.holdingId(null));

      await store.restore(removed);
      expect(store.activeProgram?.id, 'plan');
      expect(store.routinesIn('plan').map((r) => (r.id, r.programDay)), [('plan-a', 0), ('plan-b', 1)]);
      expect(store.routinesIn(ProgramRepository.holdingId(null)), isEmpty);
    });

    // Up next (owner, 4 Dec): the program running alone; with none, nothing.
    test("Up next is the running program's alone; with none running, nothing: not My workouts, a former "
        "folder's program or an ended one", () async {
      final history = HistoryStore(SessionRepository(db));
      await history.load();
      Set<String> withExercises() => {
            for (final r in store.routines)
              if (store.itemsFor(r.id).isNotEmpty) r.id,
          };
      await save([_routine('a'), _routine('f', folder: 'Push')]);
      await store.enroll(
          Program(id: 'old', templateId: 'beg_full_body', name: 'Old', startedAt: DateTime(2026, 10)),
          [(_routine('old-a'), [_item('old-a')])]);
      await store.endProgram('old', at: DateTime(2026, 10, 20));
      expect(store.activeProgram, isNull);
      expect(offeredNext(store, history, withExercises()), isNull);

      await store.enroll(
          Program(id: 'plan', templateId: 'beg_full_body', name: 'Plan', startedAt: DateTime(2026, 11)),
          [(_routine('plan-a'), [_item('plan-a')]), (_routine('plan-b'), [_item('plan-b')])]);
      expect(offeredNext(store, history, withExercises())?.routine.id, 'plan-a');
      // A day of another program the lifter picked (Change) is theirs to start.
      const pick = UpNextPick(routineId: 'a', programId: 'plan');
      expect(offeredNext(store, history, withExercises(), pick: pick)?.routine.id, 'a');

      // A running program whose days have no exercises: its first, to fill.
      await store.enroll(
          Program(id: 'bare', templateId: 'custom', name: 'Bare', startedAt: DateTime(2026, 11, 20)),
          [(_routine('bare-a'), const [])]);
      final next = offeredNext(store, history, withExercises());
      expect((next?.routine.id, next?.needsExercises), ('bare-a', true), reason: 'never another program\'s day');
    });

    // Fix 1 (owner, 4 Dec): a day taken out stays out.
    test("a day taken out of a former folder's program goes to My workouts and stays out at every load", () async {
      await save([_routine('a'), _routine('d', folder: 'Upper'), _routine('c', folder: 'Upper')]);
      await store.load();
      final upper = ProgramRepository.holdingId('Upper');
      final mine = ProgramRepository.holdingId(null);
      await store.updateProgram(store.findProgram(upper)!, ['c']);
      expect(store.routinesIn(upper).map((r) => r.id), ['c']);
      expect((store.find('d')!.programId, store.find('d')!.folder), (mine, null));
      for (var i = 0; i < 2; i++) {
        await store.load();
        expect(store.routinesIn(upper).map((r) => r.id), ['c'], reason: 'load $i');
        expect(store.routinesIn(mine).map((r) => r.id), ['a', 'd'], reason: 'load $i');
      }
      expect(store.itemsFor('d').single.exerciseId, 'seed-leg-press', reason: 'its exercises stay');
    });

    test('a day taken out of My workouts, where nothing comes after, is deleted: Recently deleted keeps it, '
        'and it never comes back on its own', () async {
      await save([_routine('a'), _routine('b')]);
      await store.load();
      final mine = store.findProgram(ProgramRepository.holdingId(null))!;
      expect(store.isMyWorkouts(mine), isTrue);
      await store.renameProgram(mine.id, 'Everything else');
      final renamed = store.findProgram(mine.id)!;
      expect(store.isMyWorkouts(renamed), isTrue, reason: 'renamed, it is still where routines go');
      await store.updateProgram(renamed, ['a']);
      expect(store.find('b'), isNull);
      expect(store.recentlyDeleted.map((d) => d.id), ['b']);
      await store.load();
      expect(store.find('b'), isNull);
      expect(store.routinesIn(mine.id).map((r) => r.id), ['a']);
      expect(store.isMyWorkouts(store.findProgram('nope')), isFalse);

      final (back, _) = await store.restoreDeleted(store.recentlyDeleted.single);
      expect(back!.programId, mine.id, reason: 'Restore puts it back in My workouts');
      expect(store.itemsFor(back.id).single.exerciseId, 'seed-leg-press');
    });

    // Fix 2 (owner, 4 Dec): a program deleted with its days kept isn't made again.
    test("a former folder's program deleted with its days kept: they go to My workouts in day order, it isn't "
        'made again at any load, and Undo puts all back, folders too', () async {
      await save([_routine('a'), _routine('d', folder: 'Upper'), _routine('c', folder: 'Upper')]);
      await store.load();
      final upper = ProgramRepository.holdingId('Upper');
      final mine = ProgramRepository.holdingId(null);
      // Filed at one load, the newest first: Upper's days are C, D.
      expect(store.routinesIn(upper).map((r) => r.id), ['c', 'd']);
      final removed = await store.deleteProgram(upper);
      for (var i = 0; i < 2; i++) {
        if (i > 0) await store.load();
        expect(store.findProgram(upper), isNull, reason: 'load $i');
        expect(store.programs.map((p) => p.name), ['My workouts'], reason: 'load $i');
        expect(store.routinesIn(mine).map((r) => r.id), ['a', 'c', 'd'], reason: 'load $i: in their day order');
      }
      expect(store.find('d')!.folder, isNull);

      await store.restore(removed);
      expect(store.routinesIn(upper).map((r) => (r.id, r.programDay, r.folder)),
          [('c', 0, 'Upper'), ('d', 1, 'Upper')]);
      expect(store.routinesIn(mine).map((r) => r.id), ['a']);
    });

    test("a plan deleted with its days kept: they go to My workouts, not to the folder's program they came from",
        () async {
      await save([_routine('d', folder: 'Upper'), _routine('c', folder: 'Upper')]);
      await store.load();
      final plan = await store.createProgram('Plan', ['d']);
      await store.deleteProgram(plan.id);
      expect(store.find('d')!.programId, ProgramRepository.holdingId(null));
      expect(store.routinesIn(ProgramRepository.holdingId('Upper')).map((r) => r.id), ['c']);
    });

    test('My workouts goes only with its days (DeleteProgramSheet): nothing is left to make it again; Recently '
        'deleted keeps them', () async {
      await save([_routine('a'), _routine('b')]);
      await store.load();
      await store.deleteProgram(ProgramRepository.holdingId(null), withRoutines: true);
      await store.load();
      expect(store.programs, isEmpty);
      expect(store.routines, isEmpty);
      expect(store.recentlyDeleted.map((d) => d.id).toSet(), {'a', 'b'});
    });

    test("a copy of the lifter's own is their next day; a plan's day's copy is the lifter's own, not the plan's",
        () async {
      await save([_routine('b', folder: 'Push'), _routine('a', folder: 'Push')]);
      await store.load();
      final push = ProgramRepository.holdingId('Push');
      final copy = await store.duplicate(store.find('a')!, now: _at);
      expect(store.routinesIn(push).map((r) => r.id), ['a', copy.id, 'b']);
      expect(store.itemsFor(copy.id).single.exerciseId, 'seed-leg-press');

      await store.enroll(
          Program(id: 'plan', templateId: 'beg_full_body', name: 'Starter Full Body', startedAt: DateTime(2026, 11)),
          [(_routine('plan-a'), [_item('plan-a')]), (_routine('plan-b'), const [])]);
      final planCopy = await store.duplicate(store.find('plan-a')!, now: _at);
      expect(store.routinesIn('plan').map((r) => r.id), ['plan-a', 'plan-b'], reason: "a coach's next version, "
          'or the plan ending, leaves it alone');
      expect(store.find(planCopy.id)!.programId, ProgramRepository.holdingId(null), reason: 'in My workouts');
    });
  });
}
