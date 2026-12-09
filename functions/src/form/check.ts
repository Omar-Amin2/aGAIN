// Exercise form critique endpoint: POST /api/form/check.
// Verifies Firebase ID token, enforces UTC daily/monthly quotas in
// form_check_usage/{uid}, validates MP4 header/size/duration, calls
// GeminiFormReviewer, and increments usage only on valid parsed critiques.

import { CoachError } from '../coach/invites.ts';
import { type Request, type Response, answer, bearerUid, fail, json, parseBody } from '../coach/server.ts';
import type { Data, Store } from '../mcp/store.ts';
import { FormReadError, type FormReviewer } from './gemini.ts';
import { formCheckPrompt } from './prompt.ts';

export const maxVideoBytes = 12 * 1024 * 1024;
export const maxDurationSec = 30;

// Generous limits while testing; tighten to 5/day and 30/month before general release.
export const dailyFormCheckLimit = 50;
export const monthlyFormCheckLimit = 300;

const cameraAngles = new Set(['side', 'front', 'angle45', 'back', 'obstructed'] as const);
const checkpointStatuses = new Set(['good', 'needsWork', 'unclear'] as const);

export type FormCameraAngle = 'side' | 'front' | 'angle45' | 'back' | 'obstructed';
export type CheckpointStatus = 'good' | 'needsWork' | 'unclear';

export interface FormCheckpoint {
  name: string;
  status: CheckpointStatus;
  timestampSec: number;
  note: string;
}

export interface FormCritique {
  cameraAngle: FormCameraAngle;
  angleNote: string;
  score: number;
  summary: string;
  topFix: string;
  checkpoints: FormCheckpoint[];
}

export interface FormCheckUsage {
  usedToday: number;
  dailyLimit: number;
  remainingToday: number;
  usedMonth: number;
  monthlyLimit: number;
  remainingMonth: number;
}

export interface FormCheckDeps {
  store: Store;
  /** Null while FORM_CHECK_MODEL is empty: feature is off (503 formCheckOff). */
  reviewer: FormReviewer | null;
  now(): number;
  verifyIdToken(token: string): Promise<string | null>;
}

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const dayOf = (ms: number) => new Date(ms).toISOString().slice(0, 10);
const monthOf = (ms: number) => new Date(ms).toISOString().slice(0, 7);

function usageIn(doc: Data | null, day: string, month: string): { dayCount: number; monthCount: number } {
  const dayCount = doc?.day === day && typeof doc.dayCount === 'number' ? doc.dayCount : 0;
  const monthCount = doc?.month === month && typeof doc.monthCount === 'number' ? doc.monthCount : 0;
  return { dayCount, monthCount };
}

function decodeMp4(raw: unknown): Buffer {
  if (typeof raw !== 'string' || raw.length === 0 || raw.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(raw)) {
    throw new CoachError(400, 'notAVideo');
  }
  const buf = Buffer.from(raw, 'base64');
  // ISO BMFF / MP4 starts with a box whose 4-byte type at offset 4 is 'ftyp'.
  if (buf.length < 12 || buf.subarray(4, 8).toString('ascii') !== 'ftyp') {
    throw new CoachError(400, 'notAVideo');
  }
  return buf;
}

function boundedStrings(raw: unknown, maxItems: number, maxLen: number): string[] {
  if (!Array.isArray(raw)) return [];
  const out: string[] = [];
  for (const item of raw) {
    if (typeof item !== 'string') continue;
    const trimmed = item.trim();
    if (trimmed !== '') out.push(trimmed.slice(0, maxLen));
    if (out.length >= maxItems) break;
  }
  return out;
}

/**
 * Validates and normalizes the model's JSON critique against [durationSec].
 * Throws 502 formCheckFailed if the payload is malformed, or 422 wrongExercise
 * if the clip clearly shows another movement.
 */
export function parseCritique(raw: unknown, durationSec: number): FormCritique {
  if (!isObject(raw)) throw new CoachError(502, 'formCheckFailed');
  if (raw.exerciseMatch === false) throw new CoachError(422, 'wrongExercise');
  if (typeof raw.cameraAngle !== 'string' || !cameraAngles.has(raw.cameraAngle as FormCameraAngle)) {
    throw new CoachError(502, 'formCheckFailed');
  }
  const cameraAngle = raw.cameraAngle as FormCameraAngle;
  if (typeof raw.score !== 'number' || !Number.isFinite(raw.score)) {
    throw new CoachError(502, 'formCheckFailed');
  }
  const score = Math.max(0, Math.min(10, Math.round(raw.score)));
  const summary = typeof raw.summary === 'string' ? raw.summary.trim().slice(0, 600) : '';
  if (summary === '') throw new CoachError(502, 'formCheckFailed');
  const angleNote = typeof raw.angleNote === 'string' ? raw.angleNote.trim().slice(0, 300) : '';
  const topFix = typeof raw.topFix === 'string' ? raw.topFix.trim().slice(0, 300) : '';
  if (!Array.isArray(raw.checkpoints)) throw new CoachError(502, 'formCheckFailed');

  const checkpoints: FormCheckpoint[] = [];
  for (const cp of raw.checkpoints.slice(0, 12)) {
    if (!isObject(cp)) throw new CoachError(502, 'formCheckFailed');
    const name = typeof cp.name === 'string' ? cp.name.trim().slice(0, 80) : '';
    if (name === '') throw new CoachError(502, 'formCheckFailed');
    if (typeof cp.status !== 'string' || !checkpointStatuses.has(cp.status as CheckpointStatus)) {
      throw new CoachError(502, 'formCheckFailed');
    }
    if (typeof cp.timestampSec !== 'number' || !Number.isFinite(cp.timestampSec)) {
      throw new CoachError(502, 'formCheckFailed');
    }
    const clamped = Math.max(0, Math.min(durationSec, cp.timestampSec));
    const timestampSec = Math.round(clamped * 10) / 10;
    const note = typeof cp.note === 'string' ? cp.note.trim().slice(0, 300) : '';
    checkpoints.push({ name, status: cp.status as CheckpointStatus, timestampSec, note });
  }
  return { cameraAngle, angleNote, score, summary, topFix, checkpoints };
}

