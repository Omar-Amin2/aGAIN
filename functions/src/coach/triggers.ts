// Coach pushes from Firestore triggers (index.ts wires them): a link accepted
// or ended, a program sent, a client's finished workout or shared photos, a
// check-in asked for or sent; and the 15-minute scheduler that makes a weekly
// repeat's requests and reminds. Pure handlers over [PushDeps], so the tests
// run them on a MemoryStore with a fake messenger.
//
// A trigger can be delivered more than once. Each push is claimed first in
// coach_pushes/{sha256(key)} (server-only: no rule opens it), in a
// transaction, so a second delivery of the same change pushes nothing. A claim
// holds no names: its linkId (so account deletion removes it, links.ts) and an
// expireAt 30 days out (a Firestore TTL policy deletes it, manual-steps.md).

import { sha256 } from '../mcp/oauth.ts';
import { Account, ToolError } from '../mcp/routines.ts';
import { type Data, millis, serverTime } from '../mcp/store.ts';
import {
  type CheckinPart,
  checkinParts,
  clearEndedCheckinFields,
  createRequest,
  nextDue,
  validZone,
} from './checkins.ts';
import { CoachError } from './invites.ts';
import { type PushDeps, notify, pushTag } from './push.ts';

/** A finished workout older than this pushes nothing (the coach sees it in Clients). */
export const eventWindowMs = 12 * 3_600_000;

/** The most workout and PR pushes one link sends in a UTC day. */
export const maxWorkoutPushesPerDay = 10;

const dayMs = 86_400_000;

/** The most shared-photo pushes one link sends in a UTC day (its own count). */
export const maxPhotoPushesPerDay = 10;

const claims = 'coach_pushes';

/** How long a claim is kept (the TTL policy on coach_pushes.expireAt). */
export const claimTtlMs = 30 * 86_400_000;

/**
 * A session finished further ahead of the server's clock than this is refused.
 * The same 24 h the rules allow the phone's clock: a fast phone clock still
 * pushes (the 12 h window stays measured from finishedAt).
 */
const futureSlackMs = 24 * 3_600_000;

/** A new claim's document: a Date, so Firestore stores the Timestamp TTL needs. */
const claimDoc = (deps: PushDeps, linkId: string, extra: Data = {}): Data => ({
  at: serverTime,
  expireAt: new Date(deps.now() + claimTtlMs),
  linkId,
  ...extra,
});

/**
 * True the first time [key] is claimed, false ever after. Pushes are
 * at-most-once by design: the claim is written before the send, so a crash
 * between the two loses that push rather than ever sending it twice.
 */
async function claim(deps: PushDeps, key: string, linkId: string): Promise<boolean> {
  const path = `${claims}/${sha256(key)}`;
  return deps.store.transact(async (t) => {
    if ((await t.get(path)) !== null) return false;
    t.set(path, claimDoc(deps, linkId));
    return true;
  });
}

const nameOf = async (deps: PushDeps, uid: string): Promise<string | null> => {
  const name = (await deps.store.get(`profiles/${uid}`))?.name;
  return typeof name === 'string' ? name : null;
};

/** coachLinks/{id} written: accepted → the coach hears it; ended → the other side does. */
export async function onLinkWritten(deps: PushDeps, id: string, before: Data | null, after: Data | null): Promise<void> {
  if (after === null) return;
  const coachUid = after.coachUid;
  const clientUid = after.clientUid;
  if (typeof coachUid !== 'string' || typeof clientUid !== 'string') return;

  if (after.status === 'active' && before?.status !== 'active') {
    if (!(await claim(deps, `link|${id}|accepted|${millis(after.createdAt)}`, id))) return;
    await notify(deps, coachUid, 'inviteAccepted', { client: await nameOf(deps, clientUid) }, { linkId: id }, 'link');
    return;
  }
  if (before?.status === 'active' && after.status === 'ended') {
    if (!(await claim(deps, `link|${id}|ended|${millis(after.endedAt)}`, id))) return;
    if (after.endedBy === coachUid) {
      await notify(deps, clientUid, 'linkEndedByCoach', { coach: await nameOf(deps, coachUid) }, { linkId: id }, 'link');
    } else {
      await notify(deps, coachUid, 'linkEndedByClient', { client: await nameOf(deps, clientUid) }, { linkId: id }, 'link');
    }
  }
}

