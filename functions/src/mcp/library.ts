// The exercises an AI can put in a routine: the app's bundled library (the
// same ids on every phone, assets/data/exercises.json and the 10 seeds of
// lib/db/seed_data.dart) and the lifter's own, read from their synced
// copy. Library ids start with `seed-`, `fedb-` or `again-`; the lifter's are UUIDs.

export const muscleGroups = ['Chest', 'Back', 'Legs', 'Shoulders', 'Arms', 'Core'] as const;

export const equipmentTypes = [
  'Barbell', 'Dumbbell', 'Machine', 'Cable', 'Bodyweight', 'Kettlebell', 'EZ bar', 'Band', 'Medicine ball',
  'Exercise ball', 'Foam roller', 'Other',
] as const;

/** How a set of the exercise is logged (the app's ExerciseTracking). */
export const trackings = ['weightReps', 'bodyweight', 'assisted', 'duration', 'cardio'] as const;
export type Tracking = (typeof trackings)[number];

export interface Exercise {
  id: string;
  name: string;
  muscleGroup: string;
  equipment: string;
  tracking: Tracking;
  /** The lifter's own (not the bundled library). */
  custom: boolean;
}

/** lib/db/seed_data.dart: on every phone since the first build. */
export const seedExercises: Exercise[] = [
  ['seed-bench-press', 'Barbell Bench Press', 'Chest', 'Barbell'],
  ['seed-chest-press-machine', 'Chest Press Machine', 'Chest', 'Machine'],
  ['seed-lat-pulldown', 'Lat Pulldown', 'Back', 'Machine'],
  ['seed-seated-cable-row', 'Seated Cable Row', 'Back', 'Cable'],
  ['seed-back-squat', 'Back Squat', 'Legs', 'Barbell'],
  ['seed-leg-press', 'Leg Press', 'Legs', 'Machine'],
  ['seed-overhead-press', 'Overhead Press', 'Shoulders', 'Barbell'],
  ['seed-bicep-curl', 'Dumbbell Bicep Curl', 'Arms', 'Dumbbell'],
  ['seed-tricep-pushdown', 'Tricep Pushdown', 'Arms', 'Cable'],
  ['seed-cable-crunch', 'Cable Crunch', 'Core', 'Cable'],
].map(([id, name, muscleGroup, equipment]) => ({ id, name, muscleGroup, equipment, tracking: 'weightReps', custom: false }));

export function isTracking(v: unknown): v is Tracking {
  return typeof v === 'string' && (trackings as readonly string[]).includes(v);
}

/** The bundled library from the asset's JSON (`{"exercises": [...]}`), seeds first. */
export function bundledLibrary(asset: unknown): Exercise[] {
  const list = (asset as { exercises?: unknown })?.exercises;
  if (!Array.isArray(list)) throw new Error('Not the exercise library asset');
  const out = [...seedExercises];
  const seen = new Set(out.map((e) => e.id));
  for (const raw of list) {
    const e = raw as Record<string, unknown>;
    if (typeof e.id !== 'string' || typeof e.name !== 'string' || seen.has(e.id)) continue;
    seen.add(e.id);
    out.push({
      id: e.id,
      name: e.name,
      muscleGroup: typeof e.muscle === 'string' ? e.muscle : 'Other',
      equipment: typeof e.equipment === 'string' ? e.equipment : 'Other',
      tracking: isTracking(e.tracking) ? e.tracking : 'weightReps',
      custom: false,
    });
  }
  return out;
}

/** The lifter's own exercises from their synced `exercises` documents. */
export function customExercises(docs: [string, Record<string, unknown>][]): Exercise[] {
  const out: Exercise[] = [];
  for (const [id, d] of docs) {
    if (d.deleted === true || d.isCustom !== true || d.archivedAt != null) continue;
    if (typeof d.name !== 'string' || typeof d.muscleGroup !== 'string' || typeof d.equipmentType !== 'string') continue;
    out.push({
      id,
      name: d.name,
      muscleGroup: d.muscleGroup,
      equipment: d.equipmentType,
      tracking: isTracking(d.tracking) ? d.tracking : 'weightReps',
      custom: true,
    });
  }
  return out;
}

/** Lower case, letters and digits only, words split by one space. */
export function normalize(name: string): string {
  return name
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

/** Without spaces, so "Pull-ups", "Pull Ups" and "Pullups" are one name. */
function squashed(name: string): string {
  return normalize(name).replace(/ /g, '');
}

/** The exercise called [name], spelled any way that squashes the same. */
export function findByName(exercises: Exercise[], name: string): Exercise | undefined {
  const key = squashed(name);
  if (!key) return undefined;
  // The lifter's own first: a name they made is the one they mean.
  return exercises.find((e) => e.custom && squashed(e.name) === key) ?? exercises.find((e) => squashed(e.name) === key);
}

export interface SearchOptions {
  muscleGroup?: string;
  equipment?: string;
  limit?: number;
}

/**
 * Exercises matching [query]: every word of it in the name (or the muscle or
 * equipment), best first: the lifter's own, an exact name, the query as one
 * phrase in the name, the core seeds, then shorter names; the library's
 * variants ("Lateral Raise - With Bands") after the plain ones. An empty
 * query lists by the filters alone.
 */
/** A name with its spaces and a plural's s dropped: "push up" and "Pushups" meet. */
const joined = (s: string) => s.replace(/ /g, '').replace(/s$/, '');

export function search(exercises: Exercise[], query: string, options: SearchOptions = {}): Exercise[] {
  const words = normalize(query).split(' ').filter(Boolean);
  const q = normalize(query);
  const limit = Math.max(1, Math.min(options.limit ?? 20, 50));
  const scored: [number, Exercise][] = [];
  for (const e of exercises) {
    if (options.muscleGroup && e.muscleGroup.toLowerCase() !== options.muscleGroup.toLowerCase()) continue;
    if (options.equipment && e.equipment.toLowerCase() !== options.equipment.toLowerCase()) continue;
    const name = normalize(e.name);
    const haystack = `${name} ${normalize(e.muscleGroup)} ${normalize(e.equipment)}`;
    if (!words.every((w) => haystack.includes(w))) continue;
    let score = 0;
    if (e.custom) score += 40;
    // "push up" is "Pushups" too: the words run together, plural or not.
    if (q && (name === q || joined(name) === joined(q))) score += 100;
    else if (q && ` ${name} `.includes(` ${q}`)) score += name.startsWith(q) ? 40 : 30;
    if (words.every((w) => name.split(' ').some((n) => n.startsWith(w)))) score += 20;
    if (e.name.includes(' - ')) score -= 25;
    if (e.id.startsWith('seed-')) score += 10;
    score -= name.length / 10;
    scored.push([score, e]);
  }
  scored.sort((a, b) => b[0] - a[0] || a[1].name.localeCompare(b[1].name));
  return scored.slice(0, limit).map(([, e]) => e);
}
