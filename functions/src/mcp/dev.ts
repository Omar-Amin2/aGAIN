// The MCP server on this machine, in memory, for trying it with an MCP
// client or the MCP Inspector before anything is deployed:
//
//   node --experimental-strip-types src/mcp/dev.ts [port]
//
// It seeds one account (uid "dev", backup on) and prints a pairing code to
// type on the authorization page; the app's "Get a code" needs the deployed
// server. Nothing is saved when it stops.

import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';

import { bundledLibrary } from './library.ts';
import { pair } from './oauth.ts';
import { handle } from './server.ts';
import { MemoryStore } from './store.ts';

const port = Number(process.argv[2] ?? 8787);
const base = `http://localhost:${port}`;
const library = bundledLibrary(JSON.parse(readFileSync(new URL('../../../assets/data/exercises.json', import.meta.url), 'utf8')));
const store = new MemoryStore();
await store.set('users/dev', { consent: { version: 1, cloudAt: Date.now(), changedAt: Date.now() } });

createServer((req, res) => {
  const chunks: Buffer[] = [];
  req.on('data', (c: Buffer) => chunks.push(c));
  req.on('end', async () => {
    const url = new URL(req.url ?? '/', base);
    const out = await handle(
      {
        method: req.method ?? 'GET',
        path: url.pathname,
        query: Object.fromEntries(url.searchParams),
        headers: Object.fromEntries(Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v])),
        body: Buffer.concat(chunks).toString('utf8'),
      },
      { store, library, base, verifyIdToken: async (t) => (t === 'dev' ? 'dev' : null) },
    );
    res.writeHead(out.status, out.headers).end(out.body);
  });
}).listen(port, async () => {
  console.log(`MCP server: ${base}/mcp (${library.length} exercises)`);
  console.log(`Pairing code for the dev account: ${(await pair(store, 'dev')).code} (10 minutes; POST /oauth/pair with "Bearer dev" for another)`);
});
