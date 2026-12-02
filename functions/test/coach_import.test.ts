// A coach's PDF read by AI into a program (src/coach/import.ts, import_prompt.ts, gemini.ts).
// No test calls the network: the reader and Gemini's fetch are fakes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { PDFDocument } from 'pdf-lib';

import { GeminiPlanReader } from '../src/coach/gemini.ts';
import {
  type ImportDeps,
  type PlanReader,
  PlanReadError,
  handleImport,
  importAllowance,
  maxPdfBytes,
  pdfPageCount,
} from '../src/coach/import.ts';
import { formatRules, importPrompt } from '../src/coach/import_prompt.ts';
import { seedExercises } from '../src/mcp/library.ts';
import { MemoryStore } from '../src/mcp/store.ts';

const t0 = Date.UTC(2026, 10, 6, 9);
const answer: unknown = JSON.parse(readFileSync(new URL('./fixtures/import_answer.json', import.meta.url), 'utf8'));

/**
 * A 3-page PDF made once with pdf-lib (three blank 200×200 pages, saved without object
 * streams), then encrypted with qpdf 12.4.2: `qpdf --encrypt --user-password=
 * --owner-password=owner --bits=256 -- --object-streams=disable three.pdf encrypted.pdf`.
 * pdf-lib can't encrypt. One whose page tree sits in encrypted object streams won't load,
 * so its page count is null and it reads as notAPdf.
 */
const encrypted = readFileSync(new URL('./fixtures/encrypted.pdf', import.meta.url));

async function makePdf(pages: number): Promise<Buffer> {
  const doc = await PDFDocument.create();
  for (let i = 0; i < pages; i++) doc.addPage([200, 200]);
  return Buffer.from(await doc.save());
}

class FakeReader implements PlanReader {
  calls = 0;
  reply: () => Promise<unknown>;

  constructor(reply: () => Promise<unknown> = async () => answer) {
    this.reply = reply;
  }

  read(_pdf: Buffer): Promise<unknown> {
    this.calls++;
    return this.reply();
  }
}

function setup(opts: { access?: boolean; reader?: FakeReader | null } = {}) {
  const { access = true } = opts;
  const store = new MemoryStore(() => t0);
  if (access) store.docs.set('coach_access/coach1', { enabled: true });
  const reader = opts.reader === undefined ? new FakeReader() : opts.reader;
  let clock = t0;
  const deps: ImportDeps & { verifyIdToken(token: string): Promise<string | null> } = {
    store,
    reader,
    library: seedExercises,
    now: () => clock,
    pageCount: pdfPageCount,
    verifyIdToken: async (t) => (t === 'good' ? 'coach1' : null),
  };
  return { store, deps, reader, setNow: (ms: number) => (clock = ms) };
}

async function post(
  deps: Parameters<typeof handleImport>[1],
  body: unknown,
  opts: { method?: string; token?: string; path?: string } = {},
) {
  const r = await handleImport(
    {
      method: opts.method ?? 'POST',
      path: opts.path ?? '/api/coach/import',
      query: {},
      headers: { authorization: `Bearer ${opts.token ?? 'good'}` },
      body: JSON.stringify(body),
    },
    deps,
  );
  return { status: r.status, body: JSON.parse(r.body) as Record<string, unknown> };
}

const threePages = async () => ({ pdf: (await makePdf(3)).toString('base64') });

test('a recorded answer comes back as a program of three days', async () => {
  const { deps, store } = setup();
  const r = await post(deps, await threePages());
  assert.equal(r.status, 200);
  const out = r.body as { program: { name: string; daysPerWeek: number; days: Record<string, unknown>[] }; used: number; allowance: number };
  assert.deepEqual(out.program.days.map((d) => d.name), ['اليوم 1: دفع', 'اليوم 2: سحب', 'اليوم 3: أرجل']);
  assert.equal(out.program.name, 'برنامج دفع سحب أرجل');
  assert.equal(out.program.daysPerWeek, 3);
  assert.ok(out.program.days.every((d) => d.format === 'workout_tracker_routine' && d.version === 2));
  // The exercise the library lacks travels by name, to be added as the coach's own.
  assert.ok((out.program.days[2].exercises as { name: string }[]).some((e) => e.name === 'Bulgarian Split Squat'));
  assert.equal(out.used, 1);
  assert.equal(out.allowance, importAllowance);
  assert.deepEqual(store.docs.get('coaches/coach1')?.usage, { imports: 1, month: '2026-11' });
});

test('the import counts once; a new month starts again at 1', async () => {
  const { deps, store, setNow } = setup();
  assert.equal((await post(deps, await threePages())).body.used, 1);
  assert.equal((await post(deps, await threePages())).body.used, 2);
  assert.deepEqual(store.docs.get('coaches/coach1')?.usage, { imports: 2, month: '2026-11' });
  setNow(Date.UTC(2026, 11, 1));
  assert.equal((await post(deps, await threePages())).body.used, 1);
  assert.deepEqual(store.docs.get('coaches/coach1')?.usage, { imports: 1, month: '2026-12' });
});

