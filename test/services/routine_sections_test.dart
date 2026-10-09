// The Routines tab's sections (hevy-reference H15): a section per program
// (running first), then per folder, then "My routines".
import 'dart:convert';
import 'dart:io';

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
}
