// The coach REST API over plain requests, like src/mcp/server.ts: [handle]
// takes a Request and answers a Response, so the Cloud Function (index.ts)
// and the tests both wrap it. Served at /api/coach/** through Hosting.
//
// Every route needs a valid Firebase ID token (401 signedOut). Only coach-only
// routes also need coach_access/{uid} (403 notAllowed); preview, accept, end and
// accepting a program are open to any signed-in account, because any client can
// accept an invite (and a program is accepted by its client).

import type { Request, Response } from '../mcp/server.ts';
import type { Exercise } from '../mcp/library.ts';
import type { Store } from '../mcp/store.ts';
import { CoachError, createInvite } from './invites.ts';
import { requestCheckin } from './checkins.ts';
import { acceptInvite, endLink, previewInvite, setNotify } from './links.ts';
import { acceptProgram, parseProgram, sendProgram } from './programs.ts';
import { deleteTemplate, saveTemplate } from './templates.ts';

export type { Request, Response };

export interface CoachDeps {
  store: Store;
  /** The uid of a Firebase ID token, or null. */
  verifyIdToken(token: string): Promise<string | null>;
  now(): number;
  /** The bundled exercise library, which a sent program's exercises must come from or add to. */
  library: Exercise[];
  /** The coach's avatar file (users/{uid}/avatar/{version}.jpg), or null if there is none. */
  readAvatar(uid: string, version: number): Promise<Buffer | null>;
}

/** The largest program or template body, in bytes. */
const maxProgramBytes = 256_000;

const base = 'https://againgym.web.app';

export function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...headers }, body: JSON.stringify(body) };
}

export const fail = (status: number, error: string, headers?: Record<string, string>) => json(status, { error }, headers);

/** A coach-only route's gate. */
export async function requireCoach(store: Store, uid: string): Promise<void> {
  if ((await store.get(`coach_access/${uid}`)) === null) throw new CoachError(403, 'notAllowed');
}

/** The request's JSON object body; anything else is a 400. */
export function parseBody(raw: string): Record<string, unknown> {
  try {
    const v: unknown = JSON.parse(raw === '' ? '{}' : raw);
    if (typeof v === 'object' && v !== null && !Array.isArray(v)) return v as Record<string, unknown>;
  } catch {
    // falls through
  }
  throw new CoachError(400, 'badRequest');
}

/** The uid of the request's Bearer ID token, or null. */
export async function bearerUid(req: Request, verifyIdToken: (token: string) => Promise<string | null>): Promise<string | null> {
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.authorization ?? '');
  return m ? verifyIdToken(m[1]) : null;
}

/**
 * [run]'s answer, with a [CoachError] as its status and anything else as a
 * 500 internal, logged under [name].
 */
export async function answer(name: string, run: () => Promise<Response>): Promise<Response> {
  try {
    return await run();
  } catch (e) {
    if (e instanceof CoachError) return fail(e.status, e.message);
    // Never rethrown: the app gets JSON it can read, and the log gets the cause.
    console.error(`${name}: unexpected error`, e);
    return fail(500, 'internal');
  }
}

export function handle(req: Request, deps: CoachDeps): Promise<Response> {
  return answer('coach', () => route(req, deps));
}

async function route(req: Request, deps: CoachDeps): Promise<Response> {
  const path = req.path.replace(/\/+$/, '') || '/';
  const uid = await bearerUid(req, deps.verifyIdToken);
  if (!uid) return fail(401, 'signedOut');
  const post = (): void => {
    if (req.method !== 'POST') throw new CoachError(405, 'methodNotAllowed');
  };
  if (path === '/api/coach/invites') {
    post();
    await requireCoach(deps.store, uid);
    const { raw, expiresAt } = await createInvite(deps.store, uid, deps.now());
    return json(201, { code: `${raw.slice(0, 4)}-${raw.slice(4)}`, link: `${base}/c/${raw}`, expiresAt });
  }
  if (path === '/api/coach/invites/preview') {
    post();
    return json(200, await previewInvite(deps.store, deps.readAvatar, parseBody(req.body).code, deps.now()));
  }
  if (path === '/api/coach/links/accept') {
    post();
    const b = parseBody(req.body);
    if (typeof b.body !== 'boolean') throw new CoachError(400, 'badRequest');
    return json(201, await acceptInvite(deps.store, uid, b.code, b.body, deps.now()));
  }
  const end = /^\/api\/coach\/links\/([^/]+)\/end$/.exec(path);
  if (end) {
    post();
    let id: string;
    try {
      id = decodeURIComponent(end[1]);
    } catch {
      throw new CoachError(404, 'notFound');
    }
    await endLink(deps.store, uid, id);
    return json(200, {});
  }
  const switches = /^\/api\/coach\/links\/([^/]+)\/notify$/.exec(path);
  if (switches) {
    post();
    await requireCoach(deps.store, uid);
    return json(200, await setNotify(deps.store, uid, decodeId(switches[1]), parseBody(req.body)));
  }
  const send = /^\/api\/coach\/clients\/([^/]+)\/programs$/.exec(path);
  if (send) {
    post();
    await requireCoach(deps.store, uid);
    const client = decodeId(send[1]);
    const payload = parseProgram(programBody(req.body), deps.library);
    return json(201, await sendProgram(deps.store, uid, client, payload, deps.now()));
  }
  const checkin = /^\/api\/coach\/clients\/([^/]+)\/checkins$/.exec(path);
  if (checkin) {
    post();
    await requireCoach(deps.store, uid);
    return json(201, await requestCheckin(deps.store, uid, decodeId(checkin[1]), parseBody(req.body), deps.now()));
  }
  const start = /^\/api\/coach\/programs\/([^/]+)\/accept$/.exec(path);
  if (start) {
    post();
    const id = decodeId(start[1]);
    return json(200, await acceptProgram(deps.store, uid, id, parseBody(req.body).folder, deps.library, deps.now()));
  }
  if (path === '/api/coach/templates') {
    post();
    await requireCoach(deps.store, uid);
    const b = programBody(req.body);
    if (b.id !== undefined && typeof b.id !== 'string') throw new CoachError(400, 'badRequest');
    return json(201, await saveTemplate(deps.store, uid, b.id, parseProgram(b, deps.library)));
  }
  const del = /^\/api\/coach\/templates\/([^/]+)\/delete$/.exec(path);
  if (del) {
    post();
    await requireCoach(deps.store, uid);
    await deleteTemplate(deps.store, uid, decodeId(del[1]));
    return json(200, {});
  }
  return fail(404, 'notFound');
}

function decodeId(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch {
    throw new CoachError(404, 'notFound');
  }
}

/** A program route's body: too big is a 400 invalidProgram, not JSON a 400 badRequest. */
function programBody(raw: string): Record<string, unknown> {
  if (Buffer.byteLength(raw) > maxProgramBytes) throw new CoachError(400, 'invalidProgram');
  return parseBody(raw);
}
