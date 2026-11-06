// Coach links: preview an invite, accept it, end a link, and clean up when an
// account is deleted. A link is coachLinks/{coachUid}_{clientUid}; one active
// coach per client, at most [maxClients] active clients per coach.

import { alphabet, normalizeCode, sha256 } from '../mcp/oauth.ts';
import { type Data, type Store, serverTime } from '../mcp/store.ts';
import { CoachError } from './invites.ts';

export const maxClients = 50;

export interface CoachPreview {
  uid: string;
  name: string;
  bio?: string;
  gym?: string;
  avatarJpeg?: string;
}

const linkId = (coachUid: string, clientUid: string) => `${coachUid}_${clientUid}`;

/** The invite's path for a typed code, or throws invalidCode for a malformed one. */
function invitePath(code: unknown): string {
  const raw = normalizeCode(code);
  if (raw.length !== 8 || [...raw].some((c) => !alphabet.includes(c))) throw new CoachError(404, 'invalidCode');
  return `coach_invites/${sha256(raw)}`;
}

/** Throws for an invite that is unknown, expired or used, in that order. */
function checkInvite(invite: Data | null, now: number): { coachUid: string } {
  if (invite === null || typeof invite.coachUid !== 'string') throw new CoachError(404, 'invalidCode');
  if (typeof invite.expiresAt !== 'number' || invite.expiresAt <= now) throw new CoachError(410, 'expired');
  if (invite.usedAt !== undefined) throw new CoachError(410, 'used');
  return { coachUid: invite.coachUid };
}

/** Who the code belongs to, for the client to confirm before accepting. */
export async function previewInvite(
  store: Store,
  readAvatar: (uid: string, version: number) => Promise<Buffer | null>,
  code: unknown,
  now: number,
): Promise<{ coach: CoachPreview }> {
  const { coachUid } = checkInvite(await store.get(invitePath(code)), now);
  const profile = (await store.get(`profiles/${coachUid}`)) ?? {};
  const coach: CoachPreview = { uid: coachUid, name: typeof profile.name === 'string' ? profile.name : '' };
  if (typeof profile.bio === 'string' && profile.bio !== '') coach.bio = profile.bio;
  if (typeof profile.gym === 'string' && profile.gym !== '') coach.gym = profile.gym;
  if (typeof profile.photoVersion === 'number') {
    // A missing or unreadable file only means no photo.
    const jpeg = await readAvatar(coachUid, profile.photoVersion).catch(() => null);
    if (jpeg !== null && jpeg.length > 0) coach.avatarJpeg = jpeg.toString('base64');
  }
  return { coach };
}

/**
 * Links [clientUid] to the coach who issued [code], in one transaction: every
 * check passes before anything is written, so a failure writes nothing.
 * Re-accepting an ended link reactivates its document; accepting while already
 * actively linked to the same coach is a success that keeps the link (and its
 * notification settings) and only updates the body scope.
 */
export async function acceptInvite(store: Store, clientUid: string, code: unknown, body: boolean, now: number): Promise<{ linkId: string }> {
  const path = invitePath(code);
  return store.transact(async (t) => {
    const { coachUid } = checkInvite(await t.get(path), now);
    if (coachUid === clientUid) throw new CoachError(400, 'ownCode');
    const id = linkId(coachUid, clientUid);
    const mine = await t.query('coachLinks', { where: [['clientUid', '==', clientUid], ['status', '==', 'active']] });
    if (mine.some(([, d]) => d.coachUid !== coachUid)) throw new CoachError(409, 'alreadyCoached');
    const existing = mine.find(([i]) => i === id)?.[1] ?? null;
    if (existing === null) {
      const theirs = await t.query('coachLinks', { where: [['coachUid', '==', coachUid], ['status', '==', 'active']] });
      if (theirs.length >= maxClients) throw new CoachError(409, 'coachFull');
    }
    t.set(path, { usedAt: now, usedBy: clientUid }, ['usedAt', 'usedBy']);
    if (existing !== null) {
      t.set(`coachLinks/${id}`, { scopes: { body } }, ['scopes']);
    } else {
      t.set(`coachLinks/${id}`, {
        coachUid,
        clientUid,
        status: 'active',
        scopes: { body },
        createdAt: serverTime,
        endedAt: null,
        endedBy: null,
        notifyWorkouts: false,
        notifyPRs: false,
      });
    }
    return { linkId: id };
  });
}

