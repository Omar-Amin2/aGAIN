// Coach pushes from Firestore triggers (index.ts wires them): a link accepted
// or ended, a program sent, a client's finished workout. Pure handlers over
// [PushDeps], so the tests run them on a MemoryStore with a fake messenger.
//
// A trigger can be delivered more than once. Each push is claimed first in
// coach_pushes/{sha256(key)} (server-only: no rule opens it), in a
// transaction, so a second delivery of the same change pushes nothing. A claim
// holds no names: its linkId (so account deletion removes it, links.ts) and an
// expireAt 30 days out (a Firestore TTL policy deletes it, manual-steps.md).

import { sha256 } from '../mcp/oauth.ts';
import { type Data, serverTime } from '../mcp/store.ts';
import { type PushDeps, notify } from './push.ts';

/** A finished workout older than this pushes nothing (the coach sees it in Clients). */
export const eventWindowMs = 12 * 3_600_000;

/** The most workout and PR pushes one link sends in a UTC day. */
export const maxWorkoutPushesPerDay = 10;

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

/** A server time's ms, as either store gives it back ({millis}); 0 for none. */
const millis = (v: unknown): number =>
  typeof v === 'number' ? v : typeof (v as { millis?: unknown } | null)?.millis === 'number' ? (v as { millis: number }).millis : 0;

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

  const links = await deps.store.query('coachLinks', { where: [['clientUid', '==', clientUid], ['status', '==', 'active']] });
  if (links.length === 0) return;
  const [linkId, link] = links[0];
  if (typeof link.coachUid !== 'string') return;

  const prs = typeof doc.prs === 'number' && Number.isInteger(doc.prs) ? doc.prs : 0;
  const kind = prs > 0 && link.notifyPRs === true ? 'newRecord' : link.notifyWorkouts === true ? 'workoutFinished' : null;
  if (kind === null) return;

  const path = `${claims}/${sha256(`workout|${clientUid}|${sessionId}`)}`;
  const day = utcDay(now);
  const claimed = await deps.store.transact(async (t) => {
    if ((await t.get(path)) !== null) return false;
    const today = await t.query(claims, { where: [['linkId', '==', linkId], ['day', '==', day]] });
    const capped = today.length >= maxWorkoutPushesPerDay;
    // Claimed even when capped, so a later delivery (another day) can't push it.
    t.set(path, claimDoc(deps, linkId, capped ? { day, capped: true } : { day }));
    return !capped;
  });
  if (!claimed) return;

  await notify(deps, link.coachUid, kind, { client: await nameOf(deps, clientUid) }, { linkId, targetId: sessionId }, `workout|${sessionId}`);
}
