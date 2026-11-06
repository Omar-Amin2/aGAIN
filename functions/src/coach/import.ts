// A coach's PDF read by AI into a program: POST /api/coach/import, its own
// Cloud Function (coachImport in index.ts: more memory and time, and the
// model's key only there). The PDF is checked before any model call (size,
// that it loads, its pages), the answer is checked with the send route's
// [parseProgram], and only a good answer counts against the coach's month
// (coaches/{uid}.usage {imports, month: 'YYYY-MM' UTC}; a new month starts
// at 0, so nothing resets it). The coach then sends it as any program.
//
// The allowance is read before the model call and counted after it, so
// imports running at once can pass it by up to coachImport's maxInstances.

import { PDFDocument } from 'pdf-lib';

import type { Exercise } from '../mcp/library.ts';
import type { Data, Store } from '../mcp/store.ts';
import { CoachError } from './invites.ts';
import { type ProgramPayload, parseProgram } from './programs.ts';
import { type Request, type Response, answer, bearerUid, fail, json, parseBody, requireCoach } from './server.ts';

/** Gemini's inline request holds 20 MB, and base64 adds a third. */
export const maxPdfBytes = 14 * 1024 * 1024;
export const maxPages = 20;
/** Imports a coach has each month (every coach gets Pro Coach's until plan 10). */
export const importAllowance = 100;
/** Under Hosting's 60 s cut of a rewritten request. */
export const modelDeadlineMs = 50_000;

export type PlanReadErrorKind = 'timeout' | 'refused' | 'failed';

/** Why a [PlanReader] has no answer. */
export class PlanReadError extends Error {
  readonly kind: PlanReadErrorKind;

  constructor(kind: PlanReadErrorKind) {
    super(`plan read ${kind}`);
    this.kind = kind;
  }
}

/** Reads a PDF into the model's JSON answer, or throws a [PlanReadError]. */
export interface PlanReader {
  read(pdf: Buffer): Promise<unknown>;
}

export interface ImportDeps {
  store: Store;
  /** Null while no model is set (IMPORT_MODEL empty): imports are off. */
  reader: PlanReader | null;
  library: Exercise[];
  now(): number;
  /** The PDF's pages, or null when it won't load ([pdfPageCount]). */
  pageCount(pdf: Buffer): Promise<number | null>;
}

/**
 * [pdf]'s page count with pdf-lib, or null when it won't load. An encrypted
 * PDF loads when its page tree is outside object streams (they would be
 * encrypted too).
 */
export async function pdfPageCount(pdf: Buffer): Promise<number | null> {
  try {
    return (await PDFDocument.load(pdf, { ignoreEncryption: true, updateMetadata: false })).getPageCount();
  } catch {
    return null;
  }
}

const isObject = (v: unknown): v is Data => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The PDF in [raw] (base64), or a 400 notAPdf. */
function decodePdf(raw: unknown): Buffer {
  if (typeof raw !== 'string' || raw.length === 0 || raw.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(raw)) {
    throw new CoachError(400, 'notAPdf');
  }
  const pdf = Buffer.from(raw, 'base64');
  if (!pdf.subarray(0, 5).equals(Buffer.from('%PDF-'))) throw new CoachError(400, 'notAPdf');
  return pdf;
}

const monthOf = (ms: number) => new Date(ms).toISOString().slice(0, 7);

/** This month's imports in a coaches/{uid} document. */
function usedIn(doc: Data | null, month: string): number {
  const usage = doc?.usage;
  return isObject(usage) && usage.month === month && typeof usage.imports === 'number' ? usage.imports : 0;
}

export async function importPlan(
  deps: ImportDeps,
  coachUid: string,
  body: Record<string, unknown>,
): Promise<{ program: ProgramPayload; used: number; allowance: number }> {
  if (deps.reader === null) throw new CoachError(503, 'importOff');
  const pdf = decodePdf(body.pdf);
  if (pdf.length > maxPdfBytes) throw new CoachError(413, 'pdfTooLarge');
  const pages = await deps.pageCount(pdf);
  if (pages === null) throw new CoachError(400, 'notAPdf');
  if (pages > maxPages) throw new CoachError(400, 'tooManyPages');
  const path = `coaches/${coachUid}`;
  const month = monthOf(deps.now());
  if (usedIn(await deps.store.get(path), month) >= importAllowance) throw new CoachError(429, 'importsUsedUp');

  let read: unknown;
  try {
    read = await deps.reader.read(pdf);
  } catch (e) {
    if (e instanceof PlanReadError && e.kind === 'timeout') throw new CoachError(504, 'importTimedOut');
    if (!(e instanceof PlanReadError)) console.error('coachImport: reader failed', e);
    throw new CoachError(502, 'importFailed');
  }
  if (!isObject(read) || read.plan === false || read.days === undefined || read.days === null) {
    throw new CoachError(422, 'notAPlan');
  }
  const days = Array.isArray(read.days)
    ? read.days.map((d: unknown) => (isObject(d) ? { ...d, format: 'workout_tracker_routine', version: 2 } : d))
    : read.days;
  let program: ProgramPayload;
  try {
    program = parseProgram({ name: read.name, daysPerWeek: read.daysPerWeek, days }, deps.library);
  } catch (e) {
    if (e instanceof CoachError && e.status === 400) throw new CoachError(502, 'importFailed');
    throw e;
  }

  const used = await deps.store.transact(async (t) => {
    const n = usedIn(await t.get(path), month) + 1;
    t.set(path, { usage: { imports: n, month } }, ['usage']);
    return n;
  });
  return { program, used, allowance: importAllowance };
}

/** POST /api/coach/import, coach-only, answered like the coach API ([answer]). */
export function handleImport(
  req: Request,
  deps: ImportDeps & { verifyIdToken(token: string): Promise<string | null> },
): Promise<Response> {
  return answer('coachImport', async () => {
    if ((req.path.replace(/\/+$/, '') || '/') !== '/api/coach/import') return fail(404, 'notFound');
    const uid = await bearerUid(req, deps.verifyIdToken);
    if (!uid) return fail(401, 'signedOut');
    if (req.method !== 'POST') throw new CoachError(405, 'methodNotAllowed');
    await requireCoach(deps.store, uid);
    return json(200, await importPlan(deps, uid, parseBody(req.body)));
  });
}
