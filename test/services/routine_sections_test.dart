// The Routines tab's sections (hevy-reference H15): a section per program
// (running first), then per folder (A–Z, kept empty ones too), then "My
// routines"; folder names; the box's kept folders.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';

Routine r(String id, {String? program, int? day, String? folder}) => Routine(
    id: id, name: id, createdAt: DateTime(2026), programId: program, programDay: day, folder: folder);

final running = Program(id: 'run', templateId: 'beg_full_body', name: 'Starter Full Body',
    startedAt: DateTime(2026, 2));
final ended = Program(id: 'old', templateId: 'ppl', name: 'Push Pull Legs',
    startedAt: DateTime(2026, 1), archivedAt: DateTime(2026, 2));

void main() {
  test('programs first (running, then ended), then folders, then My routines', () {
    final sections = RoutineSection.group([
      r('old-0', program: 'old', day: 0),
      r('a', program: 'run', day: 0),
      r('mine-1'),
      r('arms', folder: 'Arms'),
      r('b', program: 'run', day: 1),
      r('summer', folder: 'Summer'),
      r('mine-2'),
      r('arms-2', folder: 'Arms'),
    ], [running, ended]);

    expect([for (final s in sections) s.label], [
      'Starter Full Body · 2',
      'Push Pull Legs · 1',
      'Arms · 2',
      'Summer · 1',
      'My routines · 2',
    ]);
    expect([for (final s in sections) s.kind], [
      RoutineSectionKind.program,
      RoutineSectionKind.program,
      RoutineSectionKind.folder,
      RoutineSectionKind.folder,
      RoutineSectionKind.mine,
    ]);
    expect(sections.first.routines.map((x) => x.id), ['a', 'b']);
    expect(sections.first.program, running);
    expect(sections[2].routines.map((x) => x.id), ['arms', 'arms-2'], reason: 'list order');
    expect(sections.last.routines.map((x) => x.id), ['mine-1', 'mine-2']);
  });

  test("a program's days go by program_day", () {
    final sections =
        RoutineSection.group([r('b', program: 'run', day: 1), r('a', program: 'run', day: 0)], [running]);
    expect(sections.single.routines.map((x) => x.id), ['a', 'b']);
  });

  test('a program day stays with its program whatever its folder; an unknown program is mine', () {
    final sections = RoutineSection.group([
      r('a', program: 'run', day: 0, folder: 'Arms'),
      r('orphan', program: 'gone', day: 0),
    ], [running]);
    expect([for (final s in sections) s.label], ['Starter Full Body · 1', 'My routines · 1']);
  });

  test('no My routines section without routines of its own; nothing for nothing', () {
    expect(RoutineSection.group([r('a', program: 'run', day: 0)], [running]).map((s) => s.title),
        ['Starter Full Body']);
    expect(RoutineSection.group(const [], [running]), isEmpty);
  });

  test('keys are stable; an ended program starts collapsed, nothing else does', () {
    final sections = RoutineSection.group(
        [r('a', program: 'run', day: 0), r('x', program: 'old', day: 0), r('f', folder: 'Arms'), r('m')],
        [running, ended]);
    expect([for (final s in sections) s.key], ['program:run', 'program:old', 'folder:Arms', 'mine']);
    expect([for (final s in sections) s.collapsedByDefault], [false, true, false, false]);
    final long = 'x' * 300;
    expect(RoutineSection.folderKey(long), RoutineSection.folderKey(long));
    expect(RoutineSection.folderKey(long).length, lessThan(255));
    expect(RoutineSection.folderKey(long), isNot(RoutineSection.folderKey('${'x' * 299}y')));
    expect(RoutineSection.keysFor([r('a', program: 'run', day: 0)], [running]),
        {'program:run', 'mine'});
  });

  group('folder keys fit a Hive key: 255 UTF-8 bytes', () {
    int bytes(String s) => utf8.encode(s).length;

    test('measured in bytes, not characters', () {
      final ascii = 'x' * RoutineSection.maxFolderKeyBytes;
      expect(RoutineSection.folderKey(ascii), 'folder:$ascii', reason: '200 bytes: kept');
      // 125 Arabic letters: 125 characters, 250 bytes.
      final arabic = 'ت' * 125;
      expect(arabic.length, 125);
      final key = RoutineSection.folderKey(arabic);
      expect(key, startsWith('folder:#'), reason: 'hashed: 257 bytes as it is');
      expect(bytes(key), lessThanOrEqualTo(255));
      expect(RoutineSection.folderKey('ت' * 100), 'folder:${'ت' * 100}', reason: '200 bytes: kept');
      // Emoji are four bytes (two UTF-16 units) each.
      final emoji = '💪' * 60;
      expect(emoji.length, 120);
      expect(RoutineSection.folderKey(emoji), startsWith('folder:#'));
      expect(RoutineSection.folderKey(emoji), isNot(RoutineSection.folderKey('💪' * 61)));
      expect(RoutineSectionsStore.fits('folder:$arabic'), isFalse);
      expect(RoutineSectionsStore.fits(key), isTrue);
    });

    test('a long Arabic folder survives the box closing and opening again', () async {
      final dir = await Directory.systemTemp.createTemp('wt_sections_keys');
      addTearDown(() => dir.delete(recursive: true));
      final folder = 'تمارين الصدر والكتفين ' * 7;
      expect(bytes('folder:$folder'), greaterThan(255), reason: 'what used to break the box');
      var box = await Hive.openBox<dynamic>('sections_keys', path: dir.path);
      var store = RoutineSectionsStore(box);
      await store.setCollapsed(RoutineSection.folderKey(folder), true);
      await store.setCollapsed(RoutineSection.mineKey, true);
      await store.setCollapsed('folder:$folder', true);
      expect(store.length, 2, reason: "a key that doesn't fit is never written");
      await box.close();

      box = await Hive.openBox<dynamic>('sections_keys', path: dir.path);
      addTearDown(box.close);
      store = RoutineSectionsStore(box);
      expect(store.isCollapsed(RoutineSection.folderKey(folder)), isTrue);
      expect(store.isCollapsed(RoutineSection.mineKey), isTrue, reason: 'the others too');
    });

    test("a backup's key too long for Hive is left out, not written", () {
      final long = 'folder:${'ت' * 125}';
      expect(RoutineSectionsStore.parse({long: true, 'mine': false}), {'mine': false});
    });
  });

  group('folders (P7)', () {
    test('A–Z whatever the list order, case not counting', () {
      final sections = RoutineSection.group([
        r('s', folder: 'Summer'),
        r('m'),
        r('b', folder: 'arms'),
        r('a', folder: 'Back'),
        r('p', program: 'run', day: 0, folder: 'Aardvark'),
      ], [running]);
      expect([for (final s in sections) s.label],
          ['Starter Full Body · 1', 'arms · 1', 'Back · 1', 'Summer · 1', 'My routines · 1'],
          reason: "a program day's folder makes no folder");
    });

    test('a kept folder with no routines is a section of its own, empty', () {
      final sections = RoutineSection.group([r('a', folder: 'Legs'), r('m')], const [],
          folders: {'Arms', 'Legs'});
      expect([for (final s in sections) s.label], ['Arms · 0', 'Legs · 1', 'My routines · 1']);
      expect(sections.first.isEmpty, isTrue);
      expect(sections.first.kind, RoutineSectionKind.folder);
      // Only empty folders, no routines: still shown, with My routines to
      // drag one back to.
      expect([for (final s in RoutineSection.group(const [], const [], folders: {'Arms'})) s.label],
          ['Arms · 0', 'My routines · 0']);
      expect(RoutineSection.keysFor(const [], const [], folders: {'Arms'}), {'folder:Arms', 'mine'});
    });

    test('My routines stays while there is a folder, empty once all are filed', () {
      final filed = RoutineSection.group([r('a', folder: 'Summer'), r('b', folder: 'Summer')], const []);
      expect([for (final s in filed) s.label], ['Summer · 2', 'My routines · 0']);
      expect(filed.last.isEmpty, isTrue);
      expect(filed.last.takesRoutines, isTrue);
      // No folder and none of the lifter's own: no My routines, as before.
      expect(RoutineSection.group([r('p', program: 'run', day: 0)], [running]).map((s) => s.kind),
          [RoutineSectionKind.program]);
    });

    test('what a section takes: folders and My routines, never a program', () {
      final sections =
          RoutineSection.group([r('a', program: 'run', day: 0), r('f', folder: 'Arms'), r('m')], [running]);
      expect([for (final s in sections) s.takesRoutines], [false, true, true]);
      expect([for (final s in sections) s.folder], [null, 'Arms', null]);
    });
  });

  group('folder names', () {
    test('cleaned: trimmed, one space between words', () {
      expect(FolderNames.clean('  Push   day \t A '), 'Push day A');
    });

    test('a name is needed, "My routines" is taken, and so is a folder in any case', () {
      const folders = ['Summer', 'Upper body'];
      expect(FolderNames.problem('   ', folders), 'Give the folder a name.');
      expect(FolderNames.problem('my Routines', folders), contains('holds the routines in no folder'));
      expect(FolderNames.problem('summer', folders), 'You already have a folder called "Summer".');
      expect(FolderNames.problem(' upper  BODY ', folders), contains('"Upper body"'));
      expect(FolderNames.problem('Winter', folders), isNull);
      // Renaming: its own name, in another case too, is fine.
      expect(FolderNames.problem('SUMMER', folders, renaming: 'Summer'), isNull);
      expect(FolderNames.problem('Upper body', folders, renaming: 'Summer'), isNotNull);
    });

    test('at most 40 characters and a key-sized number of bytes', () {
      expect(FolderNames.problem('x' * FolderNames.maxLength, const []), isNull);
      expect(FolderNames.problem('x' * (FolderNames.maxLength + 1), const []), 'That name is too long.');
      // An emoji is one character (two UTF-16 units, four bytes): 40 of
      // them are 160 bytes, a key as it is.
      expect(FolderNames.problem('💪' * 40, const []), isNull);
      expect(RoutineSection.folderKey('💪' * 40), 'folder:${'💪' * 40}');
      expect(FolderNames.problem('💪' * 41, const []), 'That name is too long.');
      final arabic = 'ت' * 40;
      expect(FolderNames.problem(arabic, const []), isNull);
      expect(RoutineSection.folderKey(arabic), 'folder:$arabic', reason: 'kept as it is, not hashed');
    });

    test('A–Z order ignores case, then keeps one order for both spellings', () {
      expect((['b', 'B', 'a', 'C']..sort(FolderNames.compare)), ['a', 'B', 'b', 'C']);
    });
  });

  group('kept folders in the box', () {
    Future<RoutineSectionsStore> open() async {
      final box = await Hive.openBox<dynamic>('kept-${DateTime.now().microsecondsSinceEpoch}',
          bytes: Uint8List(0));
      addTearDown(box.close);
      return RoutineSectionsStore(box);
    }

    test('kept until forgotten; a backup carries them as bool entries', () async {
      final store = await open();
      expect(await store.keepFolder('Arms'), isTrue);
      await store.keepFolder('Arms');
      expect(store.keptFolders, {'Arms'});
      expect(store.toJson(), {'keptFolder:Arms': true});
      expect(RoutineSectionsStore.parse(store.toJson()), {'keptFolder:Arms': true});
      await store.forgetFolder('Arms');
      expect(store.keptFolders, isEmpty);
      expect(store.length, 0);
      // A name whose entry wouldn't fit a Hive key isn't kept.
      expect(await store.keepFolder('ت' * 130), isFalse);
      expect(store.length, 0);
    });

    test('prune keeps kept folders and their collapse state, even with no routines', () async {
      final store = await open();
      await store.keepFolder('Arms');
      await store.setCollapsed(RoutineSection.folderKey('Arms'), true);
      await store.setCollapsed(RoutineSection.folderKey('Gone'), true);
      await store.setCollapsed(RoutineSection.mineKey, true);
      expect(await store.prune(RoutineSection.keysFor([r('m')], const [])), 1);
      expect(store.keptFolders, {'Arms'});
      expect(store.isCollapsed('folder:Arms'), isTrue);
      expect(store.isCollapsed('folder:Gone'), isFalse);
      expect(store.isCollapsed('mine'), isTrue);
    });

    test('a choice moves with a rename', () async {
      final store = await open();
      await store.setCollapsed('folder:Summer', true);
      await store.moveChoice('folder:Summer', 'folder:Winter');
      expect(store.toJson(), {'folder:Winter': true});
      await store.moveChoice('folder:Nothing', 'folder:Spring');
      expect(store.toJson(), {'folder:Winter': true}, reason: 'no choice, nothing to move');
    });
  });

  group("the lifter's folder order (Reorder folders)", () {
    Future<RoutineSectionsStore> open() async {
      final box = await Hive.openBox<dynamic>('order-${DateTime.now().microsecondsSinceEpoch}',
          bytes: Uint8List(0));
      addTearDown(box.close);
      return RoutineSectionsStore(box);
    }

    test('kept as bool entries, so a backup carries it unchanged; none is A–Z', () async {
      final store = await open();
      expect(store.folderOrder, isEmpty);
      await store.setFolderOrder(['Winter', 'Arms: day 1', 'Summer']);
      expect(store.folderOrder, ['Winter', 'Arms: day 1', 'Summer'], reason: 'a colon in a name too');
      expect(store.toJson(),
          {'folderAt:0:Winter': true, 'folderAt:1:Arms: day 1': true, 'folderAt:2:Summer': true});
      expect(RoutineSectionsStore.parse(store.toJson()), store.toJson());
      // Set again: the old places go.
      await store.setFolderOrder(['Summer', 'Winter']);
      expect(store.folderOrder, ['Summer', 'Winter']);
      expect(store.length, 2);
      await store.setFolderOrder(const []);
      expect(store.folderOrder, isEmpty);
      expect(store.length, 0);
    });

    test('a rename keeps its place, a delete leaves the order', () async {
      final store = await open();
      await store.setFolderOrder(['Winter', 'Summer', 'Arms']);
      await store.moveInOrder('Summer', 'Beach');
      expect(store.folderOrder, ['Winter', 'Beach', 'Arms']);
      await store.moveInOrder('Winter', null);
      expect(store.folderOrder, ['Beach', 'Arms']);
      await store.moveInOrder('Nowhere', 'X');
      expect(store.folderOrder, ['Beach', 'Arms'], reason: 'not in it, nothing changes');
    });

    test('prune keeps the places of folders there are, kept or filed', () async {
      final store = await open();
      await store.keepFolder('Empty');
      await store.setFolderOrder(['Gone', 'Summer', 'Empty']);
      await store.prune(RoutineSection.keysFor([r('a', folder: 'Summer')], const []));
      expect(store.folderOrder, ['Summer', 'Empty']);
    });

    test("a merged backup's order never mixes into this phone's", () async {
      final store = await open();
      await store.setFolderOrder(['B', 'A']);
      expect(await store.addMissing({'folderAt:0:A': true, 'folderAt:1:B': true, 'folder:A': true}), 1);
      expect(store.folderOrder, ['B', 'A']);
      // A phone with no order takes the backup's.
      final fresh = await open();
      await fresh.addMissing({'folderAt:0:A': true, 'folderAt:1:B': true});
      expect(fresh.folderOrder, ['A', 'B']);
      // Read twice over (a hand-edited box), a folder keeps its first place.
      await fresh.addMissing({'folderAt:5:A': true, 'folderAt:x:C': true});
      expect(fresh.folderOrder, ['A', 'B']);
    });

    test('the sections follow it; folders it lacks go after them, A–Z', () {
      final routines = [r('a', folder: 'Arms'), r('b', folder: 'Back'), r('c', folder: 'Core'), r('m')];
      List<String> labels(List<String> order) => [
            for (final s in RoutineSection.group(routines, const [], folderOrder: order)) s.title,
          ];
      expect(labels(const []), ['Arms', 'Back', 'Core', 'My routines']);
      expect(labels(['Core', 'Arms']), ['Core', 'Arms', 'Back', 'My routines']);
      expect(labels(['Gone', 'Back']), ['Back', 'Arms', 'Core', 'My routines']);
      expect(FolderNames.ordered(['b', 'A', 'c'], ['c']), ['c', 'A', 'b']);
    });
  });
}
