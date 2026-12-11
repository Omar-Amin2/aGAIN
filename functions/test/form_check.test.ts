// Form check endpoint & Gemini reviewer tests (src/form/check.ts, gemini.ts, prompt.ts).
// No test calls the network: the reviewer and Gemini's fetch are fakes.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
  type FormCheckDeps,
  dailyFormCheckLimit,
  handleFormCheck,
  maxDurationSec,
  maxVideoBytes,
  monthlyFormCheckLimit,
  parseCritique,
} from '../src/form/check.ts';
import { FormReadError, type FormReviewer, GeminiFormReviewer } from '../src/form/gemini.ts';
import { formCheckPrompt } from '../src/form/prompt.ts';
import { MemoryStore } from '../src/mcp/store.ts';

function makeMp4(extraBytes = 0): Buffer {
  // Minimal valid ISO BMFF header with 'ftyp' box at offset 4.
  const header = Buffer.from([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32]);
  return extraBytes > 0 ? Buffer.concat([header, Buffer.alloc(extraBytes)]) : header;
}

const sampleCritique = {
  cameraAngle: 'side',
  angleNote: '',
  score: 8,
  summary: 'Solid squat depth and bar path over mid-foot.',
  topFix: 'Keep your chest up out of the hole.',
  checkpoints: [
    { name: 'Descent', status: 'good', timestampSec: 2.1, note: 'Controlled lowering.' },
    { name: 'Bottom position', status: 'needsWork', timestampSec: 4.4, note: 'Slight forward torso lean.' },
  ],
};

class FakeReviewer implements FormReviewer {
  calls = 0;
  lastPrompt = '';
  reply: () => Promise<unknown>;

  constructor(reply: () => Promise<unknown> = async () => sampleCritique) {
    this.reply = reply;
  }

  review(_video: Buffer, prompt: string): Promise<unknown> {
    this.calls++;
    this.lastPrompt = prompt;
    return this.reply();
  }
}

const t0 = Date.UTC(2026, 11, 9, 10);

function setup(opts: { reviewer?: FakeReviewer | null } = {}) {
  let clock = t0;
  const store = new MemoryStore(() => clock);
  const reviewer = opts.reviewer === undefined ? new FakeReviewer() : opts.reviewer;
  const deps: FormCheckDeps = {
    store,
    reviewer,
    now: () => clock,
    verifyIdToken: async (t) => (t === 'good' ? 'user1' : null),
  };
  return { store, deps, reviewer, setNow: (ms: number) => (clock = ms) };
}

async function post(
  deps: FormCheckDeps,
  body: unknown,
  opts: { method?: string; token?: string; path?: string } = {},
) {
  const r = await handleFormCheck(
    {
      method: opts.method ?? 'POST',
      path: opts.path ?? '/api/form/check',
      query: {},
      headers: { authorization: `Bearer ${opts.token ?? 'good'}` },
      body: JSON.stringify(body),
    },
    deps,
  );
  return { status: r.status, body: JSON.parse(r.body) as Record<string, unknown> };
}

const validBody = (overrides: Record<string, unknown> = {}) => ({
  video: makeMp4(64).toString('base64'),
  durationSec: 12,
  exerciseName: 'Barbell Squat',
  equipmentType: 'Barbell',
  primaryMuscles: ['quadriceps', 'glutes'],
  instructions: ['Brace core', 'Sit between heels'],
  cues: ['Knees follow toes'],
  locale: 'en',
  ...overrides,
});

test('valid MP4 returns 200 critique + usage and passes exercise context in prompt', async () => {
  const { deps, store, reviewer } = setup();
  const r = await post(deps, validBody());
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, {
    critique: sampleCritique,
    usage: {
      usedToday: 1,
      dailyLimit: dailyFormCheckLimit,
      remainingToday: dailyFormCheckLimit - 1,
      usedMonth: 1,
      monthlyLimit: monthlyFormCheckLimit,
      remainingMonth: monthlyFormCheckLimit - 1,
    },
  });
  assert.deepEqual(store.docs.get('form_check_usage/user1'), {
    day: '2026-12-09',
    dayCount: 1,
    month: '2026-12',
    monthCount: 1,
  });
  assert.equal(reviewer!.calls, 1);
  assert.ok(reviewer!.lastPrompt.includes('Barbell Squat'));
  assert.ok(!reviewer!.lastPrompt.includes('Knees follow toes'));
  assert.ok(reviewer!.lastPrompt.includes('"unclear"'));
  assert.ok(reviewer!.lastPrompt.indexOf('"checkpoints"') < reviewer!.lastPrompt.indexOf('"score"'));
});