test('100 used → 429 importsUsedUp, the reader never called', async () => {
  const { deps, store, reader } = setup();
  store.docs.set('coaches/coach1', { usage: { imports: importAllowance, month: '2026-11' } });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 429);
  assert.equal(r.body.error, 'importsUsedUp');
  assert.equal(reader!.calls, 0);
  // Last month's 100 don't count this month.
  store.docs.set('coaches/coach1', { usage: { imports: importAllowance, month: '2026-10' } });
  assert.equal((await post(deps, await threePages())).status, 200);
});

test('{plan:false} → 422 notAPlan and nothing counted', async () => {
  const { deps, store } = setup({ reader: new FakeReader(async () => ({ plan: false })) });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 422);
  assert.equal(r.body.error, 'notAPlan');
  assert.equal(store.docs.get('coaches/coach1'), undefined);
  const noDays = setup({ reader: new FakeReader(async () => ({ name: 'Menu' })) });
  assert.equal((await post(noDays.deps, await threePages())).body.error, 'notAPlan');
});

test('garbage days → 502 importFailed and nothing counted', async () => {
  const { deps, store } = setup({ reader: new FakeReader(async () => ({ name: 'X', days: [{ name: 'A', exercises: 'nope' }] })) });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 502);
  assert.equal(r.body.error, 'importFailed');
  assert.equal(store.docs.get('coaches/coach1'), undefined);
});

test('a reader failure → 502 importFailed; refused too', async () => {
  for (const kind of ['failed', 'refused'] as const) {
    const { deps, store } = setup({ reader: new FakeReader(async () => Promise.reject(new PlanReadError(kind))) });
    const r = await post(deps, await threePages());
    assert.equal(r.status, 502);
    assert.equal(r.body.error, 'importFailed');
    assert.equal(store.docs.get('coaches/coach1'), undefined);
  }
});

test('timeout → 504 importTimedOut', async () => {
  const { deps, store } = setup({ reader: new FakeReader(async () => Promise.reject(new PlanReadError('timeout'))) });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 504);
  assert.equal(r.body.error, 'importTimedOut');
  assert.equal(store.docs.get('coaches/coach1'), undefined);
});

test('not a PDF → 400 notAPdf', async () => {
  const { deps, reader } = setup();
  for (const body of [{}, { pdf: 7 }, { pdf: 'not base64!' }, { pdf: Buffer.from('hello world').toString('base64') }]) {
    const r = await post(deps, body);
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'notAPdf');
  }
  // Starts like a PDF but doesn't load.
  const broken = await post(deps, { pdf: Buffer.from('%PDF-1.7 and nothing else').toString('base64') });
  assert.equal(broken.body.error, 'notAPdf');
  assert.equal(reader!.calls, 0);
});

test('15 MB → 413 pdfTooLarge', async () => {
  const { deps, reader } = setup();
  const big = Buffer.alloc(15 * 1024 * 1024, 0x20);
  big.write('%PDF-1.7\n');
  const r = await post(deps, { pdf: big.toString('base64') });
  assert.equal(r.status, 413);
  assert.equal(r.body.error, 'pdfTooLarge');
  assert.ok(big.length > maxPdfBytes);
  assert.equal(reader!.calls, 0);
});

test('21 pages → 400 tooManyPages', async () => {
  const { deps, reader } = setup();
  const r = await post(deps, { pdf: (await makePdf(21)).toString('base64') });
  assert.equal(r.status, 400);
  assert.equal(r.body.error, 'tooManyPages');
  assert.equal(reader!.calls, 0);
  assert.equal((await post(deps, { pdf: (await makePdf(20)).toString('base64') })).status, 200);
});

test('the encrypted fixture counts 3 pages', async () => {
  assert.equal(await pdfPageCount(encrypted), 3);
  assert.equal(await pdfPageCount(Buffer.from('%PDF-1.7 broken')), null);
});

test('no IMPORT_MODEL → 503 importOff', async () => {
  const { deps } = setup({ reader: null });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 503);
  assert.equal(r.body.error, 'importOff');
});

test('no coach_access still imports: any account can coach (20 Nov)', async () => {
  const { deps, reader } = setup({ access: false });
  const r = await post(deps, await threePages());
  assert.equal(r.status, 200);
  assert.equal(reader!.calls, 1);
});

