// The Routines tab's sections (hevy-reference H15): a section per program
// (running first), then per folder, then "My routines".
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/services/routine_sections.dart';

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
}
