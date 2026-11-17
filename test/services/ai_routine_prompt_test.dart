// "Ask your AI" (owner, 12 Oct): the prompt a chat AI is given, and its
// answer read back by Add a shared routine, however the AI wraps it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/services/ai_routine_prompt.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  final starterId = StarterPrograms.all.first.exerciseIds.first;
  final library = [
    const Exercise(id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: 'Chest', equipmentType: 'Barbell'),
    const Exercise(id: 'seed-back-squat', name: 'Back Squat', muscleGroup: 'Legs', equipmentType: 'Barbell'),
    Exercise(id: starterId, name: 'Starter Lift', muscleGroup: 'Back', equipmentType: 'Dumbbell'),
    const Exercise(id: 'fedb-Obscure_Move', name: 'Obscure Move', muscleGroup: 'Arms', equipmentType: 'Cable'),
    const Exercise(id: 'fedb-In_A_Routine', name: 'Routine Move', muscleGroup: 'Shoulders', equipmentType: 'Cable'),
    const Exercise(id: 'mine-1', name: 'Landmine Press', muscleGroup: 'Shoulders', equipmentType: 'Barbell', isCustom: true),
    Exercise(
        id: 'mine-2', name: 'Old Hidden One', muscleGroup: 'Chest', equipmentType: 'Machine', isCustom: true,
        archivedAt: DateTime(2026)),
  ];

  String prompt({ExperienceLevel? level = ExperienceLevel.intermediate, WeightUnit unit = WeightUnit.kg}) =>
      AiRoutinePrompt.build(library: library, unit: unit, level: level, inRoutines: {'fedb-In_A_Routine'});

  test("the prompt names the core, starter plans', own and routines' exercises by muscle, nothing hidden", () {
    final text = prompt();
    expect(text, contains('Chest: Barbell Bench Press'));
    expect(text, contains('Legs: Back Squat'));
    expect(text, contains('Back: Starter Lift'));
    expect(text, contains('Shoulders: Landmine Press, Routine Move'), reason: 'sorted within a muscle');
    expect(text, isNot(contains('Obscure Move')), reason: 'the rest of the library would make it too long');
    expect(text, isNot(contains('Old Hidden One')));
    expect(text, contains('"format": "${SharedRoutine.format}"'));
    expect(text, contains('My training level: Intermediate.'));
    expect(text, contains('kilograms'));
    expect(prompt(level: null, unit: WeightUnit.lb), allOf(isNot(contains('training level')), contains('pounds')));
    expect(text, contains('Leave weights out'));
  });

  test("the prompt's own example reads back: a folder, a range, warm-ups and a timed hold", () {
    final block = RegExp(r'```json\n([\s\S]*?)```').firstMatch(prompt())!.group(1)!;
    final push = SharedRoutine.decodeAll(block).single;
    expect(push.name, 'Push');
    expect(push.folder, 'Push Pull Legs');
    final [bench, plank] = push.exercises;
    expect((bench.name, bench.sets, bench.reps, bench.repsMax, bench.restSeconds, bench.warmupSets),
        ('Barbell Bench Press', 3, 6, 10, 150, 1));
    expect((plank.reps, plank.durationSeconds, plank.tracking), (0, 45, ExerciseTracking.duration));
  });

  test('a chatty answer: words around a code block of three days, numbers written as text', () {
    const answer = '''
Great, here's a 3-day plan built around your dumbbells!

```json
{
  "format": "workout_tracker_routine",
  "folder": "Dumbbell 3-Day",
  "routines": [
    {"name": "Day A", "exercises": [
      {"name": "Barbell Bench Press", "muscle_group": "Chest", "equipment": "Barbell", "sets": "3", "reps": "8-12", "rest_seconds": "90"},
      {"name": "Plank", "muscle_group": "Core", "equipment": "Bodyweight", "sets": 3, "duration_seconds": 40, "tracking": "duration"}
    ]},
    {"name": "Day B", "exercises": [
      {"name": "Back Squat", "sets": 5, "reps": "5 to 8", "superset": "1"}
    ]},
    {"name": "Day C", "exercises": [
      {"name": "Goblet Squat", "muscle_group": "Legs", "equipment": "Dumbbell", "sets": 3, "reps": 10}
    ]}
  ]
}
```

Paste this into the app and let me know how the first week goes. Want a deload week too?''';
    final days = SharedRoutine.decodeAll(answer);
    expect([for (final d in days) d.name], ['Day A', 'Day B', 'Day C']);
    expect({for (final d in days) d.folder}, {'Dumbbell 3-Day'}, reason: 'each day takes the outer folder');
    final [bench, plank] = days.first.exercises;
    expect((bench.sets, bench.reps, bench.repsMax, bench.restSeconds), (3, 8, 12, 90));
    expect((plank.reps, plank.durationSeconds), (0, 40), reason: 'no reps on a hold reads as 0');
    final squat = days[1].exercises.single;
    expect((squat.reps, squat.repsMax, squat.supersetGroup), (5, 8, 1));
  });

  test('without a code block: one routine among words, a list of routines, or several blocks', () {
    const one = 'Sure! {"name": "Arms", "exercises": [{"name": "Dumbbell Bicep Curl", "sets": 3, "reps": 12}]} '
        'Enjoy {and good luck}.';
    expect(SharedRoutine.decodeAll(one).single.name, 'Arms', reason: 'no format or version: read as this version');

    const list = '[{"name": "Upper", "exercises": [{"name": "Overhead Press", "sets": 3, "reps": 8}]}, '
        '{"name": "Lower", "exercises": [{"name": "Leg Press", "sets": 3, "reps": 12}]}]';
    expect([for (final r in SharedRoutine.decodeAll(list)) r.name], ['Upper', 'Lower']);

    const blocks = 'Monday:\n```\n{"name": "Mon", "exercises": [{"name": "Back Squat", "sets": 3, "reps": 5}]}\n```\n'
        'Thursday:\n```json\n{"name": "Thu", "exercises": [{"name": "Lat Pulldown", "sets": 3, "reps": 10}]}\n```';
    expect([for (final r in SharedRoutine.decodeAll(blocks)) r.name], ['Mon', 'Thu']);
    expect(SharedRoutine.decode(blocks).name, 'Mon');
  });

  test('an answer with no routine in it, or another format, is refused with a reason', () {
    Matcher refused(String message) =>
        throwsA(isA<RoutineShareException>().having((e) => e.message, 'message', contains(message)));
    expect(() => SharedRoutine.decodeAll('I need to know your goal first. How many days a week?'),
        refused('No shared routine here'));
    expect(() => SharedRoutine.decodeAll('Here: ```json\n{"name": "Push"}\n```'), refused("isn't a shared routine"),
        reason: 'no exercises');
    expect(() => SharedRoutine.decodeAll('{"format": "hevy", "name": "Push", "exercises": [{"name": "Squat", "sets": 3, "reps": 5}]}'),
        refused("isn't a shared routine"));
    expect(() => SharedRoutine.decodeAll('{"name": "Push", "exercises": [{"name": "Squat", "sets": 3, "reps": "lots"}]}'),
        refused('damaged'));
  });

  group('formatRules (coach-4 T12)', () {
    test('the import prompt carries the app\'s format rules', () {
      final ts = File('functions/src/coach/import_prompt.ts').readAsStringSync();
      final rules = AiRoutinePrompt.formatRules();
      expect(rules, hasLength(9));
      for (final rule in rules) {
        expect(ts, contains('`$rule`'));
      }
    });

    test('no formatRules line names "routines" or "folder"', () {
      for (final rule in AiRoutinePrompt.formatRules()) {
        expect(rule, isNot(contains('"routines"')));
        expect(rule, isNot(contains('"folder"')));
      }
    });

    test('build still contains them, after its "routines" line', () {
      const first = '- One entry in "routines" per workout day, in the order to do them. '
          '"folder" is optional: the app files the routines together under that name.';
      final rules = [for (final r in AiRoutinePrompt.formatRules()) '- $r'].join('\n');
      expect(prompt(), contains('Rules for the JSON:\n$first\n$rules\n\n'));
      expect(prompt(), contains('"rest_seconds" is the rest after each set: 0 for none, else 15 to 900.'));
    });
  });
}
