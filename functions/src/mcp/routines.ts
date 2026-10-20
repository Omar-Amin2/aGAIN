// What the MCP tools do to an account's synced copy (users/{uid}/...), as one
// more device of the account: device id "mcp", every write stamped with a
// hybrid-clock `updatedAt` past the version it replaces and the server's
// `serverUpdatedAt`, and the account head's `lastWriteAt` moved, so each
// phone pulls the change on its next sync (lib/services/cloud: the sync
// engine, sync_schema.dart's document fields, firestore.rules' contract).
//
// Values are brought into the ranges the phone's database CHECKs allow (as
// Add a shared routine does, lib/services/routine_share.dart), so a routine
// made here is never refused on a phone. Nothing is ever deleted here.

import { randomUUID } from 'node:crypto';

import {
  type Exercise,
  type Tracking,
  customExercises,
  equipmentTypes,
  findByName,
  isTracking,
  muscleGroups,
} from './library.ts';
import { type Data, type Store, type Txn, serverTime } from './store.ts';

/** The device id the server writes as (firestore.rules: 1–64 characters). */
export const deviceId = 'mcp';

/** A tool's error for the AI to read and act on (shown as the tool's result). */
export class ToolError extends Error {}

// The phone's limits (lib/db/schema.dart CHECKs, Validators, RestLimits).
const maxSets = 50;
const maxReps = 999;
const maxWeightKg = 2000;
const restMin = 15;
const restMax = 900;
const restFallback = 90;
const maxWarmups = 10;
const maxDurationSeconds = 24 * 3600;
const maxDistanceM = 1_000_000;
const maxNameLength = 80;
const maxFolderLength = 40;
const maxExercises = 60;
const mineTitle = 'My routines';

/** The account the tools act on. */
export class Account {
  readonly store: Store;
  readonly uid: string;

  constructor(store: Store, uid: string) {
    if (!uid || uid.includes('/')) throw new Error('Not a user id');
    this.store = store;
    this.uid = uid;
  }

  path(collection: string, id?: string): string {
    return id === undefined ? `users/${this.uid}/${collection}` : `users/${this.uid}/${collection}/${id}`;
  }

  /**
   * Throws unless the account's backup is on (the head's `consent` has
   * `version` and `cloudAt`, AccountConsent.fromFirestore): with it off the
   * phones have erased the cloud copy, and nothing may be written there.
   */
  async requireBackup(): Promise<void> {
    const head = await this.store.get(`users/${this.uid}`);
    const consent = head?.consent as Data | undefined;
    if (typeof consent?.version !== 'number' || typeof consent?.cloudAt !== 'number') {
      throw new ToolError(
        'Backup is off for this account. Turn it on in the AGAIN app (Settings › Account & backup › Back up & sync), then try again.',
      );
    }
  }

  async customExercises(): Promise<Exercise[]> {
    return customExercises(await this.store.query(this.path('exercises'), { where: [['isCustom', '==', true]] }));
  }

  /** Live routines (not tombstones), as stored. */
  async routineDocs(): Promise<[string, Data][]> {
    return (await this.store.query(this.path('routines'))).filter(([, d]) => d.deleted !== true);
  }
}

/** One exercise of a routine as a tool takes it. */
export interface ItemInput {
  exercise_id?: string;
  name?: string;
  muscle_group?: string;
  equipment?: string;
  tracking?: string;
  sets?: unknown;
  reps?: unknown;
  reps_max?: unknown;
  rest_seconds?: unknown;
  warmup_sets?: unknown;
  rpe?: unknown;
  superset?: unknown;
  duration_seconds?: unknown;
  distance_m?: unknown;
  weight_kg?: unknown;
}

export interface RoutineInput {
  name?: unknown;
  folder?: unknown;
  exercises?: unknown;
}

const int = (v: unknown): number | null =>
  typeof v === 'number' && Number.isInteger(v) ? v : typeof v === 'string' && /^\s*-?\d+\s*$/.test(v) ? Number(v) : null;
const num = (v: unknown): number | null =>
  typeof v === 'number' && Number.isFinite(v) ? v : typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v)) ? Number(v) : null;
const clamp = (v: number, lo: number, hi: number) => Math.min(Math.max(v, lo), hi);

