// The lifter's folders (hevy-reference H15, §3.1; P7): New folder, Rename,
// Add routine, Delete and Move to folder, on `routines.folder` and the
// sections box. Every change is read back from a fresh store, so it is in
// the database, not only in memory.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/state/routine_folders.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

Routine r(String id, {String? folder}) =>
    Routine(id: id, name: id.toUpperCase(), createdAt: DateTime(2026), folder: folder);

RoutineExercise item(String routineId) => RoutineExercise(
    id: '$routineId-1',
    routineId: routineId,
    exerciseId: 'seed-back-squat',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0);

/// A repository whose folder writes fail.
class _FailingFolders extends RoutineRepository {
  _FailingFolders(super.db);

  @override
  Future<int> setFolder(Iterable<String> ids, String? folder, 
          {List<String>? order, Set<String> leaving = const {}}) async =>
      throw StateError('setFolder failed (test)');
}

void main() {
  late DatabaseHelper db;
  late RoutineStore store;
  late RoutineSectionsStore sections;
  late RoutineFolders folders;

  /// The routines as a fresh store reads them: (id, folder) in list order.
  Future<List<(String, String?)>> saved() async {
    final fresh = RoutineStore(RoutineRepository(db.db));
    await fresh.load();
    return [for (final x in fresh.routines) (x.id, x.folder)];
  }

  List<String> labels() => [
        for (final s in RoutineSection.group(store.routines, store.programs,
            folders: sections.keptFolders))
          s.label,
      ];

  setUp(() async {
    db = await openTestDatabase(library: bundledLibrary);
    store = RoutineStore(RoutineRepository(db.db));
    final box = await Hive.openBox<dynamic>('folders-${DateTime.now().microsecondsSinceEpoch}',
        bytes: Uint8List(0));
    addTearDown(box.close);
    sections = RoutineSectionsStore(box);
    folders = RoutineFolders(store, sections);
    // Saved last first: a new routine goes to the top.
    for (final x in [r('e'), r('d'), r('c'), r('b', folder: 'Summer'), r('a', folder: 'Summer')]) {
      await store.save(x, [item(x.id)]);
    }
    expect(await saved(), [('a', 'Summer'), ('b', 'Summer'), ('c', null), ('d', null), ('e', null)]);
  });

  test('New folder with routines moves them in, in list order, and keeps it', () async {
    final name = await folders.create('  Push   days ', ['e', 'c']);
    expect(name, 'Push days');
    expect(await saved(),
        [('a', 'Summer'), ('b', 'Summer'), ('c', 'Push days'), ('d', null), ('e', 'Push days')]);
    expect(labels(), ['Push days · 2', 'Summer · 2', 'My routines · 1']);
    expect(sections.keptFolders, {'Push days'});
  });

  test('New folder with none is kept empty, and shows A–Z among the others', () async {
    await folders.create('Arms', const []);
    expect(labels(), ['Arms · 0', 'Summer · 2', 'My routines · 3']);
    expect(folders.names, ['Arms', 'Summer']);
    expect(await saved(), [('a', 'Summer'), ('b', 'Summer'), ('c', null), ('d', null), ('e', null)],
        reason: 'no routine changed');
  });

  test('a name the rules refuse makes nothing', () async {
    expect(() => folders.create('summer', const ['c']), throwsArgumentError);
    expect(() => folders.create('My Routines', const []), throwsArgumentError);
    expect(() => folders.create('  ', const []), throwsArgumentError);
    expect(sections.length, 0);
    expect((await saved()).where((x) => x.$2 == null), hasLength(3));
  });

  test('Move to folder: at the end of it, or before the card it was dropped on', () async {
    await folders.move(['d'], 'Summer');
    expect(await saved(), [('a', 'Summer'), ('b', 'Summer'), ('d', 'Summer'), ('c', null), ('e', null)]);
    // Dropped on A: first in the folder.
    await folders.move(['e'], 'Summer', before: 'a');
    expect(await saved(),
        [('e', 'Summer'), ('a', 'Summer'), ('b', 'Summer'), ('d', 'Summer'), ('c', null)]);
    // Back to My routines: after its last routine.
    await folders.move(['a'], null);
    expect((await saved()).last, ('a', null));
    expect(store.routines.map((x) => x.id), ['e', 'b', 'd', 'c', 'a'], reason: 'the store agrees');
  });

  test("Move to folder's Undo puts each routine back in its folder at its place; one made since stays first",
      () async {
    final before = await saved();
    final moved = await folders.moveForUndo(['a', 'd'], 'Winter');
    expect([for (final (id, f) in await saved()) if (f == 'Winter') id], ['a', 'd']);
    await folders.putBack(moved);
    expect(await saved(), before, reason: 'its folder and its place');

    final again = await folders.moveForUndo(['c'], 'Summer');
    await store.save(r('f'), [item('f')]);
    await folders.putBack(again);
    expect(await saved(), [('f', null), ...before], reason: 'a routine made since stays first');
    await folders.putBack(again);
    expect(await saved(), [('f', null), ...before], reason: 'a second Undo changes nothing');
  });

  test('the folder the last routine leaves is kept, empty', () async {
    await folders.move(['a', 'b'], null);
    expect(labels(), ['Summer · 0', 'My routines · 5']);
    expect(sections.keptFolders, {'Summer'});
    // Into an empty folder: where the routine already is.
    await folders.move(['c'], 'Summer');
    expect((await saved()).firstWhere((x) => x.$1 == 'c'), ('c', 'Summer'));
    expect(labels(), ['Summer · 1', 'My routines · 4']);
  });

  test('deleting the last routine of a folder keeps the folder', () async {
    await folders.deleteRoutine(store.find('a')!);
    expect(labels(), ['Summer · 1', 'My routines · 3']);
    expect(sections.keptFolders, isEmpty, reason: 'one routine is still in it');
    await folders.deleteRoutine(store.find('b')!);
    expect(labels(), ['Summer · 0', 'My routines · 3']);
  });

  test('a folder made or filled here outlives its routines deleted elsewhere', () async {
    // The routine builder's Delete goes straight to the store.
    await folders.create('Legs', ['c']);
    await store.delete('c');
    expect(labels(), ['Legs · 0', 'Summer · 2', 'My routines · 2']);
    // Summer only routines named (as after a restore): kept once filled here.
    expect(sections.keptFolders, {'Legs'});
    await folders.move(['d'], 'Summer');
    expect(sections.keptFolders, {'Legs', 'Summer'});
    for (final id in ['a', 'b', 'd']) {
      await store.delete(id);
    }
    expect(labels(), ['Legs · 0', 'Summer · 0', 'My routines · 1']);
    // Back to My routines keeps nothing new.
    await folders.move(['e'], null);
    expect(sections.keptFolders, {'Legs', 'Summer'});
  });

  test('Rename moves its routines, its collapse state and its keeping', () async {
    await sections.setCollapsed(RoutineSection.folderKey('Summer'), true);
    expect(await folders.rename('Summer', 'Winter'), 'Winter');
    expect(await saved(), [('a', 'Winter'), ('b', 'Winter'), ('c', null), ('d', null), ('e', null)],
        reason: 'the order stays');
    expect(sections.isCollapsed(RoutineSection.folderKey('Winter')), isTrue);
    expect(sections.isCollapsed(RoutineSection.folderKey('Summer')), isFalse);

    expect(sections.keptFolders, {'Winter'}, reason: 'a folder renamed here is kept from then on');
    await folders.create('Empty', const []);
    await folders.rename('Empty', 'Still empty');
    expect(sections.keptFolders, {'Winter', 'Still empty'});
    expect(() => folders.rename('Winter', 'still EMPTY'), throwsArgumentError);
    // Only its case: allowed.
    expect(await folders.rename('Winter', 'WINTER'), 'WINTER');
    expect((await saved()).first, ('a', 'WINTER'));
  });

  test('Delete sends its routines to My routines and forgets the folder', () async {
    await sections.setCollapsed(RoutineSection.folderKey('Summer'), true);
    await folders.create('Arms', const []);
    expect(await folders.delete('Summer'), 2);
    expect(await saved(), [('c', null), ('d', null), ('e', null), ('a', null), ('b', null)]);
    expect(sections.toJson(), {'keptFolder:Arms': true}, reason: 'its collapse state went too');
    expect(await folders.delete('Arms'), 0);
    expect(sections.length, 0);
    expect(labels(), ['My routines · 5']);
  });

  group('Delete with Undo (UX round 1)', () {
    test('Undo files its routines back at their places, its place, collapse state and keeping as they were',
        () async {
      await folders.create('Arms', const []);
      await folders.create('Winter', ['d']);
      await folders.reorder(['Winter', 'Summer', 'Arms']);
      await sections.setCollapsed(RoutineSection.folderKey('Summer'), true);
      final before = await saved();
      final box = sections.toJson();

      final removed = await folders.deleteForUndo('Summer');
      expect(removed.routineIds, ['a', 'b']);
      expect(await saved(), [('c', null), ('d', 'Winter'), ('e', null), ('a', null), ('b', null)]);
      expect(folders.names, ['Winter', 'Arms']);

      await folders.restore(removed);
      expect(await saved(), before, reason: 'every routine in it again, at its place');
      expect(folders.names, ['Winter', 'Summer', 'Arms'], reason: 'its place among the folders');
      expect(sections.toJson(), box, reason: 'collapsed, kept and ordered as before');
      await folders.restore(removed);
      expect(await saved(), before, reason: 'a second Undo changes nothing');
    });

    test('an empty folder comes back kept; a routine deleted since stays deleted, one made since stays first',
        () async {
      await folders.create('Arms', const []);
      final empty = await folders.deleteForUndo('Arms');
      expect(folders.names, ['Summer']);
      await folders.restore(empty);
      expect(folders.names, ['Arms', 'Summer']);
      expect(sections.keptFolders, contains('Arms'));

      final summer = await folders.deleteForUndo('Summer');
      await store.delete('b');
      await store.save(r('f'), [item('f')]);
      await folders.restore(summer);
      expect(await saved(), [('f', null), ('a', 'Summer'), ('c', null), ('d', null), ('e', null)]);
    });
  });

  test("a program's days are never filed; its own routines are", () async {
    final library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
    final plan = await ProgramInstaller(routines: store, findExercise: (id) => library[id])
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    final day = plan.first;
    expect(store.isOwn(day), isFalse);
    expect(folders.movable.map((x) => x.id), ['a', 'b', 'c', 'd', 'e']);
    await folders.move([day.id, 'c'], 'Summer');
    expect(store.find(day.id)!.folder, isNull);
    expect(store.find('c')!.folder, 'Summer');
    expect(labels().first, 'Starter Full Body · 2');
  });

  test('a blank folder is refused before anything is written', () async {
    expect(() => RoutineRepository(db.db).setFolder(['a'], '   '), throwsArgumentError);
    expect((await saved()).first, ('a', 'Summer'));
  });

  test('a failed save puts the list back and rethrows', () async {
    final failing = RoutineStore(_FailingFolders(db.db));
    await failing.load();
    await expectLater(failing.moveToFolder(['c'], 'Summer'), throwsStateError);
    expect(failing.find('c')!.folder, isNull, reason: 'read back as saved');
    expect((await saved())[2], ('c', null));
  });

  test("Reorder folders: the lifter's order, kept through a rename and a delete", () async {
    await folders.create('Winter', ['c']);
    await folders.create('Arms', const []);
    expect(folders.names, ['Arms', 'Summer', 'Winter'], reason: 'A–Z until reordered');
    await folders.reorder(['Winter', 'Arms', 'Summer']);
    expect(folders.names, ['Winter', 'Arms', 'Summer']);
    expect(
        RoutineSection.group(store.routines, store.programs,
                folders: sections.keptFolders, folderOrder: sections.folderOrder)
            .map((s) => s.title),
        ['Winter', 'Arms', 'Summer', 'My routines']);
    await folders.rename('Arms', 'Biceps');
    expect(folders.names, ['Winter', 'Biceps', 'Summer']);
    await folders.delete('Winter');
    expect(folders.names, ['Biceps', 'Summer']);
    expect(sections.folderOrder, ['Biceps', 'Summer']);
    // A folder made since goes after the ordered ones.
    await folders.create('Abs', const []);
    expect(folders.names, ['Biceps', 'Summer', 'Abs']);
    await folders.reorder(const []);
    expect(folders.names, ['Abs', 'Biceps', 'Summer']);
  });

  test("what save saves is counted as the lifter's; a shared routine added isn't", () async {
    final count = store.saveCount;
    await store.addShared(r('shared'), [item('shared')]);
    expect(store.find('shared'), isNotNull);
    expect(store.saveCount, count, reason: 'not the builder\'s');
    expect(store.lastSavedId, 'a');
    await store.save(r('built'), [item('built')]);
    expect(store.saveCount, count + 1);
    expect(store.lastSavedId, 'built');
  });

  group('orderAfterMove', () {
    final list = [r('a', folder: 'F'), r('b'), r('c', folder: 'F'), r('d')];
    bool inF(Routine x) => x.folder == 'F';

    test('after the last of the target, keeping the movers in list order', () {
      expect(RoutineStore.orderAfterMove(list, {'d', 'b'}, inTarget: inF), ['a', 'c', 'b', 'd']);
    });

    test('before the routine dropped on, if it is in the target', () {
      expect(RoutineStore.orderAfterMove(list, {'d'}, inTarget: inF, before: 'a'), ['d', 'a', 'b', 'c']);
      expect(RoutineStore.orderAfterMove(list, {'d'}, inTarget: inF, before: 'b'), ['a', 'b', 'c', 'd'],
          reason: 'B is not in F: the end of F');
    });

    test('an empty target: nothing to reorder', () {
      expect(RoutineStore.orderAfterMove(list, {'b'}, inTarget: (x) => x.folder == 'G'), isNull);
    });
  });
}