export async function checkForm(
  deps: FormCheckDeps,
  uid: string,
  body: Record<string, unknown>,
): Promise<{ critique: FormCritique; usage: FormCheckUsage }> {
  if (deps.reviewer === null) throw new CoachError(503, 'formCheckOff');

  const video = decodeMp4(body.video);
  if (video.length > maxVideoBytes) throw new CoachError(413, 'videoTooLarge');

  const durationSec = body.durationSec;
  if (typeof durationSec !== 'number' || !Number.isFinite(durationSec) || durationSec <= 0) {
    throw new CoachError(400, 'badRequest');
  }
  if (durationSec > maxDurationSec) throw new CoachError(400, 'videoTooLong');

  const exerciseName = typeof body.exerciseName === 'string' ? body.exerciseName.trim().slice(0, 120) : '';
  if (exerciseName === '') throw new CoachError(400, 'badRequest');

  const nowMs = deps.now();
  const day = dayOf(nowMs);
  const month = monthOf(nowMs);
  const usagePath = `form_check_usage/${uid}`;
  const current = usageIn(await deps.store.get(usagePath), day, month);
  if (current.dayCount >= dailyFormCheckLimit) throw new CoachError(429, 'dailyLimitReached');
  if (current.monthCount >= monthlyFormCheckLimit) throw new CoachError(429, 'monthlyLimitReached');

  const equipmentType =
    typeof body.equipmentType === 'string' && body.equipmentType.trim() !== ''
      ? body.equipmentType.trim().slice(0, 60)
      : 'Other';
  const primaryMuscles = boundedStrings(body.primaryMuscles, 8, 60);
  const instructions = boundedStrings(body.instructions, 15, 300);
  const cues = boundedStrings(body.cues, 10, 200);
  const locale = body.locale === 'ar' ? 'ar' : 'en';

  const prompt = formCheckPrompt({
    exerciseName,
    equipmentType,
    primaryMuscles,
    instructions,
    cues,
    locale,
  });

  let raw: unknown;
  try {
    raw = await deps.reviewer.review(video, prompt);
  } catch (e) {
    if (e instanceof FormReadError && e.kind === 'timeout') throw new CoachError(504, 'formCheckTimedOut');
    if (e instanceof FormReadError && e.kind === 'refused') throw new CoachError(422, 'formCheckRefused');
    if (!(e instanceof FormReadError)) console.error('formCheck: reviewer failed', e);
    throw new CoachError(502, 'formCheckFailed');
  }

  const critique = parseCritique(raw, durationSec);
  const usage = await deps.store.transact(async (t) => {
    const latest = usageIn(await t.get(usagePath), day, month);
    const usedToday = latest.dayCount + 1;
    const usedMonth = latest.monthCount + 1;
    t.set(usagePath, { day, dayCount: usedToday, month, monthCount: usedMonth });
    return {
      usedToday,
      dailyLimit: dailyFormCheckLimit,
      remainingToday: Math.max(0, dailyFormCheckLimit - usedToday),
      usedMonth,
      monthlyLimit: monthlyFormCheckLimit,
      remainingMonth: Math.max(0, monthlyFormCheckLimit - usedMonth),
    };
  });

  return { critique, usage };
}

/** Deletes [uid]'s server-only form-check quota document on account deletion. */
export async function cleanUpFormCheckUsage(store: Store, uid: string): Promise<void> {
  await store.delete(`form_check_usage/${uid}`);
}

/** POST /api/form/check, authenticated with a Firebase ID token. */
export function handleFormCheck(req: Request, deps: FormCheckDeps): Promise<Response> {
  return answer('formCheck', async () => {
    if ((req.path.replace(/\/+$/, '') || '/') !== '/api/form/check') return fail(404, 'notFound');
    const uid = await bearerUid(req, deps.verifyIdToken);
    if (!uid) return fail(401, 'signedOut');
    if (req.method !== 'POST') throw new CoachError(405, 'methodNotAllowed');
    return json(200, await checkForm(deps, uid, parseBody(req.body)));
  });
}
