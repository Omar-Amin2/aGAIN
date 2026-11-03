// The coach REST API over plain requests, like src/mcp/server.ts: [handle]
// takes a Request and answers a Response, so the Cloud Function (index.ts)
// and the tests both wrap it. Served at /api/coach/** through Hosting.
//
// Every route needs a valid Firebase ID token (401 signedOut). Only coach-only
// routes also need coach_access/{uid} (403 notAllowed); preview, accept and end
// are open to any signed-in account, because any client can accept an invite.

import type { Request, Response } from '../mcp/server.ts';
import type { Store } from '../mcp/store.ts';
import { CoachError, createInvite } from './invites.ts';

export type { Request, Response };

export interface CoachDeps {
  store: Store;
  /** The uid of a Firebase ID token, or null. */
  verifyIdToken(token: string): Promise<string | null>;
  now(): number;
}

const base = 'https://againgym.web.app';

function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...headers }, body: JSON.stringify(body) };
}

const fail = (status: number, error: string, headers?: Record<string, string>) => json(status, { error }, headers);

/** A coach-only route's gate. */
async function requireCoach(store: Store, uid: string): Promise<void> {
  if ((await store.get(`coach_access/${uid}`)) === null) throw new CoachError(403, 'notAllowed');
}

export async function handle(req: Request, deps: CoachDeps): Promise<Response> {
  const path = req.path.replace(/\/+$/, '') || '/';
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.authorization ?? '');
  const uid = m ? await deps.verifyIdToken(m[1]) : null;
  if (!uid) return fail(401, 'signedOut');
  try {
    if (path === '/api/coach/invites') {
      if (req.method !== 'POST') return fail(405, 'methodNotAllowed', { allow: 'POST' });
      await requireCoach(deps.store, uid);
      const { raw, expiresAt } = await createInvite(deps.store, uid, deps.now());
      return json(201, { code: `${raw.slice(0, 4)}-${raw.slice(4)}`, link: `${base}/c/${raw}`, expiresAt });
    }
    return fail(404, 'notFound');
  } catch (e) {
    if (e instanceof CoachError) return fail(e.status, e.message);
    throw e;
  }
}
