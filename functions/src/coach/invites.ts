// Coach invites: an 8-character code the coach shows (XXXX-XXXX) or shares as
// a link; only its sha256 is stored, as coach_invites/{sha256(raw)}. Single
// use, 7 days. Accepting one is Task 7's route.

import { randomInt } from 'node:crypto';

import { alphabet, sha256 } from '../mcp/oauth.ts';
import type { Store } from '../mcp/store.ts';

export const inviteTtlMs = 7 * 86_400_000;
export const maxUnusedInvites = 20;

export class CoachError extends Error {
  readonly status: number;
  constructor(status: number, code: string) {
    super(code);
    this.status = status;
  }
}

/** A new invite for [coachUid]: the raw code, and when it stops working. */
export async function createInvite(store: Store, coachUid: string, now: number): Promise<{ raw: string; expiresAt: number }> {
  const mine = await store.query('coach_invites', { where: [['coachUid', '==', coachUid]] });
  // Used and expired invites are history, not a reason to refuse a new one.
  const unused = mine.filter(([, d]) => d.usedAt === undefined && typeof d.expiresAt === 'number' && d.expiresAt > now);
  if (unused.length >= maxUnusedInvites) throw new CoachError(409, 'tooManyInvites');
  const raw = Array.from({ length: 8 }, () => alphabet[randomInt(alphabet.length)]).join('');
  const expiresAt = now + inviteTtlMs;
  await store.set(`coach_invites/${sha256(raw)}`, { coachUid, createdAt: now, expiresAt });
  return { raw, expiresAt };
}