/** The write that ends a link, saying who ended it (the push names them). */
const ended = (by: string) => ({ status: 'ended', endedAt: serverTime, endedBy: by });
const endedFields = ['status', 'endedAt', 'endedBy'];

/**
 * Ends a link for either of its two people. Ending an ended link changes nothing.
 * (A client's phone may also end it directly, leaving `endedBy` null.)
 */
export async function endLink(store: Store, uid: string, id: string): Promise<void> {
  const link = await store.get(`coachLinks/${id}`);
  if (link === null) throw new CoachError(404, 'notFound');
  if (link.coachUid !== uid && link.clientUid !== uid) throw new CoachError(403, 'notYourLink');
  if (link.status === 'ended') return;
  await store.set(`coachLinks/${id}`, ended(uid), endedFields);
}

/**
 * The coach's push switches for one active client: [body] gives `workouts`
 * and/or `prs` as booleans and nothing else. Answers both switches as stored.
 */
export async function setNotify(
  store: Store,
  coachUid: string,
  linkId: string,
  body: Record<string, unknown>,
): Promise<{ notifyWorkouts: boolean; notifyPRs: boolean }> {
  const keys = Object.keys(body);
  if (keys.length === 0 || keys.some((k) => (k !== 'workouts' && k !== 'prs') || typeof body[k] !== 'boolean')) {
    throw new CoachError(400, 'badRequest');
  }
  const path = `coachLinks/${linkId}`;
  return store.transact(async (t) => {
    const link = await t.get(path);
    if (link === null) throw new CoachError(404, 'notFound');
    if (link.coachUid !== coachUid) throw new CoachError(403, 'notYourLink');
    if (link.status !== 'active') throw new CoachError(403, 'notLinked');
    const out = {
      notifyWorkouts: typeof body.workouts === 'boolean' ? body.workouts : link.notifyWorkouts === true,
      notifyPRs: typeof body.prs === 'boolean' ? body.prs : link.notifyPRs === true,
    };
    const fields = [...(typeof body.workouts === 'boolean' ? ['notifyWorkouts'] : []), ...(typeof body.prs === 'boolean' ? ['notifyPRs'] : [])];
    t.set(path, out, fields);
    return out;
  });
}

/**
 * Account deletion: ends every active link where [uid] is coach or client,
 * deletes those links' push claims, their invites, templates, import usage
 * (coaches/{uid}) and profile. Safe to run twice.
 */
export async function cleanUpCoachData(store: Store, uid: string): Promise<void> {
  // First: the "ended coaching" push (coach/triggers.ts) reads this profile
  // for the name, and a deleted account has none to show.
  await store.delete(`profiles/${uid}`);
  for (const field of ['coachUid', 'clientUid']) {
    for (const [id, d] of await store.query('coachLinks', { where: [[field, '==', uid]] })) {
      if (d.status === 'active') await store.set(`coachLinks/${id}`, ended(uid), endedFields);
      // The push claims of the link (coach/triggers.ts). The end just written
      // may still add one; the TTL on expireAt removes that one.
      for (const [claim] of await store.query('coach_pushes', { where: [['linkId', '==', id]] })) {
        await store.delete(`coach_pushes/${claim}`);
      }
    }
  }
  for (const [id] of await store.query('coach_invites', { where: [['coachUid', '==', uid]] })) {
    await store.delete(`coach_invites/${id}`);
  }
  for (const [id] of await store.query(`coaches/${uid}/templates`)) {
    await store.delete(`coaches/${uid}/templates/${id}`);
  }
  // The import allowance's count (coach/import.ts).
  await store.delete(`coaches/${uid}`);
}
