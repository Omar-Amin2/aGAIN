// The lifter's own programs ride on `programs.template_id` (no migration:
// P8's schema is frozen): `custom`, or `custom:N` with the days a week they
// chose. And what programs and new routines are called.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/services/routine_sections.dart';

Program _with(String template) =>
    Program(id: 'p', templateId: template, name: 'P', startedAt: DateTime(2026));

void main() {
  test('custom templates: days a week in, days a week out', () {
    expect(Program.customTemplate(), 'custom');
    expect(Program.customTemplate(daysPerWeek: 3), 'custom:3');
    for (var n = 1; n <= Program.maxDaysPerWeek; n++) {
      final p = _with(Program.customTemplate(daysPerWeek: n));
      expect((p.isCustom, p.daysPerWeek), (true, n));
    }
    expect((_with('custom').isCustom, _with('custom').daysPerWeek), (true, null));
    // A form this build doesn't know (a hand-edited or newer backup) reads as
    // the lifter's own with no days a week.
    for (final odd in ['custom:0', 'custom:8', 'custom:x', 'custom:']) {
      expect((_with(odd).isCustom, _with(odd).daysPerWeek), (true, null), reason: odd);
    }
  });

  test('no starter template reads as custom, and none of them has days a week', () {
    for (final t in StarterPrograms.all) {
      final p = _with(t.id);
      expect((p.isCustom, p.daysPerWeek), (false, null), reason: t.id);
    }
    expect(_with('customary').isCustom, isFalse);
  });

  test('ProgramNames: a name, at most 40 characters; any name, as programs may share one', () {
    expect(ProgramNames.problem('  '), 'Give the program a name.');
    expect(ProgramNames.problem('My workouts'), isNull, reason: 'My workouts is a program too');
    expect(ProgramNames.problem('x' * 40), isNull);
    expect(ProgramNames.problem('x' * 41), 'That name is too long.');
    expect(ProgramNames.problem('Push Pull Legs'), isNull);
    expect(ProgramNames.problem('Starter Full Body'), isNull, reason: 'programs may share a name');
  });

  test('RoutineNames: a name; new ones are "<base> N" with the first N free', () {
    expect(RoutineNames.problem(' '), 'Give the day a name.');
    expect(RoutineNames.problem('Push'), isNull);
    expect(RoutineNames.suggest('Routine', const []), 'Routine 1');
    expect(RoutineNames.suggest('Routine', const ['routine 1', 'Routine  2', 'Push']), 'Routine 3');
    expect(RoutineNames.suggest('Day', const ['Day 3'], from: 3), 'Day 4');
    expect(RoutineNames.suggest('Day', const ['Day 1'], from: 2), 'Day 2');
  });
}