/** A trimmed name of at most [max] characters, or null when empty. */
function text(v: unknown, max: number): string | null {
  if (typeof v !== 'string') return null;
  const t = v.trim().replace(/\s+/g, ' ');
  if (!t) return null;
  return [...t].slice(0, max).join('').trim();
}

/** The routine's name, or a ToolError. */
export function routineName(v: unknown): string {
  const name = text(v, maxNameLength);
  if (!name) throw new ToolError('Give the routine a name.');
  return name;
}

/**
 * A folder name the app takes (FolderNames.problem), spelled as one the
 * lifter has when it is theirs in another case; null for none.
 */
export function folderName(v: unknown, existing: string[]): string | null {
  if (v === undefined || v === null || v === '') return null;
  if (typeof v !== 'string') throw new ToolError('"folder" is a name, or null for none.');
  const name = v.trim().replace(/\s+/g, ' ');
  if (!name) return null;
  if (name.toLowerCase() === mineTitle.toLowerCase()) return null;
  if ([...name].length > maxFolderLength || Buffer.byteLength(name) > 200) {
    throw new ToolError(`A folder name has at most ${maxFolderLength} characters.`);
  }
  return existing.find((f) => f.toLowerCase() === name.toLowerCase()) ?? name;
}

/** An exercise to create for the lifter (a name the library lacks). */
export interface NewExercise {
  id: string;
  name: string;
  muscleGroup: string;
  equipment: string;
  tracking: Tracking;
}

/** One routine item, resolved: its exercise and targets in the app's ranges. */
export interface Item {
  exercise: Exercise | NewExercise;
  isNew: boolean;
  sets: number;
  reps: number;
  repsMax: number | null;
  weightKg: number;
  restSeconds: number;
  warmupSets: number;
  rpe: number | null;
  superset: number | null;
  durationSeconds: number | null;
  distanceM: number | null;
}

/**
 * Resolves [inputs] against [exercises] (library and the lifter's own):
 * by id, else by name (any spelling that squashes the same), else a new
 * exercise of the lifter's own, made once per name. Throws a ToolError
 * naming the first problem.
 */
export function resolveItems(inputs: unknown, exercises: Exercise[]): Item[] {
  if (!Array.isArray(inputs) || inputs.length === 0) throw new ToolError('A routine needs at least one exercise.');
  if (inputs.length > maxExercises) throw new ToolError(`A routine holds at most ${maxExercises} exercises.`);
  const byId = new Map(exercises.map((e) => [e.id, e]));
  const made = new Map<string, NewExercise>();
  const items = inputs.map((raw, i): Item => {
    const where = `Exercise ${i + 1}`;
    if (typeof raw !== 'object' || raw === null) throw new ToolError(`${where} isn't an object.`);
    const e = raw as ItemInput;
    const seconds = int(e.duration_seconds);
    const duration = seconds !== null && seconds > 0 ? Math.min(seconds, maxDurationSeconds) : null;
    const metres = num(e.distance_m);
    const distance = metres !== null && metres > 0 ? Math.min(metres, maxDistanceM) : null;
    const sets = int(e.sets);
    if (sets === null || sets < 1) throw new ToolError(`${where}: "sets" is a whole number from 1.`);
    const rawReps = int(e.reps);
    let reps: number;
    if ((rawReps === null || rawReps <= 0) && (duration !== null || distance !== null)) reps = 0;
    else if (rawReps === null) throw new ToolError(`${where}: give "reps", or "duration_seconds" for a hold.`);
    else reps = clamp(rawReps, 1, maxReps);
    const top = int(e.reps_max);
    const rest = int(e.rest_seconds);
    const warmups = int(e.warmup_sets);
    const rpe = num(e.rpe);
    const weight = num(e.weight_kg);

    let exercise: Exercise | NewExercise | undefined;
    let isNew = false;
    if (typeof e.exercise_id === 'string' && e.exercise_id) {
      exercise = byId.get(e.exercise_id);
      if (!exercise) throw new ToolError(`${where}: no exercise has the id "${e.exercise_id}". Use search_exercises.`);
    } else {
      const name = text(e.name, maxNameLength);
      if (!name) throw new ToolError(`${where}: give "exercise_id" (from search_exercises) or "name".`);
      exercise = findByName(exercises, name) ?? made.get(name.toLowerCase());
      if (!exercise) {
        const muscle = muscleGroups.find((m) => m.toLowerCase() === String(e.muscle_group ?? '').toLowerCase());
        if (!muscle) {
          throw new ToolError(
            `${where}: "${name}" isn't in the app, so it will be added as a new exercise; give its "muscle_group", ` +
              `one of ${muscleGroups.join(', ')}. Or pick one from search_exercises.`,
          );
        }
        const equipment =
          equipmentTypes.find((q) => q.toLowerCase() === String(e.equipment ?? '').toLowerCase()) ?? 'Other';
        const tracking: Tracking = isTracking(e.tracking)
          ? e.tracking
          : distance !== null
            ? 'cardio'
            : reps === 0
              ? 'duration'
              : 'weightReps';
        const created: NewExercise = { id: randomUUID(), name, muscleGroup: muscle, equipment, tracking };
        made.set(name.toLowerCase(), created);
        exercise = created;
      }
      isNew = !('custom' in exercise);
    }
    return {
      exercise,
      isNew,
      sets: Math.min(sets, maxSets),
      reps,
      repsMax: top !== null && top > reps ? Math.min(top, maxReps) : null,
      weightKg: weight !== null && weight >= 0 && weight <= maxWeightKg ? weight : 0,
      restSeconds: rest === null ? restFallback : rest <= 0 ? 0 : clamp(rest, restMin, restMax),
      warmupSets: clamp(warmups ?? 0, 0, maxWarmups),
      rpe: rpe !== null && rpe >= 5 && rpe <= 10 ? rpe : null,
      superset: int(e.superset),
      durationSeconds: duration,
      distanceM: distance,
    };
  });
  return groupSupersets(items);
}

