// What the model is asked when a coach imports a PDF (src/coach/import.ts).
//
// [formatRules] is a TypeScript twin of the app's exercise-level rules
// (lib/services/ai_routine_prompt.dart, `AiRoutinePrompt.formatRules()`):
// every rule line of Plan with AI's prompt except the first, which describes
// the paste format's "routines"/"folder" container, with the app's values
// written in (RestLimits 15 to 900, MuscleGroups.all, EquipmentTypes.all).
// Keep the lines the same as the app's. The import's own container (days, or
// {"plan": false}) is stated by [importPrompt] itself.

import { type Exercise, muscleGroups } from '../mcp/library.ts';

export const formatRules: string[] = [
  `"sets" counts the working sets; "warmup_sets" (0 to 10) adds warm-ups before them.`,
  `"reps" is a number. For a range, put the low end in "reps" and the top in "reps_max".`,
  `"rest_seconds" is the rest after each set: 0 for none, else 15 to 900.`,
  `A timed hold: "reps": 0, "duration_seconds" and "tracking": "duration". Cardio: "reps": 0, "distance_m" and/or "duration_seconds", and "tracking": "cardio". Bodyweight reps: "tracking": "bodyweight".`,
  `Two or more exercises done back to back (a superset) share a number: "superset": 1, then 2 for the next group.`,
  `Optional: "rpe" (6 to 10) for how hard the last set should feel.`,
  `Leave weights out: the app fills them in from my history.`,
  `"muscle_group" is one of: Chest, Back, Legs, Shoulders, Arms, Core. "equipment" is one of: Barbell, Dumbbell, Machine, Cable, Bodyweight, Kettlebell, EZ bar, Band, Medicine ball, Exercise ball, Foam roller, Other.`,
  `Use these exercises from my app whenever one fits, spelled exactly as here. Any other exercise is added under the name you give it.`,
];

/**
 * The prompt sent with a coach's PDF: the answer's container, then
 * [formatRules], then every exercise of [library] by muscle (an API call has
 * room for the whole library, unlike a pasted prompt).
 */
export function importPrompt(library: Exercise[]): string {
  const byMuscle = new Map<string, Set<string>>();
  for (const e of library) {
    const muscle = (muscleGroups as readonly string[]).includes(e.muscleGroup) ? e.muscleGroup : 'Other';
    if (!byMuscle.has(muscle)) byMuscle.set(muscle, new Set());
    byMuscle.get(muscle)!.add(e.name);
  }
  const exercises = [...muscleGroups, 'Other']
    .filter((m) => byMuscle.has(m))
    .map((m) => `${m}: ${[...byMuscle.get(m)!].sort().join(', ')}`);
  return `The PDF is a training plan a coach wrote for a client. Read it (it may be scanned, and it may be in Arabic or another language) and write it in the workout app's format.

Answer with one JSON object and nothing else:

{
  "name": "Push Pull Legs",
  "daysPerWeek": 3,
  "days": [
    {
      "name": "Push",
      "exercises": [
        {"name": "Barbell Bench Press", "muscle_group": "Chest", "equipment": "Barbell", "sets": 3, "reps": 6, "reps_max": 10, "rest_seconds": 150, "warmup_sets": 1},
        {"name": "Plank", "muscle_group": "Core", "equipment": "Bodyweight", "sets": 3, "reps": 0, "duration_seconds": 45, "tracking": "duration", "rest_seconds": 60}
      ]
    }
  ]
}

If the PDF is not a training plan (a meal plan, a menu, an invoice, anything else), answer exactly {"plan": false}.

Rules for the JSON:
- "name" is the plan's name, and each day's "name" its own, in the language the PDF uses.
- One entry in "days" per workout day, in the order to do them. "daysPerWeek" is how many days a week the plan trains (1 to 7), or null when it doesn't say.
${formatRules.map((r) => `- ${r}`).join('\n')}

${exercises.join('\n')}
`;
}
