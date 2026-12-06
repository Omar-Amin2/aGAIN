// Programs a coach sends: checked against the app's limits, then stored as a
// pending document in the client's account (users/{client}/coachPrograms/{id}),
// never under routines: the client's phone accepts it ([acceptProgram]) and
// only then do routines appear. A send replaces the link's earlier pending one.
//
// Accept writes into the client's synced copy as one more device, 'coach',
// under the same contract as the MCP tools (src/mcp/routines.ts): stamped
// documents, final bookkeeping-only tombstones, the head moved.

import { randomUUID } from 'node:crypto';

import { type Exercise, customExercises } from '../mcp/library.ts';
import {
  Account,
  type Item,
  type ItemInput,
  ToolError,
  exerciseDoc,
  folderName,
  foldersOf,
  itemDocs,
  newExercises,
  put,
  resolveItems,
  routineName,
  tombstone,
  touchHead,
} from '../mcp/routines.ts';
import { type Data, type Store, millis, serverTime } from '../mcp/store.ts';
import { CoachError } from './invites.ts';

export const maxDays = 28;

/** The device id accept writes as (firestore.rules: 1–64 characters). */
export const coachDevice = 'coach';

/**
 * Whether [send] belongs to [link]'s current generation: an ended and re-made
 * link has a new `createdAt`, and what was sent before it is history (P7, P8).
 */
const ofGeneration = (send: Data, link: Data) => millis(send.sentAt) >= millis(link.createdAt);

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
 * The active link between [coachUid] and [clientUid] with the client's
 * account: 403 notLinked unless the link is active and its own, 409 backupOff
 * unless the client's backup is on. [coachName] is '' without a profile.
 */
export async function requireActiveLink(
  store: Store,
  coachUid: string,
  clientUid: string,
): Promise<{ linkId: string; link: Data; account: Account; coachName: string }> {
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
  const name = (await store.get(`profiles/${coachUid}`))?.name;
  return { linkId, link, account, coachName: typeof name === 'string' ? name : '' };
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
  const { linkId, link, account, coachName } = await requireActiveLink(store, coachUid, clientUid);
  const id = randomUUID();
  await store.transact(async (t) => {
    const sends = await t.query(account.path('coachPrograms'), { where: [['linkId', '==', linkId]] });
    const update = sends.some(([, d]) => d.status === 'accepted' && ofGeneration(d, link));
    for (const [other, d] of sends) {
      if (d.status === 'pending') t.set(account.path('coachPrograms', other), { status: 'replaced' }, ['status']);
    }
    t.set(account.path('coachPrograms', id), {
      linkId,
      coachUid,
      coachName,
      name: payload.name,
      daysPerWeek: payload.daysPerWeek,
      days: payload.days,
      status: 'pending',
      update,
      sentAt: serverTime,
      // Set by accept.
      acceptedAt: null,
    });
  });
  return { id };
}

export interface Accepted {
  programId: string;
  /** New days named (in any case) as a day of the version they replace. */
  updated: string[];
  added: string[];
}

/**
 * Starts send [id] for [clientUid]: the program and its days under new ids
 * (fresh item ids), filed in [folder], as the only running program; every
 * live routine and program of an earlier accepted send of this link's
 * generation tombstoned; any new exercise made once. One transaction, every
 * read before any write. An accepted send returns what it returned then.
 */