/**
 * Superset numbers as the app keeps them (sync_schema.dart: a group number,
 * members side by side): each run of neighbours sharing a number becomes
 * one group, numbered 0, 1, 2… in order; a run of one is no superset.
 */
function groupSupersets(items: Item[]): Item[] {
  let next = 0;
  const out = items.map((it) => ({ ...it, superset: null as number | null }));
  for (let i = 0; i < items.length; ) {
    const g = items[i].superset;
    let j = i + 1;
    while (g !== null && j < items.length && items[j].superset === g) j++;
    if (g !== null && j - i >= 2) {
      for (let k = i; k < j; k++) out[k].superset = next;
      next++;
    }
    i = j;
  }
  return out;
}

/** The routine document's item for [it] (sync_schema.dart's routine items). */
function itemDoc(it: Item, id: string, order: number, keep: Data = {}): Data {
  const e = it.exercise;
  return {
    ...keep,
    id,
    exerciseId: e.id,
    // Copied names, so a phone without the exercise can stand one in.
    exerciseName: e.name,
    muscleGroup: e.muscleGroup,
    equipmentType: e.equipment,
    targetSets: it.sets,
    targetReps: it.reps,
    targetRepsMax: it.repsMax,
    targetWeightKg: it.weightKg,
    order,
    restSeconds: it.restSeconds,
    warmupSets: it.warmupSets,
    targetRpe: it.rpe,
    supersetGroup: it.superset,
    targetDurationSeconds: it.durationSeconds,
    targetDistanceM: it.distanceM,
  };
}

/**
 * The items for [items], keeping the ids of [previous] (a routine's items
 * keep their ids, sync_schema.dart): each takes the first unused previous
 * item of the same exercise. A kept item keeps its progression rule and
 * next-rest; its per-set rests while its set count is the same; its set
 * plan and training max while its sets and reps are.
 */
export function itemDocs(items: Item[], previous: Data[] = []): Data[] {
  const unused = [...previous];
  return items.map((it, order) => {
    const at = unused.findIndex((p) => p.exerciseId === it.exercise.id && typeof p.id === 'string');
    if (at < 0) return itemDoc(it, randomUUID(), order);
    const [old] = unused.splice(at, 1);
    const keep: Data = {};
    for (const f of ['progression', 'nextRestSeconds']) if (f in old) keep[f] = old[f];
    if (old.targetSets === it.sets && 'setRestSeconds' in old) keep.setRestSeconds = old.setRestSeconds;
    if (old.targetSets === it.sets && old.targetReps === it.reps) {
      for (const f of ['setPlan', 'trainingMaxKg']) if (f in old) keep[f] = old[f];
    }
    return itemDoc(it, old.id as string, order, keep);
  });
}