test('enforces daily and monthly UTC limits, rolls over cleanly, and skips charging on failures', async () => {
  const { deps, store, reviewer, setNow } = setup();
  store.docs.set('form_check_usage/user1', {
    day: '2026-12-09',
    dayCount: dailyFormCheckLimit,
    month: '2026-12',
    monthCount: dailyFormCheckLimit,
  });
  const dailyBlocked = await post(deps, validBody());
  assert.deepEqual(dailyBlocked, { status: 429, body: { error: 'dailyLimitReached' } });
  assert.equal(reviewer!.calls, 0);

  // Next UTC day resets dayCount while keeping monthCount.
  setNow(Date.UTC(2026, 11, 10, 0, 5));
  const nextDay = await post(deps, validBody());
  assert.equal(nextDay.status, 200);
  assert.deepEqual(store.docs.get('form_check_usage/user1'), {
    day: '2026-12-10',
    dayCount: 1,
    month: '2026-12',
    monthCount: dailyFormCheckLimit + 1,
  });

  // Monthly cap blocks even if today's count is 0.
  store.docs.set('form_check_usage/user1', {
    day: '2026-12-10',
    dayCount: 0,
    month: '2026-12',
    monthCount: monthlyFormCheckLimit,
  });
  const monthlyBlocked = await post(deps, validBody());
  assert.deepEqual(monthlyBlocked, { status: 429, body: { error: 'monthlyLimitReached' } });
  assert.equal(reviewer!.calls, 1);

  // Next UTC month resets both day and month counters.
  setNow(Date.UTC(2027, 0, 1, 0, 0));
  const nextMonth = await post(deps, validBody());
  assert.equal(nextMonth.status, 200);
  assert.deepEqual(store.docs.get('form_check_usage/user1'), {
    day: '2027-01-01',
    dayCount: 1,
    month: '2027-01',
    monthCount: 1,
  });

  // Failed / refused / wrongExercise calls do not increment usage.
  const wrongEx = setup({ reviewer: new FakeReviewer(async () => ({ exerciseMatch: false })) });
  assert.deepEqual(await post(wrongEx.deps, validBody()), { status: 422, body: { error: 'wrongExercise' } });
  assert.equal(wrongEx.store.docs.get('form_check_usage/user1'), undefined);
});

test('auth, method, path, and feature toggle checks', async () => {
  const { deps } = setup();
  assert.deepEqual(await post(deps, validBody(), { path: '/api/other' }), { status: 404, body: { error: 'notFound' } });
  assert.deepEqual(await post(deps, validBody(), { token: 'bad' }), { status: 401, body: { error: 'signedOut' } });
  assert.deepEqual(await post(deps, validBody(), { method: 'GET' }), { status: 405, body: { error: 'methodNotAllowed' } });

  const off = setup({ reviewer: null });
  assert.deepEqual(await post(off.deps, validBody()), { status: 503, body: { error: 'formCheckOff' } });
});

test('rejects non-MP4, oversized, and overlong videos before calling reviewer', async () => {
  const { deps, reviewer } = setup();
  for (const badVideo of [undefined, '', 'not-base64!', Buffer.from('hello world!').toString('base64')]) {
    const r = await post(deps, validBody({ video: badVideo }));
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'notAVideo');
  }

  const big = Buffer.concat([makeMp4(), Buffer.alloc(maxVideoBytes)]);
  assert.ok(big.length > maxVideoBytes);
  const tooBig = await post(deps, validBody({ video: big.toString('base64') }));
  assert.equal(tooBig.status, 413);
  assert.equal(tooBig.body.error, 'videoTooLarge');

  const tooLong = await post(deps, validBody({ durationSec: maxDurationSec + 1 }));
  assert.equal(tooLong.status, 400);
  assert.equal(tooLong.body.error, 'videoTooLong');

  const missingName = await post(deps, validBody({ exerciseName: '   ' }));
  assert.equal(missingName.status, 400);
  assert.equal(missingName.body.error, 'badRequest');

  assert.equal(reviewer!.calls, 0);
});