test('GET → 405 methodNotAllowed; no token → 401 signedOut; another path → 404', async () => {
  const { deps } = setup();
  assert.deepEqual(await post(deps, {}, { method: 'GET' }), { status: 405, body: { error: 'methodNotAllowed' } });
  assert.deepEqual(await post(deps, {}, { token: 'bad' }), { status: 401, body: { error: 'signedOut' } });
  assert.deepEqual(await post(deps, {}, { path: '/api/coach/invites' }), { status: 404, body: { error: 'notFound' } });
});

test('an unexpected error → 500 internal', async (t) => {
  const logged = t.mock.method(console, 'error', () => {});
  const { deps } = setup();
  const r = await post({ ...deps, pageCount: async () => Promise.reject(new Error('boom')) }, await threePages());
  assert.deepEqual(r, { status: 500, body: { error: 'internal' } });
  assert.equal(logged.mock.callCount(), 1);
});

test('the prompt names the library by muscle, asks for days or {"plan": false}, and carries every format rule', () => {
  const prompt = importPrompt(seedExercises);
  assert.ok(prompt.includes('Chest: Barbell Bench Press, Chest Press Machine'));
  assert.ok(prompt.includes('Core: Cable Crunch'));
  assert.ok(prompt.includes('"days"'));
  assert.ok(prompt.includes('{"plan": false}'));
  assert.ok(formatRules.length >= 9);
  for (const rule of formatRules) {
    assert.ok(prompt.includes(`- ${rule}`), rule);
    assert.ok(!rule.includes('"routines"') && !rule.includes('"folder"'), rule);
  }
  // The container comes first, then the rules, then the library.
  assert.ok(prompt.indexOf('{"plan": false}') < prompt.indexOf(formatRules[0]));
  assert.ok(prompt.indexOf(formatRules.at(-1)!) < prompt.indexOf('Chest: '));
});

const geminiOk = (text: string) =>
  new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text }] }, finishReason: 'STOP' }] }), { status: 200 });

test('GeminiPlanReader posts the PDF inline with the key header and parses the candidate', async () => {
  const seen: { url: string; init: RequestInit }[] = [];
  const reader = new GeminiPlanReader({
    apiKey: 'k1',
    model: 'gemini-flash-x',
    prompt: 'PROMPT',
    fetch: (async (url: string | URL | globalThis.Request, init?: RequestInit) => {
      seen.push({ url: String(url), init: init! });
      return geminiOk(JSON.stringify(answer));
    }) as typeof fetch,
  });
  const pdf = await makePdf(3);
  assert.deepEqual(await reader.read(pdf), answer);
  assert.equal(seen.length, 1);
  assert.equal(seen[0].url, 'https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-x:generateContent');
  assert.equal(seen[0].init.method, 'POST');
  assert.equal((seen[0].init.headers as Record<string, string>)['x-goog-api-key'], 'k1');
  assert.ok(seen[0].init.signal instanceof AbortSignal);
  assert.deepEqual(JSON.parse(seen[0].init.body as string), {
    contents: [{ parts: [{ inline_data: { mime_type: 'application/pdf', data: pdf.toString('base64') } }, { text: 'PROMPT' }] }],
    generationConfig: { responseMimeType: 'application/json', temperature: 0 },
  });
});

test('a model id given as models/… is posted once under models/', async () => {
  const urls: string[] = [];
  const reader = new GeminiPlanReader({
    apiKey: 'k1',
    model: 'models/gemini-flash-x',
    prompt: 'p',
    fetch: (async (url: string | URL | globalThis.Request) => {
      urls.push(String(url));
      return geminiOk('{"plan": false}');
    }) as typeof fetch,
  });
  assert.deepEqual(await reader.read(Buffer.from('%PDF-')), { plan: false });
  assert.deepEqual(urls, ['https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-x:generateContent']);
});

const readerWith = (fetch: typeof globalThis.fetch, deadlineMs?: number) =>
  new GeminiPlanReader({ apiKey: 'k1', model: 'm', prompt: 'p', fetch, deadlineMs, sleep: async () => {} });

async function kindOf(p: Promise<unknown>): Promise<string> {
  try {
    await p;
  } catch (e) {
    assert.ok(e instanceof PlanReadError);
    return e.kind;
  }
  return 'answered';
}

test('a 429 that stays → failed', async (t) => {
  t.mock.method(console, 'error', () => {});
  const reader = readerWith((async () => new Response('{"error":{}}', { status: 429 })) as typeof fetch);
  assert.equal(await kindOf(reader.read(Buffer.from('%PDF-'))), 'failed');
  const notJson = readerWith((async () => geminiOk('not json')) as typeof fetch);
  assert.equal(await kindOf(notJson.read(Buffer.from('%PDF-'))), 'failed');
  const blocked = readerWith(
    (async () => new Response(JSON.stringify({ promptFeedback: { blockReason: 'SAFETY' } }), { status: 200 })) as typeof fetch,
  );
  assert.equal(await kindOf(blocked.read(Buffer.from('%PDF-'))), 'refused');
});