/** A new exercise's document (sync_schema.dart's exercises: a custom one). */
function exerciseDoc(e: NewExercise): Data {
  return { name: e.name, muscleGroup: e.muscleGroup, equipmentType: e.equipment, isCustom: true, tracking: e.tracking };
}

/** The next hybrid-clock value for a version replacing one stamped [previous]. */
export function stamp(now: number, previous: unknown = 0): number {
  return Math.max(now, (typeof previous === 'number' ? previous : 0) + 1);
}

/** [data] with the sync bookkeeping (firestore.rules' `stamped`). */
function stamped(data: Data, updatedAt: number): Data {
  return { ...data, updatedAt, serverUpdatedAt: serverTime, deviceId, deleted: false };
}

/** Writes [data] as a live document over [previous], keeping fields it doesn't name. */
function put(t: Txn, path: string, data: Data, previous: Data | null, now: number): void {
  const doc = stamped(data, stamp(now, previous?.updatedAt));
  t.set(path, doc, Object.keys(doc));
}

/** Moves the account head, so phones know there is something to pull. */
function touchHead(t: Txn, account: Account): void {
  t.set(`users/${account.uid}`, { lastWriteAt: serverTime, lastWriteDevice: deviceId }, ['lastWriteAt', 'lastWriteDevice']);
}

/** The folders the lifter's routines are filed in. */
function foldersOf(routines: [string, Data][]): string[] {
  return [...new Set(routines.map(([, d]) => d.folder).filter((f): f is string => typeof f === 'string'))];
}

export interface Saved {
  id: string;
  name: string;
  folder: string | null;
  exercises: { name: string; isNew: boolean }[];
}

/**
 * Creates a routine at the top of the lifter's list (position 0, the newest
 * first among equals, routine_repository.dart's order), with any new
 * exercises it needs, in one transaction.
 */
export async function createRoutine(account: Account, input: RoutineInput, library: Exercise[]): Promise<Saved> {
  await account.requireBackup();
  const name = routineName(input.name);
  const routines = await account.routineDocs();
  const folder = folderName(input.folder, foldersOf(routines));
  const items = resolveItems(input.exercises, [...(await account.customExercises()), ...library]);
  const id = randomUUID();
  const now = account.store.now();
  await account.store.transact(async (t) => {
    for (const e of newExercises(items)) put(t, account.path('exercises', e.id), exerciseDoc(e), null, now);
    put(
      t,
      account.path('routines', id),
      { name, createdAt: now, position: 0, folder, programId: null, programDay: null, items: itemDocs(items) },
      null,
      now,
    );
    touchHead(t, account);
  });
  return saved(id, name, folder, items);
}

/**
 * Changes a routine: its name, its folder and/or its exercises (the whole
 * list, items keeping their ids, [itemDocs]). Everything else about it
 * (its program, its place) stays.
 */
export async function updateRoutine(
  account: Account,
  id: unknown,
  input: RoutineInput,
  library: Exercise[],
): Promise<Saved> {
  await account.requireBackup();
  if (typeof id !== 'string' || !id || id.includes('/')) throw new ToolError('Give the routine\'s "id" (from list_routines).');
  const routines = await account.routineDocs();
  const items =
    input.exercises === undefined ? null : resolveItems(input.exercises, [...(await account.customExercises()), ...library]);
  const path = account.path('routines', id);
  const now = account.store.now();
  return account.store.transact(async (t) => {
    const current = await t.get(path);
    if (current === null || current.deleted === true) throw new ToolError(`No routine has the id "${id}".`);
    const change: Data = {};
    if (input.name !== undefined) change.name = routineName(input.name);
    if (input.folder !== undefined) {
      change.folder = folderName(input.folder, foldersOf(routines.filter(([other]) => other !== id)));
    }
    if (items !== null) {
      change.items = itemDocs(items, Array.isArray(current.items) ? (current.items as Data[]) : []);
      for (const e of newExercises(items)) put(t, account.path('exercises', e.id), exerciseDoc(e), null, now);
    }
    if (Object.keys(change).length === 0) throw new ToolError('Nothing to change: give "name", "folder" or "exercises".');
    put(t, path, change, current, now);
    touchHead(t, account);
    const after = { ...current, ...change };
    return {
      id,
      name: after.name as string,
      folder: (after.folder as string | null | undefined) ?? null,
      exercises: items
        ? items.map((it) => ({ name: it.exercise.name, isNew: it.isNew }))
        : ((after.items as Data[] | undefined) ?? []).map((i) => ({ name: String(i.exerciseName ?? i.exerciseId), isNew: false })),
    };
  });
}

