import '../config/app_info.dart';
import '../config/rest_limits.dart';
import '../data/starter_programs.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../utils/units.dart';
import 'routine_share.dart';

/// Plan with AI's "Copy & paste" (was "Ask your AI", owner, 12 Oct: "people can connect their AI to the app to
/// create their workouts instead of manually doing it"): the words the
/// lifter copies into any chat AI (ChatGPT, Claude, Gemini). The AI asks
/// what they want, then answers with routines as the routine-share
/// format's JSON, which Add a shared routine reads from the pasted answer
/// ([SharedRoutine.decodeAll]: in a code block or among other words). No
/// account, key or server, so it is free.
///
/// It names, grouped by muscle, the exercises an AI should reach for
/// ([listed]): the core ones, the starter plans', the lifter's own and
/// those in their routines, so the names it writes match. The whole
/// library (866) would make the prompt too long to paste; any other name
/// still matches a library exercise when the importer is sure of it, else
/// it is added as the lifter's own, as the add sheet shows before Add.
class AiRoutinePrompt {
  AiRoutinePrompt._();

  /// The prompt for [library] (every exercise on this phone), in the
  /// lifter's [unit], with their [level] when they picked one; [inRoutines]
  /// are the exercises the lifter's routines use.
  static String build({
    required List<Exercise> library,
    required WeightUnit unit,
    ExperienceLevel? level,
    Set<String> inRoutines = const {},
  }) {
    final named = listed(library, inRoutines: inRoutines);
    final byMuscle = <String, List<String>>{};
    for (final e in named) {
      (byMuscle[MuscleGroups.all.contains(e.muscleGroup) ? e.muscleGroup : 'Other'] ??= []).add(e.name);
    }
    final exercises = [
      for (final muscle in [...MuscleGroups.all, 'Other'])
        if (byMuscle[muscle] case final names?) '$muscle: ${(names.toSet().toList()..sort()).join(', ')}',
    ];
    final about = [
      if (level != null) 'My training level: ${level.label}.',
      'I weigh things in ${unit == WeightUnit.kg ? 'kilograms' : 'pounds'}.',
    ].join(' ');
    return '''
I use the workout app ${AppInfo.name}. Help me plan routines for it, then write them in the app's format so I can paste them in.

First ask me what you need to know (my goal, how many days a week, how long a workout can be, my equipment, any injuries) unless I have already said. $about Talk with me in the language I write in, but keep the format below as it is.

When we agree on the plan, write it as one code block of JSON like this:

```json
{
  "format": "${SharedRoutine.format}",
  "version": ${SharedRoutine.version},
  "folder": "Push Pull Legs",
  "routines": [
    {
      "name": "Push",
      "exercises": [
        {"name": "Barbell Bench Press", "muscle_group": "Chest", "equipment": "Barbell", "sets": 3, "reps": 6, "reps_max": 10, "rest_seconds": 150, "warmup_sets": 1},
        {"name": "Plank", "muscle_group": "Core", "equipment": "Bodyweight", "sets": 3, "reps": 0, "duration_seconds": 45, "tracking": "duration", "rest_seconds": 60}
      ]
    }
  ]
}
```

Rules for the JSON:
- One entry in "routines" per workout day, in the order to do them. "folder" is optional: the app files the routines together under that name.
${[for (final rule in formatRules()) '- $rule'].join('\n')}

${exercises.join('\n')}

I will copy your whole answer and paste it into ${AppInfo.name} (Routines › Create › Plan with AI › Copy & paste › Paste the answer), which shows the routines and adds them.''';
  }

  /// The rules for each exercise's JSON, every rule of [build] but its
  /// first (which describes the paste's "routines" and "folder"), with the
  /// app's values written in. A coach's PDF import asks for the same
  /// (functions/src/coach/import_prompt.ts `formatRules`, kept equal by a
  /// test), under a container of its own.
  static List<String> formatRules() => [
    '"sets" counts the working sets; "warmup_sets" (0 to 10) adds warm-ups before them.',
    '"reps" is a number. For a range, put the low end in "reps" and the top in "reps_max".',
    '"rest_seconds" is the rest after each set: 0 for none, else ${RestLimits.min} to ${RestLimits.max}.',
    'A timed hold: "reps": 0, "duration_seconds" and "tracking": "duration". Cardio: "reps": 0, "distance_m" and/or "duration_seconds", and "tracking": "cardio". Bodyweight reps: "tracking": "bodyweight".',
    'Two or more exercises done back to back (a superset) share a number: "superset": 1, then 2 for the next group.',
    'Optional: "rpe" (6 to 10) for how hard the last set should feel.',
    'Leave weights out: the app fills them in from my history.',
    '"muscle_group" is one of: ${MuscleGroups.all.join(', ')}. "equipment" is one of: ${EquipmentTypes.all.join(', ')}.',
    'Use these exercises from my app whenever one fits, spelled exactly as here. Any other exercise is added under the name you give it.',
  ];

  /// The exercises the prompt names: the core library (`seed-`), every
  /// starter plan's, the lifter's own and [inRoutines], hidden ones left
  /// out.
  static List<Exercise> listed(List<Exercise> library, {Set<String> inRoutines = const {}}) {
    final starter = {for (final program in StarterPrograms.all) ...program.exerciseIds};
    return [
      for (final e in library)
        if (!e.isArchived &&
            (e.id.startsWith('seed-') || e.isCustom || starter.contains(e.id) || inRoutines.contains(e.id)))
          e,
    ];
  }
}
