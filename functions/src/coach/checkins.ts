// Check-ins a coach asks for: one now, or a weekly repeat. A request is
// users/{client}/checkinRequests/{id}, written here for the client's phone to
// answer; the link carries the repeat (`checkinRepeat`, `checkinNextAt`) and
// the one open request (`checkinOpen`, `checkinOpenAt`, `checkinRemindAt`)
// that the scheduler (Task 2) reads. A re-made link is written whole by
// acceptInvite, so it carries none of those five fields.

import { randomUUID } from 'node:crypto';

import { type Data, type Store, type Txn, millis, serverTime } from '../mcp/store.ts';
import { CoachError } from './invites.ts';
import { requireActiveLink } from './programs.ts';

export type CheckinPart = 'inbody' | 'photos' | 'weight' | 'note';
export const checkinParts: CheckinPart[] = ['inbody', 'photos', 'weight', 'note'];

export interface CheckinRepeat {
  parts: CheckinPart[];
  /** 1 = Monday … 7 = Sunday. */
  weekday: number;
  /** Minute of the local day, 0–1439. */
  minute: number;
  tz: string;
}

export const maxCheckinsPerDay = 5;
export const reminderAfterMs = 2 * 86_400_000;

/** The link fields a check-in uses; ending a link clears exactly these. */
export const linkCheckinFields = ['checkinRepeat', 'checkinNextAt', 'checkinOpen', 'checkinOpenAt', 'checkinRemindAt'];

/**
 * Clears [linkCheckinFields] from link [linkId] unless it is active again (a
 * re-made link keeps the repeat its coach set since). Nothing when it's gone.
 */
export async function clearEndedCheckinFields(store: Store, linkId: string): Promise<void> {
  const path = `coachLinks/${linkId}`;
  await store.transact(async (t) => {
    const link = await t.get(path);
    if (link === null || link.status === 'active' || !linkCheckinFields.some((f) => f in link)) return;
    t.set(path, {}, linkCheckinFields);
  });
}

const dayMs = 86_400_000;
const badRequest = () => new CoachError(400, 'badRequest');

/** Whether [tz] is a string `Intl.DateTimeFormat` accepts as a `timeZone`. */
export function validZone(tz: unknown): tz is string {
  if (typeof tz !== 'string' || tz === '') return false;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

const formats = new Map<string, Intl.DateTimeFormat>();

/** [t]'s wall clock in [tz], as the ms of that clock read as UTC. */
function localAsUtc(t: number, tz: string): number {
  let f = formats.get(tz);
  if (f === undefined) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone: tz,
      hourCycle: 'h23',
      year: 'numeric',
      month: 'numeric',
      day: 'numeric',
      hour: 'numeric',
      minute: 'numeric',
    });
    formats.set(tz, f);
  }
  const p: Record<string, number> = {};
  for (const { type, value } of f.formatToParts(t)) p[type] = Number(value);
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute);
}

/** Minutes only: a transition never falls inside one, so [t] is floored to it. */
const offsetAt = (t: number, tz: string) => localAsUtc(t, tz) - Math.floor(t / 60_000) * 60_000;

/**
 * The instants at which [tz]'s clock reads [wall] (the wall time read as UTC):
 * two when a clock change repeats it, none when it is skipped.
 */
function instantsOf(wall: number, tz: string): number[] {
  const out = new Set<number>();
  for (const off of [offsetAt(wall - dayMs, tz), offsetAt(wall + dayMs, tz)]) {
    if (localAsUtc(wall - off, tz) === wall) out.add(wall - off);
  }
  return [...out].sort((a, b) => a - b);
}

/** The first minute at or after the skipped wall time [wall]: where the clock jumps. */
function afterGap(wall: number, tz: string): number {
  let lo = wall - dayMs - offsetAt(wall - dayMs, tz); // before the jump
  let hi = wall + dayMs - offsetAt(wall + dayMs, tz); // after it
  const before = offsetAt(lo, tz);
  while (hi - lo > 60_000) {
    const mid = Math.floor((lo + (hi - lo) / 2) / 60_000) * 60_000;
    if (offsetAt(mid, tz) === before) lo = mid;
    else hi = mid;
  }
  return hi;
}

/**
 * The first instant strictly after [after] whose local weekday (1 = Monday)
 * and minute of day in [tz] are [weekday] and [minute]. A local time that a
 * clock change skips lands on the first valid minute after it.
 */
export function nextDue(after: number, weekday: number, minute: number, tz: string): number {
  const startDay = Math.floor(localAsUtc(after, tz) / dayMs) * dayMs - dayMs;
  for (let i = 0; i < 10; i++) {
    const day = startDay + i * dayMs;
    if (((new Date(day).getUTCDay() + 6) % 7) + 1 !== weekday) continue;
    const wall = day + minute * 60_000;
    const hits = instantsOf(wall, tz);
    if (hits.length === 0) hits.push(afterGap(wall, tz));
    const next = hits.find((t) => t > after);
    if (next !== undefined) return next;
  }
  throw new Error(`no due time for ${weekday}/${minute} in ${tz}`);
}

