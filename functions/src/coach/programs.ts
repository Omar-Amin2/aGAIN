// Programs a coach sends: checked against the app's limits, then stored as a
// pending document in the client's account (users/{client}/coachPrograms/{id}),
// never under routines: the client's phone accepts it (accept, next task) and
// only then do routines appear. A send replaces the link's earlier pending one.

import { randomUUID } from 'node:crypto';

import { type Exercise } from '../mcp/library.ts';
import { Account, type ItemInput, ToolError, resolveItems, routineName } from '../mcp/routines.ts';
import { type Data, type Store, serverTime } from '../mcp/store.ts';
import { CoachError } from './invites.ts';

export const maxDays = 28;

export interface ProgramPayload {
  name: string;
  daysPerWeek: number | null;
  /** Routine-share days (routine_share.dart), without the fields that don't travel. */
  days: Data[];
}

/** Fields of a shared exercise a sent program leaves out (Ruling P14). */
const dropped = ['set_plan', 'progression', 'training_max_kg', 'set_rest_seconds', 'next_rest_seconds'];

const invalid = () => new CoachError(400, 'invalidProgram');

const isLibraryId = (id: string) => id.startsWith('seed-') || id.startsWith('fedb-') || id.startsWith('again-');

const isObject = (v: unknown): v is Data => typeof v === 'object' && v !== null && !Array.isArray(v);

/** A day's shared exercises as the tools' [ItemInput]s. */
export function itemInputs(day: Data): ItemInput[] {
  const list = Array.isArray(day.exercises) ? day.exercises : [];
  return list.map((raw): ItemInput => {
    const e = isObject(raw) ? raw : {};
    const out: ItemInput = {
      name: e.name as string | undefined,
      muscle_group: e.muscle_group as string | undefined,
      equipment: e.equipment as string | undefined,
      tracking: e.tracking as string | undefined,
      sets: e.sets,
      reps: e.reps,
      reps_max: e.reps_max,
      rest_seconds: e.rest_seconds,
      warmup_sets: e.warmup_sets,
      rpe: e.rpe,
      superset: e.superset,
      duration_seconds: e.duration_seconds,
      distance_m: e.distance_m,
      weight_kg: e.weight_kg,
    };
    if (typeof e.id === 'string' && isLibraryId(e.id)) out.exercise_id = e.id;
    return out;
  });
}

/** The program in [body], or a 400 invalidProgram. */
export function parseProgram(body: Record<string, unknown>, library: Exercise[]): ProgramPayload {
  try {
    const name = routineName(body.name);
    const perWeek = body.daysPerWeek;
    if (perWeek !== undefined && perWeek !== null && !(typeof perWeek === 'number' && Number.isInteger(perWeek) && perWeek >= 1 && perWeek <= 7)) {
      throw invalid();
    }
    const days = body.days;
    if (!Array.isArray(days) || days.length < 1 || days.length > maxDays) throw invalid();
    // Each day resolves against the library and what the days before it add.
    const known = [...library];
    const clean = days.map((raw): Data => {
      if (!isObject(raw) || raw.format !== 'workout_tracker_routine') throw invalid();
      routineName(raw.name);
      for (const it of resolveItems(itemInputs(raw), known)) {
        if (it.isNew && !known.some((k) => k.id === it.exercise.id)) {
          known.push({ ...(it.exercise as Omit<Exercise, 'custom'>), custom: true });
        }
      }
      const exercises = (raw.exercises as unknown[]).map((e) =>
        Object.fromEntries(Object.entries(e as Data).filter(([k]) => !dropped.includes(k))),
      );
      return { ...raw, exercises };
    });
    return { name, daysPerWeek: perWeek ?? null, days: clean };
  } catch (e) {
    if (e instanceof ToolError) throw invalid();
    throw e;
  }
}

/**
 * Stores [payload] as a pending program for [clientUid] and marks the link's
 * other pending sends replaced, in one transaction.
 */
export async function sendProgram(
  store: Store,
  coachUid: string,
  clientUid: string,
  payload: ProgramPayload,
  now: number,
): Promise<{ id: string }> {
  const linkId = `${coachUid}_${clientUid}`;
  const link = await store.get(`coachLinks/${linkId}`);
  if (link === null || link.status !== 'active' || link.coachUid !== coachUid || link.clientUid !== clientUid) {
    throw new CoachError(403, 'notLinked');
  }
  const account = new Account(store, clientUid);
  try {
    await account.requireBackup();
  } catch (e) {
    if (e instanceof ToolError) throw new CoachError(409, 'backupOff');
    throw e;
  }
  const coachName = (await store.get(`profiles/${coachUid}`))?.name;
  const id = randomUUID();
  await store.transact(async (t) => {
    const sends = await t.query(account.path('coachPrograms'), { where: [['linkId', '==', linkId]] });
    const update = sends.some(([, d]) => d.status === 'accepted');
    for (const [other, d] of sends) {
      if (d.status === 'pending') t.set(account.path('coachPrograms', other), { status: 'replaced' }, ['status']);
    }
    t.set(account.path('coachPrograms', id), {
      linkId,
      coachUid,
      coachName: typeof coachName === 'string' ? coachName : '',
      name: payload.name,
      daysPerWeek: payload.daysPerWeek,
      days: payload.days,
      status: 'pending',
      update,
      sentAt: serverTime,
      // Set by accept (the next task).
      acceptedAt: null,
    });
  });
  return { id };
}