test('maps FormReadError kinds to 504, 422, and 502', async () => {
  const timeout = setup({ reviewer: new FakeReviewer(async () => Promise.reject(new FormReadError('timeout'))) });
  assert.deepEqual(await post(timeout.deps, validBody()), { status: 504, body: { error: 'formCheckTimedOut' } });

  const refused = setup({ reviewer: new FakeReviewer(async () => Promise.reject(new FormReadError('refused'))) });
  assert.deepEqual(await post(refused.deps, validBody()), { status: 422, body: { error: 'formCheckRefused' } });

  const failed = setup({ reviewer: new FakeReviewer(async () => Promise.reject(new FormReadError('failed'))) });
  assert.deepEqual(await post(failed.deps, validBody()), { status: 502, body: { error: 'formCheckFailed' } });
});

test('parseCritique clamps score/timestamps and rejects malformed payloads', () => {
  const parsed = parseCritique(
    {
      cameraAngle: 'angle45',
      score: 14.6,
      summary: 'Good control.',
      checkpoints: [{ name: 'Lockout', status: 'unclear', timestampSec: 99 }],
    },
    10,
  );
  assert.equal(parsed.score, 10);
  assert.equal(parsed.checkpoints[0].timestampSec, 10);
  assert.equal(parsed.angleNote, '');
  assert.equal(parsed.topFix, '');

  assert.throws(() => parseCritique({ cameraAngle: 'invalid', score: 5, summary: 'x', checkpoints: [] }, 10));
  assert.throws(() => parseCritique({ cameraAngle: 'side', score: 5, summary: '', checkpoints: [] }, 10));
  assert.throws(
    () => parseCritique({ exerciseMatch: false, cameraAngle: 'back', score: 0, summary: 'Lat pulldowns.', checkpoints: [] }, 10),
    (e: unknown) => e instanceof Error && e.message === 'wrongExercise',
  );
});

test('formCheckPrompt supports Arabic locale, second-person voice, and camera-angle gate', () => {
  const en = formCheckPrompt({
    exerciseName: 'Bench Press',
    equipmentType: 'Barbell',
    primaryMuscles: ['chest'],
    instructions: [],
    cues: [],
    locale: 'en',
  });
  assert.ok(en.includes('second person'));
  assert.ok(en.includes('different exercise'));
  assert.ok(en.includes('distinct timestamps'));
  const ar = formCheckPrompt({
    exerciseName: 'Bench Press',
    equipmentType: 'Barbell',
    primaryMuscles: ['chest'],
    instructions: ['Lower bar to chest'],
    cues: ['Tuck elbows'],
    locale: 'ar',
  });
  assert.ok(ar.includes('Arabic'));
  assert.ok(ar.includes('المخاطب'));
  assert.ok(ar.includes('"obstructed"'));
});

test('GeminiFormReviewer posts video/mp4 with video_metadata fps 5 and rotates models on 503', async (t) => {
  t.mock.method(console, 'error', () => {});
  const seen: { url: string; body: Record<string, unknown> }[] = [];
  const reviewer = new GeminiFormReviewer({
    apiKey: 'k1',
    model: 'models/first, second',
    sleep: async () => {},
    fetch: (async (url: string | URL | globalThis.Request, init?: RequestInit) => {
      seen.push({ url: String(url), body: JSON.parse(init!.body as string) as Record<string, unknown> });
      if (seen.length === 1) return new Response('{}', { status: 503 });
      return new Response(
        JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(sampleCritique) }] }, finishReason: 'STOP' }] }),
        { status: 200 },
      );
    }) as typeof fetch,
  });

  const video = makeMp4(8);
  const out = await reviewer.review(video, 'PROMPT');
  assert.deepEqual(out, sampleCritique);
  assert.equal(seen.length, 2);
  assert.equal(seen[0].url, 'https://generativelanguage.googleapis.com/v1beta/models/first:generateContent');
  assert.equal(seen[1].url, 'https://generativelanguage.googleapis.com/v1beta/models/second:generateContent');
  assert.deepEqual(seen[0].body, {
    contents: [
      {
        parts: [
          {
            inline_data: { mime_type: 'video/mp4', data: video.toString('base64') },
            video_metadata: { fps: 5 },
          },
          { text: 'PROMPT' },
        ],
      },
    ],
    generationConfig: { responseMimeType: 'application/json', temperature: 0 },
  });
});