// 29 Nov: two real imports failed on Gemini's "HTTP 503" (model overloaded),
// which goes away on a retry seconds later.
test('a busy Gemini (503, 429, 500) is asked again, after a pause each time', async () => {
  for (const status of [503, 429, 500]) {
    const pauses: number[] = [];
    let calls = 0;
    const reader = new GeminiPlanReader({
      apiKey: 'k1',
      model: 'm',
      prompt: 'p',
      fetch: (async () => (++calls < 3 ? new Response('{"error":{}}', { status }) : geminiOk(JSON.stringify(answer)))) as typeof fetch,
      sleep: async (ms) => void pauses.push(ms),
    });
    assert.deepEqual(await reader.read(Buffer.from('%PDF-')), answer, `status ${status}`);
    assert.equal(calls, 3);
    assert.equal(pauses.length, 2);
    assert.ok(pauses[1] > pauses[0]);
  }
});

test('a Gemini still busy after 3 tries → failed; a 400 is not retried', async (t) => {
  t.mock.method(console, 'error', () => {});
  let calls = 0;
  const busy = new GeminiPlanReader({
    apiKey: 'k1', model: 'm', prompt: 'p',
    fetch: (async () => (calls++, new Response('{"error":{"message":"overloaded"}}', { status: 503 }))) as typeof fetch,
    sleep: async () => {},
  });
  assert.equal(await kindOf(busy.read(Buffer.from('%PDF-'))), 'failed');
  assert.equal(calls, 3);
  calls = 0;
  const bad = new GeminiPlanReader({
    apiKey: 'k1', model: 'm', prompt: 'p',
    fetch: (async () => (calls++, new Response('{"error":{}}', { status: 400 }))) as typeof fetch,
    sleep: async () => {},
  });
  assert.equal(await kindOf(bad.read(Buffer.from('%PDF-'))), 'failed');
  assert.equal(calls, 1);
});

// 1 Dec: 3.8 Flash answered 503 again and again, or read past Hosting's 60 s
// ("That PDF took too long"); a second model takes the next try.
test('IMPORT_MODEL lists models: a busy one hands the next try to the next', async (t) => {
  t.mock.method(console, 'error', () => {});
  const urls: string[] = [];
  const reader = new GeminiPlanReader({
    apiKey: 'k1', model: 'models/a, b', prompt: 'p', sleep: async () => {},
    fetch: (async (url: string) => {
      urls.push(url.replace(/^.*models\/(.*):generateContent$/, '$1'));
      return urls.length < 3 ? new Response('{"error":{}}', { status: 503 }) : geminiOk(JSON.stringify(answer));
    }) as typeof fetch,
  });
  assert.deepEqual(await reader.read(Buffer.from('%PDF-')), answer);
  assert.deepEqual(urls, ['a', 'b', 'a']);
});

test('a try past its limit counts as busy: the next model answers', async (t) => {
  t.mock.method(console, 'error', () => {});
  const urls: string[] = [];
  const reader = new GeminiPlanReader({
    apiKey: 'k1', model: 'slow,quick', prompt: 'p', sleep: async () => {}, tryMs: 5, deadlineMs: 5_000,
    fetch: ((url: string, init?: RequestInit) => {
      urls.push(url);
      if (url.includes('quick')) return Promise.resolve(geminiOk(JSON.stringify(answer)));
      return new Promise((_resolve, reject) => {
        const socket = setInterval(() => {}, 1000);
        init!.signal!.addEventListener('abort', () => {
          clearInterval(socket);
          reject(init!.signal!.reason);
        });
      });
    }) as typeof fetch,
  });
  assert.deepEqual(await reader.read(Buffer.from('%PDF-')), answer);
  assert.equal(urls.length, 2);
});

test('an abort → timeout', async () => {
  const reader = readerWith(
    ((_url: unknown, init?: RequestInit) =>
      new Promise((_resolve, reject) => {
        // AbortSignal.timeout's timer doesn't hold the event loop open; a slow model's socket would.
        const socket = setInterval(() => {}, 1000);
        init!.signal!.addEventListener('abort', () => {
          clearInterval(socket);
          reject(init!.signal!.reason);
        });
      })) as typeof fetch,
    5,
  );
  assert.equal(await kindOf(reader.read(Buffer.from('%PDF-'))), 'timeout');
});

// Coach-4 final review M6: the allowance is checked before the model call and
// counted after it, so parallel imports may pass it by the calls in flight.
// One request an instance keeps that to maxInstances.
test('coachImport takes one request an instance, at most 5 instances', () => {
  const src = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  const options = src.match(/export const coachImport = onRequest\(\s*\{([^}]*)\}/)?.[1] ?? '';
  assert.match(options, /\bconcurrency: 1\b/);
  assert.match(options, /\bmaxInstances: 5\b/);
});