/** users/{client}/coachPrograms/{id} created: a pending send on a live link tells the client. */
export async function onProgramCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void> {
  if (doc.status !== 'pending') return;
  const linkId = doc.linkId;
  if (typeof linkId !== 'string' || linkId === '' || linkId.includes('/')) return;
  const link = await deps.store.get(`coachLinks/${linkId}`);
  if (link === null || link.status !== 'active' || link.clientUid !== clientUid) return;
  if (!(await claim(deps, `program|${clientUid}|${id}`, linkId))) return;
  await notify(
    deps,
    clientUid,
    doc.update === true ? 'programUpdated' : 'programSent',
    { coach: typeof doc.coachName === 'string' ? doc.coachName : null, program: typeof doc.name === 'string' ? doc.name : '' },
    { linkId, targetId: id },
    'program',
  );
}

const utcDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);

/**
 * [claim] under a daily cap per link: the claim carries today's UTC day in
 * [dayField], and the cap counts the link's claims with that field and day,
 * so each kind of push has a cap of its own.
 */
async function claimCapped(deps: PushDeps, key: string, linkId: string, dayField: string, cap: number): Promise<boolean> {
  const path = `${claims}/${sha256(key)}`;
  const day = utcDay(deps.now());
  return deps.store.transact(async (t) => {
    if ((await t.get(path)) !== null) return false;
    const today = await t.query(claims, { where: [['linkId', '==', linkId], [dayField, '==', day]] });
    const capped = today.length >= cap;
    // Claimed even when capped, so a later delivery (another day) can't push it.
    t.set(path, claimDoc(deps, linkId, capped ? { [dayField]: day, capped: true } : { [dayField]: day }));
    return !capped;
  });
}

/** The client's active link, as [id, data], or null. */
async function activeLinkOfClient(deps: PushDeps, clientUid: string): Promise<[string, Data] | null> {
  const links = await deps.store.query('coachLinks', { where: [['clientUid', '==', clientUid], ['status', '==', 'active']] });
  return links.length > 0 && typeof links[0][1].coachUid === 'string' ? links[0] : null;
}

/**
 * users/{client}/coachEvents/{sessionId} created by the client's phone after a
 * finished workout synced. Only the id is taken on trust, and the PR count
 * (only the phone can compute it): the session must exist in the synced copy,
 * live and finished, within [eventWindowMs] of its own finishedAt (and not
 * more than 24 h ahead of the clock). One push per
 * session ever, at most [maxWorkoutPushesPerDay] per link a day.
 */
export async function onWorkoutEvent(deps: PushDeps, clientUid: string, sessionId: string, doc: Data): Promise<void> {
  if (doc.kind !== 'workoutFinished') return;
  if (sessionId === '' || sessionId.includes('/')) return;
  const session = await deps.store.get(`users/${clientUid}/sessions/${sessionId}`);
  if (session === null || session.deleted === true || session.deletedAt != null) return;
  const finishedAt = session.finishedAt;
  if (typeof finishedAt !== 'number') return;
  const now = deps.now();
  if (now - finishedAt > eventWindowMs || finishedAt - now > futureSlackMs) return;

  const active = await activeLinkOfClient(deps, clientUid);
  if (active === null) return;
  const [linkId, link] = active;

  const prs = typeof doc.prs === 'number' && Number.isInteger(doc.prs) ? doc.prs : 0;
  const kind = prs > 0 && link.notifyPRs === true ? 'newRecord' : link.notifyWorkouts === true ? 'workoutFinished' : null;
  if (kind === null) return;

  if (!(await claimCapped(deps, `workout|${clientUid}|${sessionId}`, linkId, 'day', maxWorkoutPushesPerDay))) return;

  await notify(deps, link.coachUid as string, kind, { client: await nameOf(deps, clientUid) }, { linkId, targetId: sessionId }, `workout|${sessionId}`);
}

const okId = (v: unknown): v is string => typeof v === 'string' && v !== '' && !v.includes('/');
const textOrNull = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const partsOf = (v: unknown): CheckinPart[] =>
  Array.isArray(v) ? v.filter((p): p is CheckinPart => checkinParts.includes(p as CheckinPart)) : [];

/** Link [linkId] when it is active and [clientUid]'s, else null. */
async function activeLink(deps: PushDeps, linkId: string, clientUid: string): Promise<Data | null> {
  const link = await deps.store.get(`coachLinks/${linkId}`);
  return link !== null && link.status === 'active' && link.clientUid === clientUid && typeof link.coachUid === 'string'
    ? link
    : null;
}

/**
 * users/{client}/checkinRequests/{id} created (by the coach's request or the
 * scheduler): an open request of a live link, due within [eventWindowMs],
 * tells the client once.
 */
export async function onCheckinRequestCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void> {
  if (doc.status !== 'open' || !okId(id)) return;
  const linkId = doc.linkId;
  const dueAt = doc.dueAt;
  if (!okId(linkId) || typeof dueAt !== 'number' || deps.now() - dueAt > eventWindowMs) return;
  if ((await activeLink(deps, linkId, clientUid)) === null) return;
  if (!(await claim(deps, `checkin|req|${clientUid}|${id}`, linkId))) return;
  await notify(
    deps,
    clientUid,
    'checkinRequested',
    { coach: textOrNull(doc.coachName), parts: partsOf(doc.parts) },
    { linkId, targetId: id },
    'checkin',
  );
}

