// ProgramRepository (roadmap §4.13): enrolling writes the program and its
// days in one transaction, a second enroll ends the first, a failure rolls
// all of it back, deleting a program leaves its routines as the lifter's own
// (FK SET NULL), and a program with no routines left ends.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

final _start = DateTime(2026, 3, 1, 9);

Program _program(String id, {String template = 'beg_full_body', DateTime? at}) =>
    Program(id: id, templateId: template, name: 'Starter Full Body', startedAt: at ?? _start);

/// [count] days of program [prefix], each with one item per exercise.
List<ProgramDay> _days(String prefix, int count,
        {List<String> exercises = const ['seed-leg-press', 'seed-lat-pulldown']}) =>
    [
      for (var d = 0; d < count; d++)
        (
          Routine(id: '$prefix-day$d', name: 'Day $d', createdAt: DateTime(2020)),
          [
            for (var i = 0; i < exercises.length; i++)
              RoutineExercise(
                id: '$prefix-day$d-item$i',
                routineId: '$prefix-day$d',
                exerciseId: exercises[i],
                targetSets: 3,
                targetReps: 8,
                targetRepsMax: 12,
                targetWeight: 40,
                orderInRoutine: i,
                progression: ProgressionRule.doubleProgression,
              ),
          ],
        ),
    ];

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

  test('enroll creates the program and N days with program_day 0..N-1, items and all', () async {
    await routines.save(Routine(id: 'mine', name: 'Mine', createdAt: DateTime(2025)), const []);
    await programs.enroll(_program('p1'), _days('p1', 3));

    final active = await programs.active();
    expect(active?.id, 'p1');
    expect(active?.isActive, isTrue);
    final all = await routines.getAll();
    expect(all.map((r) => (r.id, r.programId, r.programDay)), [
      ('p1-day0', 'p1', 0),
      ('p1-day1', 'p1', 1),
      ('p1-day2', 'p1', 2),
      ('mine', null, null),
    ]);
    // Created a millisecond apart from the start, so newest-first lists
    // keep them in day order too; the lifter's routine moved down.
    expect(all.take(3).map((r) => r.createdAt.millisecondsSinceEpoch - _start.millisecondsSinceEpoch),
        [0, 1, 2]);
    expect(all.map((r) => r.position), [0, 1, 2, 3]);
    final items = await routines.getAllItemsByRoutine();
    expect(items['p1-day1']!.map((i) => (i.exerciseId, i.progression, i.targetRepsLabel)), [
      ('seed-leg-press', ProgressionRule.doubleProgression, '8–12'),
      ('seed-lat-pulldown', ProgressionRule.doubleProgression, '8–12'),
    ]);
  });

  test('a second enroll ends the first: one program runs, both keep their days', () async {
    await programs.enroll(_program('p1'), _days('p1', 2));
    final later = _start.add(const Duration(days: 30));
    await programs.enroll(_program('p2', template: 'int_ppl', at: later), _days('p2', 3));

    final all = await programs.getAll();
    expect(all.map((p) => (p.id, p.isActive)), [('p2', true), ('p1', false)], reason: 'newest first');
    expect(all.last.archivedAt, later, reason: 'ended as the new one started');
    expect((await programs.active())?.id, 'p2');
    expect(await count('routines'), 5);
    // The running program's days come first, the ended one's after them.
    expect((await routines.getAll()).map((r) => r.id),
        ['p2-day0', 'p2-day1', 'p2-day2', 'p1-day0', 'p1-day1']);
  });

  test('an old program that "started" after the new one still ends no earlier than it began',
      () async {
    final future = _start.add(const Duration(days: 2));
    await programs.enroll(_program('p1', at: future), _days('p1', 1));
    await programs.enroll(_program('p2'), _days('p2', 1));
    final p1 = (await programs.getAll()).firstWhere((p) => p.id == 'p1');
    // A millisecond after: one that ended at its start never ran
    // (Program.neverRan).
    expect(p1.archivedAt, future.add(const Duration(milliseconds: 1)),
        reason: 'the CHECK archived_at >= started_at');
    expect(p1.neverRan, isFalse);
  });

  test('a failure rolls everything back: the old program still runs, nothing half there',
      () async {
    await programs.enroll(_program('p1'), _days('p1', 2));
    final before = (await routines.getAll()).map((r) => (r.id, r.position)).toList();

    // Day 2's second item names an exercise that isn't in the library: the
    // foreign key fails after the program and two days were written.
    final broken = [
      ..._days('p2', 2),
      ..._days('p2-bad', 1, exercises: ['seed-leg-press', 'no-such-exercise']),
    ];
    await expectLater(programs.enroll(_program('p2', at: _start.add(const Duration(days: 1))), broken),
        throwsA(isA<DatabaseException>()));

    expect((await programs.getAll()).map((p) => (p.id, p.isActive)), [('p1', true)]);
    expect((await routines.getAll()).map((r) => (r.id, r.position)), before,
        reason: 'no new routine, and the old ones not moved');
    expect(await count('routine_exercises'), 4);
  });

  test('a CHECK failing midway rolls back too', () async {
    final days = _days('p1', 2);
    final bad = days[1].$2.first.copyWith(targetSets: 0);
    await expectLater(
        programs.enroll(_program('p1'), [days[0], (days[1].$1, [bad])]), throwsA(isA<DatabaseException>()));
    expect(await count('programs'), 0);
    expect(await count('routines'), 0);
    expect(await count('routine_exercises'), 0);
  });

  // The merge of main into p8: schema v6's rules hold for a program's days.
  test("v6's CHECKs: an item without reps, a time or a distance rolls back; a timed one fits",
      () async {
    final days = _days('p1', 2);
    final noMetric = days[1].$2.first.copyWith(targetReps: 0, targetRepsMax: () => null);
    await expectLater(programs.enroll(_program('p1'), [days[0], (days[1].$1, [noMetric])]),
        throwsA(isA<DatabaseException>()));
    expect([await count('programs'), await count('routines'), await count('routine_exercises')],
        [0, 0, 0]);

    final hold = noMetric.copyWith(targetDurationSeconds: () => 45);
    await programs.enroll(_program('p1'), [days[0], (days[1].$1, [hold])]);
    final stored = await routines.getItems(days[1].$1.id);
    expect(stored.single.toMap(), hold.toMap(), reason: 'reps 0 with 45 s');
  });

  test('a blank day name is refused before anything is written (Schema.dartChecks)', () async {
    final days = _days('p1', 2);
    final blank = (days[1].$1.copyWith(name: '   '), days[1].$2);
    await expectLater(programs.enroll(_program('p1'), [days[0], blank]), throwsArgumentError);
    expect([await count('programs'), await count('routines'), await count('routine_exercises')],
        [0, 0, 0]);
  });

  test("deleting a program row sets its routines' program_id to NULL (FK SET NULL)", () async {
    await programs.enroll(_program('p1'), _days('p1', 2));
    await programs.delete('p1');
    expect(await count('programs'), 0);
    final left = await routines.getAll();
    expect(left.map((r) => (r.id, r.programId)), [('p1-day0', null), ('p1-day1', null)]);
    expect(await count('routine_exercises'), 4, reason: 'the days are the lifter\'s own now');
  });

  test('end archives one program; endEmpty archives only a running one with no days left',
      () async {
    await programs.enroll(_program('p1'), _days('p1', 2));
    expect(await programs.endEmpty(at: _start.add(const Duration(days: 1))), 0,
        reason: 'it has days');
    await routines.delete('p1-day0');
    await routines.delete('p1-day1');
    expect(await programs.endEmpty(at: _start.add(const Duration(days: 2))), 1);
    final p1 = (await programs.getAll()).single;
    expect(p1.isActive, isFalse);
    expect(p1.archivedAt, _start.add(const Duration(days: 2)));

    await programs.enroll(_program('p2', at: _start.add(const Duration(days: 3))), _days('p2', 1));
    await programs.end('p2', at: _start.add(const Duration(days: 4)));
    expect(await programs.active(), isNull);
    await programs.end('p2', at: _start.add(const Duration(days: 9)));
    expect((await programs.getAll()).first.archivedAt, _start.add(const Duration(days: 4)),
        reason: 'ending an ended program changes nothing');
  });

  test('endAllButNewest: a second running program (a merged backup\'s) ends at the newer start',
      () async {
    await programs.enroll(_program('mine', at: _start.add(const Duration(days: 10))), _days('mine', 2));
    // As a merge adds it: a row the phone lacked, still running.
    await db.insert(ProgramRepository.table,
        _program('theirs', template: 'beg_dumbbell', at: _start).toMap());
    expect((await programs.getAll()).where((p) => p.isActive), hasLength(2));

    expect(await programs.endAllButNewest(), 1);
    final all = {for (final p in await programs.getAll()) p.id: p};
    expect(all['mine']!.isActive, isTrue, reason: 'the newest keeps running');
    expect(all['theirs']!.archivedAt, _start.add(const Duration(days: 10)),
        reason: 'ended when the newer one started');
    expect(await programs.endAllButNewest(), 0, reason: 'one running: nothing to do');

    // On a tie, the one active() picks (by id) keeps running.
    await programs.end('mine', at: _start.add(const Duration(days: 11)));
    await db.insert(ProgramRepository.table, _program('b', at: _start.add(const Duration(days: 20))).toMap());
    await db.insert(ProgramRepository.table, _program('a', at: _start.add(const Duration(days: 20))).toMap());
    final picked = await programs.active();
    expect(await programs.endAllButNewest(), 1);
    expect((await programs.active())?.id, picked?.id);
    expect(picked?.id, 'a');
  });

  group('RoutineStore', () {
    late RoutineStore store;
    setUp(() async {
      store = RoutineStore(routines);
      await store.load();
    });

    test('enroll, activeProgram, routinesIn and endProgram', () async {
      expect(store.activeProgram, isNull);
      await store.enroll(_program('p1'), _days('p1', 2));
      expect(store.activeProgram?.id, 'p1');
      expect(store.findProgram('p1')?.templateId, 'beg_full_body');
      expect(store.routinesIn('p1').map((r) => r.programDay), [0, 1]);
      expect(store.itemsFor('p1-day0'), hasLength(2));
      await store.endProgram('p1');
      expect(store.activeProgram, isNull);
      expect(store.programs.single.isActive, isFalse);
      expect(store.routinesIn('p1'), hasLength(2), reason: 'an ended program keeps its days');
    });

    test('deleting the last day of a program ends it', () async {
      await store.enroll(_program('p1'), _days('p1', 2));
      await store.delete('p1-day0');
      expect(store.activeProgram?.id, 'p1', reason: 'one day is left');
      await store.delete('p1-day1');
      expect(store.activeProgram, isNull);
      expect(store.programs.single.isActive, isFalse);
    });

    test("reorderProgram rewrites the days' program_day, as the rotation reads it", () async {
      await store.enroll(_program('p1'), _days('p1', 3));
      await store.save(Routine(id: 'mine', name: 'Mine', createdAt: DateTime(2026)), const []);
      final order = store.reorderProgram('p1', ['p1-day2', 'p1-day0', 'p1-day1']);
      // At once, before it is saved: the days swap places in the list.
      expect(store.routinesIn('p1').map((r) => r.id), ['p1-day2', 'p1-day0', 'p1-day1']);
      await order;
      expect(store.routinesIn('p1').map((r) => (r.id, r.programDay)),
          [('p1-day2', 0), ('p1-day0', 1), ('p1-day1', 2)]);
      final rows = await db.query('routines',
          columns: ['id', 'program_day'], where: 'program_id = ?', whereArgs: ['p1'], orderBy: 'program_day');
      expect(rows.map((r) => r['id']), ['p1-day2', 'p1-day0', 'p1-day1']);
      expect(store.routines.map((r) => r.id).last, 'mine', reason: "My workouts' day stays put");
      final mine = store.find('mine')!;
      expect((mine.programId, mine.programDay), (ProgramRepository.holdingId(null), 0));
    });

    test("reorderProgramDays puts days not listed after, and ignores other routines", () async {
      await store.enroll(_program('p1'), _days('p1', 3));
      await routines.reorderProgramDays('p1', ['p1-day1', 'nope']);
      final rows = await db.query('routines', columns: ['id', 'program_day'], orderBy: 'program_day');
      expect(rows.map((r) => (r['id'], r['program_day'])),
          [('p1-day1', 0), ('p1-day0', 1), ('p1-day2', 2)]);
    });

    test('load ends a second running program, so every screen sees one', () async {
      await store.enroll(_program('mine', at: _start.add(const Duration(days: 10))), _days('mine', 1));
      await db.insert(ProgramRepository.table, _program('theirs', at: _start).toMap());
      await routines.save(
          Routine(id: 'theirs-day0', name: 'Their day', createdAt: DateTime(2020), programId: 'theirs'),
          const []);
      await store.load();
      expect(store.programs.where((p) => p.isActive).map((p) => p.id), ['mine']);
      expect(store.activeProgram?.id, 'mine');
      expect(store.routinesIn('theirs').map((r) => r.id), ['theirs-day0'],
          reason: 'its days stay, now an ended program\'s');
    });

    test('a failed enroll leaves the store as it was and rethrows', () async {
      await store.enroll(_program('p1'), _days('p1', 1));
      final broken = _days('p2', 1, exercises: ['no-such-exercise']);
      await expectLater(store.enroll(_program('p2'), broken), throwsA(isA<DatabaseException>()));
      expect(store.activeProgram?.id, 'p1');
      expect(store.routines.map((r) => r.id), ['p1-day0']);
    });
  });
}
