// What the MCP tools do to an account's synced copy (users/{uid}/...), as one
// more device of the account: device id "mcp", every write stamped with a
// hybrid-clock `updatedAt` past the version it replaces and the server's
// `serverUpdatedAt`, and the account head's `lastWriteAt` moved, so each
// phone pulls the change on its next sync (lib/services/cloud: the sync
// engine, sync_schema.dart's document fields, firestore.rules' contract).
//
// Values are brought into the ranges the phone's database CHECKs allow (as
// Add a shared routine does, lib/services/routine_share.dart), so a routine
// made here is never refused on a phone. A routine is deleted only as the
// sync engine deletes one, with a tombstone (`deleted: true`); no synced
// document is ever removed here. Tombstones are final, so the routine as it
// was is kept for [deletedRetentionMs] in mcp_deleted (outside users/{uid},
// the server's own), for restore_routine to put back as a new routine.

import { createHash, randomUUID } from 'node:crypto';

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

  /** Live programs (not tombstones), as stored. */
  async programDocs(): Promise<[string, Data][]> {
    return (await this.store.query(this.path('programs'))).filter(([, d]) => d.deleted !== true);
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
export function exerciseDoc(e: NewExercise): Data {
  return { name: e.name, muscleGroup: e.muscleGroup, equipmentType: e.equipment, isCustom: true, tracking: e.tracking };
}

/** The next hybrid-clock value for a version replacing one stamped [previous]. */
export function stamp(now: number, previous: unknown = 0): number {
  return Math.max(now, (typeof previous === 'number' ? previous : 0) + 1);
}

/** [data] with the sync bookkeeping (firestore.rules' `stamped`). */
export function stamped(data: Data, updatedAt: number, device: string = deviceId): Data {
  return { ...data, updatedAt, serverUpdatedAt: serverTime, deviceId: device, deleted: false };
}

/** Writes [data] as a live document over [previous], keeping fields it doesn't name. */
export function put(t: Txn, path: string, data: Data, previous: Data | null, now: number, device: string = deviceId): void {
  const doc = stamped(data, stamp(now, previous?.updatedAt), device);
  t.set(path, doc, Object.keys(doc));
}

/**
 * Deletes the document at [path] as a phone's sync does: a tombstone, only
 * the bookkeeping fields with `deleted: true`, stamped past [current] (the
 * version it replaces). Tombstones are final (firestore.rules' `tombstoneFinal`).
 */
export function tombstone(t: Txn, path: string, current: Data, now: number, device: string = deviceId): void {
  t.set(path, { updatedAt: stamp(now, current.updatedAt), serverUpdatedAt: serverTime, deviceId: device, deleted: true });
}

/** Moves the account head, so phones know there is something to pull. */
export function touchHead(t: Txn, account: Account, device: string = deviceId): void {
  t.set(`users/${account.uid}`, { lastWriteAt: serverTime, lastWriteDevice: device }, ['lastWriteAt', 'lastWriteDevice']);
}

/** The folders the lifter's routines are filed in. */
export function foldersOf(routines: [string, Data][]): string[] {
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

/** A routine or program id from a tool, or a ToolError naming [what]. */
function docId(v: unknown, what: string): string {
  if (typeof v !== 'string' || !v || v.includes('/')) throw new ToolError(`Give the ${what}.`);
  return v;
}

/**
 * The days of program [programId] among [routines], in day order: by
 * `programDay`, then place, newest first, id (routine_repository.dart's
 * `program_day, position, created_at, id`).
 */
function daysOf(routines: [string, Data][], programId: string): string[] {
  const n = (v: unknown) => (typeof v === 'number' ? v : 0);
  return routines
    .filter(([, d]) => d.programId === programId)
    .sort(
      ([a, x], [b, y]) =>
        n(x.programDay) - n(y.programDay) || n(x.position) - n(y.position) || n(x.createdAt) - n(y.createdAt) || (a < b ? -1 : a > b ? 1 : 0),
    )
    .map(([id]) => id);
}

/** Whether a program document is running (no `archivedAt`, Program.isActive). */
const running = (p: Data | undefined | null) => p != null && p.archivedAt == null;

/** The lifter's programs, each with its days in order. */
export async function listPrograms(account: Account): Promise<Data[]> {
  await account.requireBackup();
  const routines = await account.routineDocs();
  const names = new Map(routines.map(([id, d]) => [id, d.name]));
  return (await account.programDocs())
    .sort(([, a], [, b]) => Number(b.startedAt ?? 0) - Number(a.startedAt ?? 0))
    .map(([id, p]) => ({
      id,
      name: p.name,
      active: running(p),
      days: daysOf(routines, id).map((r, i) => ({ day: i + 1, routine_id: r, name: names.get(r) })),
    }));
}

/** Renames program [id]; its days and everything else stay. */
export async function renameProgram(account: Account, id: unknown, name: unknown): Promise<Data> {
  await account.requireBackup();
  const programId = docId(id, 'program\'s "id" (from list_programs)');
  const newName = text(name, maxNameLength);
  if (!newName) throw new ToolError('Give the program a name.');
  const path = account.path('programs', programId);
  const now = account.store.now();
  return account.store.transact(async (t) => {
    const current = await t.get(path);
    if (current === null || current.deleted === true) throw new ToolError(`No program has the id "${programId}".`);
    put(t, path, { name: newName }, current, now);
    touchHead(t, account);
    return { id: programId, name: newName };
  });
}

/**
 * Moves routine [id] (RoutineStore.moveToProgram and moveToFolder, as a
 * phone does them): with a [programId], into that program as day [day]
 * (1 for the first; past the end, or none, its last), the days renumbered
 * 0, 1, 2…; a day of the same program just changes places. With
 * [programId] null, out of its program into [folder] (null: My routines).
 * A program it leaves closes up its days. Its exercises, workouts and
 * place in the list stay. Never the one day a running program has left
 * (RoutineStore.canMove): the program would run with no day.
 */
export async function moveRoutine(
  account: Account,
  id: unknown,
  to: { programId: unknown; day?: unknown; folder?: unknown },
): Promise<Data> {
  await account.requireBackup();
  const routineId = docId(id, 'routine\'s "id" (from list_routines)');
  const target = to.programId === null ? null : docId(to.programId, '"program_id" (from list_programs), or null to take the routine out of its program');
  const routines = await account.routineDocs();
  const programs = new Map(await account.programDocs());
  const routine = routines.find(([r]) => r === routineId)?.[1];
  if (!routine) throw new ToolError(`No routine has the id "${routineId}".`);
  if (target !== null && !programs.has(target)) throw new ToolError(`No program has the id "${target}".`);
  // A day of a program that is gone is the lifter's own (RoutineStore.isOwn).
  const from = typeof routine.programId === 'string' && programs.has(routine.programId) ? routine.programId : null;
  const leftDays = from === null || from === target ? [] : daysOf(routines, from).filter((r) => r !== routineId);
  if (from !== null && from !== target && running(programs.get(from)) && leftDays.length === 0) {
    throw new ToolError(
      `"${String(routine.name)}" is the only day "${String(programs.get(from)!.name)}" has left, so it stays: a running program needs a day. ` +
        'Move another routine into that program first, or the lifter can end the program in the app.',
    );
  }

  const change = new Map<string, Data>();
  if (target === null) {
    const others = foldersOf(routines.filter(([r, d]) => r !== routineId && d.programId == null));
    change.set(routineId, { programId: null, programDay: null, folder: folderName(to.folder, others) });
  } else {
    const days = daysOf(routines, target).filter((r) => r !== routineId);
    const at = int(to.day);
    days.splice(at === null ? days.length : clamp(at - 1, 0, days.length), 0, routineId);
    days.forEach((r, day) => change.set(r, { programId: target, programDay: day }));
  }
  leftDays.forEach((r, day) => change.set(r, { programDay: day }));
  // Only what differs is written.
  const byId = new Map(routines);
  for (const [r, c] of [...change]) {
    if (r !== routineId && Object.entries(c).every(([k, v]) => byId.get(r)?.[k] === v)) change.delete(r);
  }

  const now = account.store.now();
  await account.store.transact(async (t) => {
    const current = new Map<string, Data | null>();
    for (const r of change.keys()) current.set(r, await t.get(account.path('routines', r)));
    const self = current.get(routineId);
    if (!self || self.deleted === true) throw new ToolError(`No routine has the id "${routineId}".`);
    for (const [r, c] of change) {
      const before = current.get(r);
      if (before == null || before.deleted === true) continue;
      put(t, account.path('routines', r), c, before, now);
    }
    touchHead(t, account);
  });
  const after = { ...routine, ...change.get(routineId) };
  return {
    id: routineId,
    name: routine.name,
    program: target === null ? null : { id: target, name: programs.get(target)!.name, day: Number(after.programDay) + 1 },
    folder: target === null ? (after.folder ?? null) : undefined,
  };
}

/** How long a routine deleted here can be restored: Recently deleted's 30 days (RoutineStore.deletedRetention). */
export const deletedRetentionMs = 30 * 86_400_000;

/** The sync bookkeeping fields, which a restored copy gets anew. */
const bookkeeping = ['updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'];

/** Where the copy of routine [routineId] of [uid] deleted here is kept. */
export function deletedPath(uid: string, routineId: string): string {
  return `mcp_deleted/${createHash('sha256').update(`${uid}/${routineId}`).digest('hex')}`;
}

/** The copies of [account]'s routines deleted here, past [deletedRetentionMs] removed. */
async function deletedCopies(account: Account): Promise<[string, Data][]> {
  const now = account.store.now();
  const out: [string, Data][] = [];
  for (const [id, d] of await account.store.query('mcp_deleted', { where: [['uid', '==', account.uid]] })) {
    if (Number(d.deletedAt) + deletedRetentionMs <= now || d.restoredAs != null) await account.store.delete(`mcp_deleted/${id}`);
    else out.push([id, d]);
  }
  return out;
}

/**
 * Deletes routine [id] as a phone's sync does: a tombstone (only the
 * bookkeeping fields, `deleted: true`; firestore.rules' `stamped`), which
 * each phone applies on its next sync, its workouts staying with no
 * routine. Deletes are final in the sync contract (`tombstoneFinal`), so
 * the routine as it was goes to mcp_deleted for [restoreRoutine], for
 * [deletedRetentionMs]. A running program left with no day ends
 * (RoutineRepository.removeIn's `endEmptyIn`).
 */
export async function deleteRoutine(account: Account, id: unknown): Promise<Data> {
  await account.requireBackup();
  const routineId = docId(id, 'routine\'s "id" (from list_routines)');
  const routines = await account.routineDocs();
  const routine = routines.find(([r]) => r === routineId)?.[1];
  if (!routine) throw new ToolError(`No routine has the id "${routineId}".`);
  await deletedCopies(account);
  const programId = typeof routine.programId === 'string' ? routine.programId : null;
  const lastDay = programId !== null && daysOf(routines, programId).every((r) => r === routineId);
  const day = programId === null ? null : daysOf(routines, programId).indexOf(routineId);
  const path = account.path('routines', routineId);
  const now = account.store.now();
  return account.store.transact(async (t) => {
    const current = await t.get(path);
    if (current === null || current.deleted === true) throw new ToolError(`No routine has the id "${routineId}".`);
    const programPath = programId === null ? null : account.path('programs', programId);
    const program = programPath ? await t.get(programPath) : null;
    const ends = lastDay && program !== null && program.deleted !== true && running(program);
    const kept = Object.fromEntries(Object.entries(current).filter(([k]) => !bookkeeping.includes(k)));
    t.set(deletedPath(account.uid, routineId), {
      uid: account.uid,
      routineId,
      routine: kept,
      programName: program?.deleted === true ? null : (program?.name ?? null),
      programDay: day,
      endedProgram: ends,
      deletedAt: now,
      // Firestore's TTL policy on mcp_deleted.expireAt removes it after this.
      expireAt: new Date(now + deletedRetentionMs),
    });
    tombstone(t, path, current, now);
    if (ends) put(t, programPath!, { archivedAt: Math.max(now, Number(program!.startedAt ?? 0)) }, program, now);
    touchHead(t, account);
    return {
      id: routineId,
      name: current.name,
      deleted: true,
      ...(ends ? { ended_program: String(program!.name) } : {}),
      restorable_until: new Date(now + deletedRetentionMs).toISOString().slice(0, 10),
    };
  });
}

/** The routines deleted here that can still be restored, the newest first. */
export async function listDeleted(account: Account): Promise<Data[]> {
  await account.requireBackup();
  return (await deletedCopies(account))
    .sort(([, a], [, b]) => Number(b.deletedAt) - Number(a.deletedAt))
    .map(([, d]) => ({
      id: d.routineId,
      name: (d.routine as Data).name,
      exercises: Array.isArray((d.routine as Data).items) ? ((d.routine as Data).items as Data[]).length : 0,
      ...(d.programName != null ? { program: d.programName } : {}),
      deleted_on: new Date(Number(d.deletedAt)).toISOString().slice(0, 10),
      restorable_until: new Date(Number(d.deletedAt) + deletedRetentionMs).toISOString().slice(0, 10),
    }));
}

/**
 * Puts back routine [id] deleted here, as RoutineStore.restoreDeleted does
 * (RoutineRepository.restoreCopy): a new routine (the old id's tombstone is
 * final) with new item ids, at the end of the list, in its folder; in its
 * program at its day if that program is still here. A program its delete
 * ended runs again if none other runs now. Past workouts stay as they are.
 * One the lifter restored in the app already is not made twice.
 */
export async function restoreRoutine(account: Account, id: unknown): Promise<Data> {
  await account.requireBackup();
  const routineId = docId(id, 'deleted routine\'s "id" (from list_deleted_routines)');
  const copyPath = deletedPath(account.uid, routineId);
  const copy = (await deletedCopies(account)).find(([, d]) => d.routineId === routineId)?.[1];
  if (!copy) throw new ToolError(`No routine deleted in the last 30 days has the id "${routineId}". See list_deleted_routines.`);
  const was = copy.routine as Data;
  const routines = await account.routineDocs();
  // Put back already: a phone's Recently deleted restores a copy with the
  // same name and creation date (RoutineRepository.restoreCopy).
  const back = routines.find(([, d]) => d.name === was.name && d.createdAt === was.createdAt);
  if (back) {
    await account.store.delete(copyPath);
    throw new ToolError(`"${String(was.name)}" is back already (restored in the app), with the id "${back[0]}".`);
  }
  const programs = new Map(await account.programDocs());
  const programId = typeof was.programId === 'string' && programs.has(was.programId) ? was.programId : null;
  const program = programId === null ? null : programs.get(programId)!;
  const otherRunning = [...programs].some(([p, d]) => p !== programId && running(d));
  const reopen = program !== null && copy.endedProgram === true && !running(program) && !otherRunning;
  const newId = randomUUID();
  const days = programId === null ? [] : daysOf(routines, programId);
  if (programId !== null) days.splice(clamp(Number(copy.programDay ?? days.length), 0, days.length), 0, newId);
  const last = Math.max(-1, ...routines.map(([, d]) => (typeof d.position === 'number' ? d.position : -1)));
  const byId = new Map(routines);
  const now = account.store.now();
  return account.store.transact(async (t) => {
    const fresh = await t.get(copyPath);
    if (!fresh || fresh.restoredAs != null) throw new ToolError(`"${String(was.name)}" was restored already.`);
    const current = new Map<string, Data | null>();
    for (const r of days) if (r !== newId && byId.get(r)?.programDay !== days.indexOf(r)) current.set(r, await t.get(account.path('routines', r)));
    const programDoc = reopen ? await t.get(account.path('programs', programId!)) : null;
    put(
      t,
      account.path('routines', newId),
      {
        ...was,
        position: last + 1,
        programId,
        programDay: programId === null ? null : days.indexOf(newId),
        items: (Array.isArray(was.items) ? (was.items as Data[]) : []).map((i) => ({ ...i, id: randomUUID() })),
      },
      null,
      now,
    );
    for (const [r, before] of current) {
      if (before && before.deleted !== true) put(t, account.path('routines', r), { programDay: days.indexOf(r) }, before, now);
    }
    if (programDoc && programDoc.deleted !== true) put(t, account.path('programs', programId!), { archivedAt: null }, programDoc, now);
    t.set(copyPath, { restoredAs: newId }, ['restoredAs']);
    touchHead(t, account);
    return {
      id: newId,
      name: was.name,
      folder: was.folder ?? null,
      program: program === null ? null : { id: programId, name: program.name, day: days.indexOf(newId) + 1, ...(reopen ? { running_again: true } : {}) },
    };
  }).then(async (out) => {
    await account.store.delete(copyPath);
    return out;
  });
}

export function newExercises(items: Item[]): NewExercise[] {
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