/** Stops a write unless [linkId] is still active between [coachUid] and [clientUid]. */
async function requireLinkInTxn(t: Txn, linkId: string, coachUid: unknown, clientUid: unknown): Promise<void> {
  const link = await t.get(`coachLinks/${linkId}`);
  if (link === null || link.status !== 'active' || link.coachUid !== coachUid || link.clientUid !== clientUid) {
    throw new CoachError(403, 'notLinked');
  }
}

/**
 * Writes an open request for the client and makes it the link's one open
 * request, replacing any other, in one transaction. False if [id] exists.
 */
export async function createRequest(
  store: Store,
  linkId: string,
  link: Data,
  parts: CheckinPart[],
  dueAt: number,
  repeat: boolean,
  id: string,
  coachName: string,
): Promise<boolean> {
  const clientUid = String(link.clientUid);
  const dir = `users/${clientUid}/checkinRequests`;
  return store.transact(async (t) => {
    await requireLinkInTxn(t, linkId, link.coachUid, link.clientUid);
    if ((await t.get(`${dir}/${id}`)) !== null) return false;
    const open = await t.query(dir, { where: [['linkId', '==', linkId], ['status', '==', 'open']] });
    for (const [other] of open) t.set(`${dir}/${other}`, { status: 'replaced' }, ['status']);
    t.set(`${dir}/${id}`, { linkId, coachName, parts, createdAt: serverTime, dueAt, repeat, status: 'open' });
    t.set(
      `coachLinks/${linkId}`,
      { checkinOpen: id, checkinOpenAt: dueAt, checkinRemindAt: dueAt + reminderAfterMs },
      ['checkinOpen', 'checkinOpenAt', 'checkinRemindAt'],
    );
    return true;
  });
}

/** [v] as 1–4 distinct check-in parts, or a 400. */
function parsePartList(v: unknown): CheckinPart[] {
  if (!Array.isArray(v) || v.length < 1 || v.length > checkinParts.length) throw badRequest();
  const parts = v as CheckinPart[];
  if (parts.some((p, i) => !checkinParts.includes(p) || parts.indexOf(p) !== i)) throw badRequest();
  return parts;
}

const isInt = (v: unknown, min: number, max: number): v is number =>
  typeof v === 'number' && Number.isInteger(v) && v >= min && v <= max;

/**
 * The coach asks [clientUid] for a check-in now (`now: true`), sets a weekly
 * repeat (`repeat: {weekday, minute, tz}` with `parts`), or clears it
 * (`repeat: null`, which ignores `parts`). Answers the new request's id (null
 * without `now`) and the repeat as stored, with its next due time.
 */
export async function requestCheckin(
  store: Store,
  coachUid: string,
  clientUid: string,
  body: Record<string, unknown>,
  now: number,
): Promise<{ id: string | null; repeat: (CheckinRepeat & { nextAt: number }) | null }> {
  const { linkId, link, coachName } = await requireActiveLink(store, coachUid, clientUid);
  const asksNow = body.now === true;
  const rep = body.repeat;
  if (body.now !== undefined && typeof body.now !== 'boolean') throw badRequest();
  const sets = typeof rep === 'object' && rep !== null && !Array.isArray(rep);
  if (rep !== undefined && rep !== null && !sets) throw badRequest();
  if (!asksNow && rep === undefined) throw badRequest();
  if (!asksNow && rep === null) {
    await store.transact(async (t) => {
      await requireLinkInTxn(t, linkId, coachUid, clientUid);
      t.set(`coachLinks/${linkId}`, {}, ['checkinRepeat', 'checkinNextAt']);
    });
    return { id: null, repeat: null };
  }

  const parts = parsePartList(body.parts);
  let repeat: CheckinRepeat | null = null;
  if (sets) {
    const r = rep as Data;
    if (!isInt(r.weekday, 1, 7) || !isInt(r.minute, 0, 1439)) throw badRequest();
    const profile = (await store.get(`profiles/${clientUid}`))?.tz;
    // The body's zone is only looked at when the profile has none.
    if (!validZone(profile) && !validZone(r.tz)) throw badRequest();
    repeat = { parts, weekday: r.weekday, minute: r.minute, tz: validZone(profile) ? profile : (r.tz as string) };
  }

  if (asksNow) {
    // Outside the transaction on purpose: only the coach triggers requests, and the scheduler must stay uncapped.
    const dayStart = Math.floor(now / dayMs) * dayMs;
    const recent = await store.query(`users/${clientUid}/checkinRequests`, {
      where: [['linkId', '==', linkId]],
      orderBy: ['createdAt', 'desc'],
      limit: maxCheckinsPerDay,
    });
    if (recent.filter(([, d]) => millis(d.createdAt) >= dayStart).length >= maxCheckinsPerDay) {
      throw new CoachError(429, 'tooManyCheckins');
    }
  }

  const nextAt = repeat === null ? 0 : nextDue(now, repeat.weekday, repeat.minute, repeat.tz);
  let id: string | null = null;
  if (asksNow) {
    id = randomUUID();
    await createRequest(store, linkId, link, parts, now, false, id, coachName);
  }
  if (repeat === null) return { id, repeat: null };
  await store.transact(async (t) => {
    await requireLinkInTxn(t, linkId, coachUid, clientUid);
    t.set(`coachLinks/${linkId}`, { checkinRepeat: repeat, checkinNextAt: nextAt }, ['checkinRepeat', 'checkinNextAt']);
  });
  return { id, repeat: { ...repeat, nextAt } };
}
