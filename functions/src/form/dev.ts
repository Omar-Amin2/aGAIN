// Local dev server for AI Exercise Form Critique (before deploying):
//
//   $env:GEMINI_API_KEY="your-ai-studio-key"
//   npm --prefix functions run form:dev
//
// Listens on 0.0.0.0:8788 so a phone on the same Wi-Fi (or over `adb reverse`)
// can call POST /api/form/check using --dart-define=FORM_CHECK_ORIGIN=http://...

import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { networkInterfaces } from 'node:os';

import { MemoryStore } from '../mcp/store.ts';
import { handleFormCheck } from './check.ts';
import { GeminiFormReviewer } from './gemini.ts';

function readEnvModel(): string {
  if (process.env.FORM_CHECK_MODEL) return process.env.FORM_CHECK_MODEL;
  try {
    const env = readFileSync(new URL('../../.env.workout-tracker-csen1114', import.meta.url), 'utf8');
    const match = /^FORM_CHECK_MODEL=(.+)$/m.exec(env);
    if (match) return match[1].trim();
  } catch {
    // Fall back below.
  }
  return 'gemini-3.5-flash-lite,gemini-3.1-flash-lite';
}

const apiKey = (process.env.GEMINI_API_KEY ?? '').trim();
if (apiKey === '') {
  console.error('Set GEMINI_API_KEY first, e.g. $env:GEMINI_API_KEY="AIza..."');
  process.exit(1);
}

const port = Number(process.argv[2] ?? 8788);
const model = readEnvModel();
const reviewer = new GeminiFormReviewer({ apiKey, model, fetch });
const store = new MemoryStore(() => Date.now());

createServer((req, res) => {
  const chunks: Buffer[] = [];
  req.on('data', (c: Buffer) => chunks.push(c));
  req.on('end', async () => {
    const url = new URL(req.url ?? '/', `http://localhost:${port}`);
    const started = Date.now();
    const out = await handleFormCheck(
      {
        method: req.method ?? 'GET',
        path: url.pathname,
        query: Object.fromEntries(url.searchParams),
        headers: Object.fromEntries(
          Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v]),
        ),
        body: Buffer.concat(chunks).toString('utf8'),
      },
      {
        store,
        reviewer,
        now: () => Date.now(),
        verifyIdToken: async (token) => (token.trim() !== '' ? 'dev' : null),
      },
    );
    const ms = Date.now() - started;
    console.log(`${req.method ?? 'GET'} ${url.pathname} -> ${out.status} (${ms} ms)${out.status >= 400 ? ` ${out.body}` : ''}`);
    res.writeHead(out.status, out.headers).end(out.body);
  });
}).listen(port, '0.0.0.0', () => {
  console.log(`Form check dev server listening on port ${port} (models: ${model})`);
  console.log(`  Emulator / adb reverse: http://localhost:${port}`);
  for (const list of Object.values(networkInterfaces())) {
    for (const addr of list ?? []) {
      if (addr.family === 'IPv4' && !addr.internal) {
        console.log(`  Phone on Wi-Fi:         http://${addr.address}:${port}`);
      }
    }
  }
});