export async function acceptProgram(
  store: Store,
  clientUid: string,
  id: string,
  folder: unknown,
  library: Exercise[],
  now: number,
): Promise<Accepted> {
  if (id === '' || id.includes('/')) throw new CoachError(404, 'notFound');
  const account = new Account(store, clientUid);
  const sendPath = account.path('coachPrograms', id);
  return store.transact(async (t) => {
    const send = await t.get(sendPath);
    if (send === null) throw new CoachError(404, 'notFound');
    if (send.status === 'accepted' && send.result != null) return send.result as Accepted;
    if (send.status === 'replaced') throw new CoachError(410, 'replaced');
    const linkId = send.linkId;
    const link = typeof linkId === 'string' && !linkId.includes('/') ? await t.get(`coachLinks/${linkId}`) : null;
    if (link === null || link.status !== 'active' || link.clientUid !== clientUid || !ofGeneration(send, link)) {
      throw new CoachError(403, 'notLinked');
    }
    const head = await t.get(`users/${clientUid}`);
    const consent = head?.consent as Data | undefined;
    if (typeof consent?.version !== 'number' || typeof consent?.cloudAt !== 'number') throw new CoachError(409, 'backupOff');

    const routines = (await t.query(account.path('routines'))).filter(([, d]) => d.deleted !== true);
    const programs = (await t.query(account.path('programs'))).filter(([, d]) => d.deleted !== true);
    const sends = await t.query(account.path('coachPrograms'), { where: [['linkId', '==', linkId]] });
    const own = customExercises(await t.query(account.path('exercises'), { where: [['isCustom', '==', true]] }));

    let fileIn: string | null;
    try {
      fileIn = folderName(folder, foldersOf(routines));
    } catch (e) {
      if (e instanceof ToolError) throw new CoachError(400, 'badRequest');
      throw e;
    }
    // Each day resolves against the library, the client's own exercises and
    // what the days before it add, so a new exercise is made once.
    const known = [...own, ...library];
    const days: { name: string; items: Item[] }[] = [];
    try {
      for (const raw of Array.isArray(send.days) ? (send.days as Data[]) : []) {
        const items = resolveItems(itemInputs(raw), known);
        for (const it of items) {
          if (it.isNew) known.push({ ...(it.exercise as Omit<Exercise, 'custom'>), custom: true });
        }
        days.push({ name: routineName(raw.name), items });
      }
    } catch (e) {
      if (e instanceof ToolError) throw new CoachError(400, 'invalidProgram');
      throw e;
    }
    if (days.length === 0) throw new CoachError(400, 'invalidProgram');

    const generation = new Set(sends.filter(([, d]) => d.status === 'accepted' && ofGeneration(d, link)).map(([s]) => s));
    const earlier = (d: Data) => d.coachLinkId === linkId && typeof d.coachProgramId === 'string' && generation.has(d.coachProgramId);
    const oldRoutines = routines.filter(([, d]) => earlier(d));
    const oldPrograms = programs.filter(([, d]) => earlier(d));
    const oldNames = new Set(oldRoutines.map(([, d]) => String(d.name).toLowerCase()));

    const programId = randomUUID();
    const perWeek = send.daysPerWeek;
    // The new program starts after every program the client has, whatever
    // their phone's clock said when they began it: the newest start is the one
    // that runs, and one that ended at or before its start reads as never run.
    const startedAt = Math.max(
      now,
      ...programs.map(([, d]) => (typeof d.startedAt === 'number' ? d.startedAt + 1 : 0)),
    );
    for (const e of newExercises(days.flatMap((d) => d.items))) {
      put(t, account.path('exercises', e.id), exerciseDoc(e), null, now, coachDevice);
    }
    put(
      t,
      account.path('programs', programId),
      {
        templateId: typeof perWeek === 'number' ? `custom:${perWeek}` : 'custom',
        name: send.name,
        startedAt,
        archivedAt: null,
        coachLinkId: linkId,
        coachProgramId: id,
      },
      null,
      now,
      coachDevice,
    );
    days.forEach((d, i) => {
      put(
        t,
        account.path('routines', randomUUID()),
        {
          name: d.name,
          createdAt: now,
          position: i,
          folder: fileIn,
          programId,
          programDay: i,
          items: itemDocs(d.items),
          coachLinkId: linkId,
          coachProgramId: id,
        },
        null,
        now,
        coachDevice,
      );
    });
    for (const [r, d] of oldRoutines) tombstone(t, account.path('routines', r), d, now, coachDevice);
    for (const [p, d] of oldPrograms) tombstone(t, account.path('programs', p), d, now, coachDevice);
    for (const [p, d] of programs) {
      if (!earlier(d) && d.archivedAt == null) put(t, account.path('programs', p), { archivedAt: startedAt }, d, now, coachDevice);
    }
    const result: Accepted = {
      programId,
      updated: days.filter((d) => oldNames.has(d.name.toLowerCase())).map((d) => d.name),
      added: days.filter((d) => !oldNames.has(d.name.toLowerCase())).map((d) => d.name),
    };
    t.set(sendPath, { status: 'accepted', acceptedAt: serverTime, result }, ['status', 'acceptedAt', 'result']);
    touchHead(t, account, coachDevice);
    return result;
  });
}