/**
 * users/{client}/checkins/{id} created by the client's sync. Only a check-in
 * that answers an open request of the client's live link counts: the request
 * becomes answered (and stops being the link's open one) in one transaction,
 * and only that answer pushes the coach, so a request makes one push at most
 * however many check-ins name it.
 */
export async function onCheckinCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void> {
  if (doc.deleted === true || !okId(id)) return;
  const linkId = doc.linkId;
  const requestId = doc.requestId;
  const submittedAt = doc.submittedAt;
  if (!okId(linkId) || !okId(requestId)) return;
  if (typeof submittedAt !== 'number' || !Number.isInteger(submittedAt)) return;
  const now = deps.now();
  if (submittedAt - now > futureSlackMs) return;
  const link = await activeLink(deps, linkId, clientUid);
  if (link === null) return;

  const requestPath = `users/${clientUid}/checkinRequests/${requestId}`;
  const linkPath = `coachLinks/${linkId}`;
  const answered = await deps.store.transact(async (t) => {
    const request = await t.get(requestPath);
    if (request === null || request.status !== 'open' || request.linkId !== linkId) return false;
    const current = await t.get(linkPath);
    t.set(requestPath, { status: 'answered', answeredAt: serverTime, checkinId: id }, ['status', 'answeredAt', 'checkinId']);
    if (current?.checkinOpen === requestId) t.set(linkPath, {}, ['checkinOpen', 'checkinOpenAt', 'checkinRemindAt']);
    return true;
  });
  if (!answered || now - submittedAt > eventWindowMs) return;
  if (!(await claim(deps, `checkin|done|${clientUid}|${requestId}`, linkId))) return;
  await notify(
    deps,
    link.coachUid as string,
    'checkinSubmitted',
    { client: await nameOf(deps, clientUid) },
    { linkId, targetId: id },
    'checkin',
  );
}

/** The most photos one share holds (the app's limit). */
const maxPhotosPerShare = 20;

/**
 * users/{client}/coachEvents/{id} created by the client's phone: a finished
 * workout ([onWorkoutEvent]) or photos shared with the coach. Only the ids are
 * taken on trust: the push counts the ones whose record is live and shared
 * with the active link, one push per event, at most [maxPhotoPushesPerDay] a
 * link a day (a cap of its own: workout pushes don't count against it).
 */