function newExercises(items: Item[]): NewExercise[] {
  const out = new Map<string, NewExercise>();
  for (const it of items) if (it.isNew) out.set(it.exercise.id, it.exercise as NewExercise);
  return [...out.values()];
}

function saved(id: string, name: string, folder: string | null, items: Item[]): Saved {
  return { id, name, folder, exercises: items.map((it) => ({ name: it.exercise.name, isNew: it.isNew })) };
}

/** A routine as the tools show it. */
export function describeRoutine(id: string, d: Data, names: Map<string, string>): Data {
  const items = (Array.isArray(d.items) ? (d.items as Data[]) : []).slice().sort((a, b) => Number(a.order) - Number(b.order));
  return {
    id,
    name: d.name,
    folder: d.folder ?? null,
    in_program: typeof d.programId === 'string',
    exercises: items.map((i) => {
      const id = String(i.exerciseId);
      return {
        exercise_id: id,
        name: names.get(id) ?? i.exerciseName ?? id,
        sets: i.targetSets,
        reps: i.targetReps,
        ...(i.targetRepsMax != null ? { reps_max: i.targetRepsMax } : {}),
        ...(typeof i.targetWeightKg === 'number' && i.targetWeightKg > 0 ? { weight_kg: i.targetWeightKg } : {}),
        rest_seconds: i.restSeconds ?? restFallback,
        ...(typeof i.warmupSets === 'number' && i.warmupSets > 0 ? { warmup_sets: i.warmupSets } : {}),
        ...(i.targetRpe != null ? { rpe: i.targetRpe } : {}),
        ...(i.supersetGroup != null ? { superset: i.supersetGroup } : {}),
        ...(i.targetDurationSeconds != null ? { duration_seconds: i.targetDurationSeconds } : {}),
        ...(i.targetDistanceM != null ? { distance_m: i.targetDistanceM } : {}),
        ...(i.setPlan != null ? { planned_set_by_set: true } : {}),
      };
    }),
  };
}

/** The lifter's last finished workouts, newest first, with their sets by exercise. */
export async function recentWorkouts(account: Account, limit: unknown, names: Map<string, string>): Promise<Data[]> {
  await account.requireBackup();
  const n = clamp(int(limit) ?? 5, 1, 20);
  const sessions = (await account.store.query(account.path('sessions'), { orderBy: ['date', 'desc'], limit: n * 3 }))
    .filter(([, s]) => s.deleted !== true && s.deletedAt == null && typeof s.finishedAt === 'number')
    .slice(0, n);
  const out: Data[] = [];
  for (const [id, s] of sessions) {
    const sets = (await account.store.query(account.path('sets'), { where: [['sessionId', '==', id]] }))
      .map(([, d]) => d)
      .filter((d) => d.deleted !== true)
      .sort((a, b) => Number(a.loggedAt ?? 0) - Number(b.loggedAt ?? 0));
    const byExercise = new Map<string, string[]>();
    for (const set of sets) {
      const name = names.get(String(set.exerciseId)) ?? String(set.exerciseName ?? set.exerciseId);
      const line =
        typeof set.durationSeconds === 'number' || typeof set.distanceM === 'number'
          ? [
              typeof set.distanceM === 'number' ? `${set.distanceM} m` : null,
              typeof set.durationSeconds === 'number' ? `${set.durationSeconds} s` : null,
            ]
              .filter(Boolean)
              .join(' in ')
          : `${typeof set.weightKg === 'number' ? `${Math.round(set.weightKg * 100) / 100} kg` : 'bodyweight'} × ${set.reps}${typeof set.rpe === 'number' ? ` @${set.rpe}` : ''}${set.setType && set.setType !== 'normal' ? ` (${set.setType})` : ''}`;
      byExercise.set(name, [...(byExercise.get(name) ?? []), line]);
    }
    out.push({
      date: new Date(Number(s.date)).toISOString().slice(0, 10),
      name: s.name ?? null,
      duration_minutes: typeof s.durationSeconds === 'number' ? Math.round(s.durationSeconds / 60) : null,
      exercises: [...byExercise].map(([name, sets]) => ({ name, sets })),
    });
  }
  return out;
}