export async function onCoachEvent(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void> {
  if (doc.kind === 'workoutFinished') return onWorkoutEvent(deps, clientUid, id, doc);
  if (doc.kind !== 'photosShared' || !okId(id)) return;
  const ids = doc.photoIds;
  if (!Array.isArray(ids) || ids.length < 1 || ids.length > maxPhotosPerShare || !ids.every(okId)) return;

  const active = await activeLinkOfClient(deps, clientUid);
  if (active === null) return;
  const [linkId, link] = active;
  const records = await Promise.all([...new Set(ids)].map((pid) => deps.store.get(`users/${clientUid}/photos/${pid}`)));
  const count = records.filter((r) => r !== null && r.deleted !== true && r.sharedWithLink === linkId).length;
  if (count === 0) return;

  if (!(await claimCapped(deps, `photos|${clientUid}|${id}`, linkId, 'photoDay', maxPhotoPushesPerDay))) return;
  await notify(
    deps,
    link.coachUid as string,
    'photosShared',
    { client: await nameOf(deps, clientUid), count },
    { linkId, targetId: '' },
    'photos',
  );
}

/** Whether [uid]'s backup is on ([Account.requireBackup] doesn't refuse). */
async function backupOn(deps: PushDeps, uid: string): Promise<boolean> {
  try {
    await new Account(deps.store, uid).requireBackup();
    return true;
  } catch (e) {
    if (e instanceof ToolError) return false;
    throw e;
  }
}

/** A stored repeat's parts, weekday and minute, or null when it isn't one. */
function repeatOf(v: unknown): { parts: CheckinPart[]; weekday: number; minute: number; tz: unknown } | null {
  if (typeof v !== 'object' || v === null) return null;
  const r = v as Data;
  const parts = partsOf(r.parts);
  const int = (x: unknown, min: number, max: number) => typeof x === 'number' && Number.isInteger(x) && x >= min && x <= max;
  if (parts.length === 0 || !int(r.weekday, 1, 7) || !int(r.minute, 0, 1439)) return null;
  return { parts, weekday: r.weekday as number, minute: r.minute as number, tz: r.tz };
}

/**
 * One link whose repeat is due: a request when the link is live, the client's
 * backup is on and the due time is within [eventWindowMs]; the next due time
 * in every case. A link no longer active loses its check-in fields.
 */
async function runRepeat(deps: PushDeps, now: number, linkId: string, link: Data): Promise<'created' | 'skipped' | null> {
  const path = `coachLinks/${linkId}`;
  if (link.status !== 'active') {
    await clearEndedCheckinFields(deps.store, linkId);
    return null;
  }
  const dueAt = link.checkinNextAt as number;
  const clientUid = link.clientUid;
  const repeat = repeatOf(link.checkinRepeat);
  const profileTz = okId(clientUid) ? (await deps.store.get(`profiles/${clientUid}`))?.tz : undefined;
  const tz = validZone(profileTz) ? profileTz : repeat?.tz;
  if (!okId(clientUid) || repeat === null || !validZone(tz)) {
    // Nothing a repeat can be made from: stop matching every run.
    await deps.store.transact(async (t) => {
      if ((await t.get(path))?.checkinNextAt === dueAt) t.set(path, {}, ['checkinRepeat', 'checkinNextAt']);
    });
    return null;
  }

  let result: 'created' | 'skipped' | null = 'skipped';
  let requested = false;
  if (now - dueAt <= eventWindowMs && (await backupOn(deps, clientUid))) {
    const id = `r_${pushTag('repeat', linkId)}_${dueAt}`;
    const coachName = (typeof link.coachUid === 'string' ? await nameOf(deps, link.coachUid) : null) ?? '';
    try {
      result = (await createRequest(deps.store, linkId, link, repeat.parts, dueAt, true, id, coachName)) ? 'created' : null;
      requested = true;
    } catch (e) {
      if (!(e instanceof CoachError)) throw e;
      return null; // The link ended meanwhile: the next run clears it.
    }
  }
  // With a request for this due time, the next is at least a day on: a zone
  // moved west would otherwise put a second one later the same day.
  const next = nextDue(requested ? Math.max(now, dueAt + dayMs) : now, repeat.weekday, repeat.minute, tz);
  await deps.store.transact(async (t) => {
    const current = await t.get(path);
    // Unless the coach changed or cleared the repeat meanwhile.
    if (current?.status === 'active' && current.checkinNextAt === dueAt) t.set(path, { checkinNextAt: next }, ['checkinNextAt']);
  });
  return result;
}

/**
 * One link whose reminder is due: the client hears it once when the link is
 * live and its open request is still open. `checkinRemindAt` goes in every
 * case; `checkinOpen` and `checkinOpenAt` stay (plan 5's flag reads them).
 */
async function runReminder(deps: PushDeps, linkId: string, link: Data): Promise<boolean> {
  let reminded = false;
  const clientUid = link.clientUid;
  const open = link.checkinOpen;
  if (link.status === 'active' && okId(clientUid) && okId(open)) {
    const request = await deps.store.get(`users/${clientUid}/checkinRequests/${open}`);
    if (
      request?.status === 'open' &&
      request.linkId === linkId &&
      (await claim(deps, `checkin|remind|${clientUid}|${open}`, linkId))
    ) {
      await notify(
        deps,
        clientUid,
        'checkinReminder',
        { coach: textOrNull(request.coachName), parts: partsOf(request.parts) },
        { linkId, targetId: open },
        'checkin',
      );
      reminded = true;
    }
  }
  const path = `coachLinks/${linkId}`;
  await deps.store.transact(async (t) => {
    // Unless a newer request set its own reminder meanwhile.
    if ((await t.get(path))?.checkinRemindAt === link.checkinRemindAt) t.set(path, {}, ['checkinRemindAt']);
  });
  return reminded;
}

/**
 * The 15-minute scheduler: makes the requests of due weekly repeats, then
 * sends due reminders. A link that fails is logged and left for the next run.
 */
export async function runCheckinSchedule(
  deps: PushDeps,
  now: number,
): Promise<{ created: number; reminded: number; skipped: number }> {
  const out = { created: 0, reminded: 0, skipped: 0 };
  for (const [linkId, link] of await deps.store.query('coachLinks', { where: [['checkinNextAt', '<=', now]] })) {
    try {
      const r = await runRepeat(deps, now, linkId, link);
      if (r !== null) out[r]++;
    } catch (e) {
      console.error(`checkin schedule: repeat of ${linkId} failed`, e);
    }
  }
  for (const [linkId, link] of await deps.store.query('coachLinks', { where: [['checkinRemindAt', '<=', now]] })) {
    try {
      if (await runReminder(deps, linkId, link)) out.reminded++;
    } catch (e) {
      console.error(`checkin schedule: reminder of ${linkId} failed`, e);
    }
  }
  return out;
}
