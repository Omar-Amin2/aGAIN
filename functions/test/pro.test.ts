// Connecting an AI app is Pro once Pro is on sale (src/mcp/pro.ts): free
// before, grandfathered for accounts that connected before, otherwise
// RevenueCat's `pro` entitlement, over handle() as the app and the AI app
// call it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';

import { bundledLibrary } from '../src/mcp/library.ts';
import { type Fetch, type ProCheck, parseOpensAt, revenueCatPro } from '../src/mcp/pro.ts';
import { type Request, handle } from '../src/mcp/server.ts';
import { MemoryStore } from '../src/mcp/store.ts';

const library = bundledLibrary(JSON.parse(readFileSync(new URL('../../assets/data/exercises.json', import.meta.url), 'utf8')));
const base = 'https://wt.example';
const day = 86_400_000;
const opens = Date.UTC(2026, 10, 1);

/** A server whose clock and Pro answers the test moves. */
function server(opensAt: number | null = opens) {
  let now = opens - day;
  const store = new MemoryStore(() => now);
  for (const uid of ['u1', 'u2']) {
    store.docs.set(`users/${uid}`, { consent: { version: 1, cloudAt: now - day, changedAt: now - day } });
  }
  const pro = new Map<string, boolean | null>();
  let asked = 0;
  const check: ProCheck = {
    opensAt,
    isPro: async (uid) => {
      asked++;
      return pro.has(uid) ? pro.get(uid)! : false;
    },
  };
  const call = (method: string, path: string, init: Partial<Request> = {}) =>
    handle(
      { method, path, query: init.query ?? {}, headers: init.headers ?? {}, body: init.body ?? '' },
      { store, library, base, verifyIdToken: async (t) => (t.startsWith('id-') ? t.slice(3) : null), pro: check },
    );
  return {
    store,
    call,
    pro,
    asked: () => asked,
    at: (ms: number) => {
      now = ms;
    },
  };
}

const form = (fields: Record<string, string>) => ({
  headers: { 'content-type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams(fields).toString(),
});

/** Pairs [uid] and connects one AI app: its tokens. Throws when refused. */
async function connect(s: ReturnType<typeof server>, uid: string) {
  const reg = JSON.parse(
    (await s.call('POST', '/oauth/register', {
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ client_name: 'Claude', redirect_uris: ['https://claude.ai/api/mcp/auth_callback'] }),
    })).body,
  );
  const verifier = randomBytes(32).toString('base64url');
  const params = {
    response_type: 'code',
    client_id: reg.client_id,
    redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
    code_challenge: createHash('sha256').update(verifier).digest('base64url'),
    code_challenge_method: 'S256',
  };
  const paired = await s.call('POST', '/oauth/pair', { headers: { authorization: `Bearer id-${uid}` } });
  if (paired.status !== 200) return { refused: paired.status, error: JSON.parse(paired.body).error as string };
  const ok = await s.call('POST', '/oauth/authorize', form({ ...params, pairing_code: JSON.parse(paired.body).code }));
  const code = new URL(ok.headers.location).searchParams.get('code')!;
  const tokens = JSON.parse(
    (await s.call('POST', '/oauth/token', form({ grant_type: 'authorization_code', code, code_verifier: verifier, client_id: reg.client_id }))).body,
  );
  return { tokens, clientId: reg.client_id as string };
}

async function listRoutines(s: ReturnType<typeof server>, access: string) {
  const r = await s.call('POST', '/mcp', {
    headers: { authorization: `Bearer ${access}`, 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'list_routines', arguments: {} } }),
  });
  return JSON.parse(r.body).result as { isError?: boolean; content: { text: string }[] };
}

test('the sale date: a day or a time; empty or wrong means not on sale', () => {
  assert.equal(parseOpensAt('2026-11-01'), opens);
  assert.equal(parseOpensAt(' 2026-11-01T00:00:00Z '), opens);
  assert.equal(parseOpensAt(''), null);
  assert.equal(parseOpensAt(undefined), null);
  assert.equal(parseOpensAt('soon'), null);
});

test('free for everyone until Pro is on sale, and without a sale date at all', async () => {
  const s = server(null);
  s.at(opens + 30 * day);
  const c = await connect(s, 'u1');
  assert.ok('tokens' in c);
  assert.equal((await listRoutines(s, c.tokens.access_token)).isError, undefined);
  assert.equal(s.asked(), 0, 'RevenueCat is never asked');
});

test('once on sale: a free account gets no code and its AI app can\'t use the tools; Pro can', async () => {
  const s = server();
  s.at(opens + day);
  const free = await connect(s, 'u2');
  assert.deepEqual(free, { refused: 402, error: 'pro_required' });

  s.pro.set('u2', true);
  const c = await connect(s, 'u2');
  assert.ok('tokens' in c);
  assert.equal((await listRoutines(s, c.tokens.access_token)).isError, undefined);

  // Pro ended: the yes is cached for 10 minutes, then the tools refuse,
  // saying why. Nothing in the account is touched.
  s.pro.set('u2', false);
  assert.equal((await listRoutines(s, c.tokens.access_token)).isError, undefined);
  s.at(opens + day + 11 * 60_000);
  const refused = await listRoutines(s, c.tokens.access_token);
  assert.equal(refused.isError, true);
  assert.match(refused.content[0].text, /part of aGAIN Pro/);
});

test('grandfathered: an account that connected before the sale keeps its app, and can connect again without Pro', async () => {
  const s = server();
  const c = await connect(s, 'u1'); // a day before the sale
  assert.ok('tokens' in c);
  assert.ok(s.store.docs.has('mcp_early/u1'));
  assert.ok(!s.store.docs.has('mcp_early/u2'), 'only an account that connected');

  s.at(opens + 20 * day);
  // Refreshed (the token keeps when it was connected), still working.
  const refreshed = JSON.parse(
    (await s.call('POST', '/oauth/token', form({ grant_type: 'refresh_token', refresh_token: c.tokens.refresh_token }))).body,
  );
  assert.equal((await listRoutines(s, refreshed.access_token)).isError, undefined);
  // A new phone, or a refresh token that ran out: connects again.
  assert.ok('tokens' in (await connect(s, 'u1')));
  assert.equal(s.asked(), 0, 'no Pro needed');
});

test('grandfathered: a connection from before this check (its token has no date) keeps working, and marks the account', async () => {
  const s = server();
  const legacy = randomBytes(32).toString('base64url');
  const sha = (t: string) => createHash('sha256').update(t).digest('hex');
  s.at(opens + 5 * day);
  s.store.docs.set(`mcp_tokens/${sha(legacy)}`, { kind: 'access', uid: 'u1', clientId: 'c', expiresAt: opens + 6 * day });
  // Asking for a code finds the old connection.
  assert.ok('tokens' in (await connect(s, 'u1')));
  assert.ok(s.store.docs.has('mcp_early/u1'));
  assert.equal((await listRoutines(s, legacy)).isError, undefined);
});

test('RevenueCat down: a recent cached answer stands in; with none, "try again", never a wrong "no Pro"', async () => {
  const s = server();
  s.at(opens + day);
  s.pro.set('u2', true);
  const c = await connect(s, 'u2');
  assert.ok('tokens' in c);
  s.pro.set('u2', null);
  // Access tokens last an hour: the AI app refreshes first.
  let refresh = c.tokens.refresh_token as string;
  const access = async () => {
    const t = JSON.parse((await s.call('POST', '/oauth/token', form({ grant_type: 'refresh_token', refresh_token: refresh }))).body);
    refresh = t.refresh_token;
    return t.access_token as string;
  };
  s.at(opens + 2 * day);
  assert.equal((await listRoutines(s, await access())).isError, undefined, 'a day-old yes');
  s.at(opens + 9 * day);
  assert.match((await listRoutines(s, await access())).content[0].text, /Couldn't check your Pro/);
  s.store.docs.delete('mcp_pro/u2');
  const pair = await s.call('POST', '/oauth/pair', { headers: { authorization: 'Bearer id-u2' } });
  assert.deepEqual([pair.status, JSON.parse(pair.body).error], [503, 'pro_unknown']);
});

test('RevenueCat\'s answer: lifetime, a renewal ahead, a grace period; expired or absent is no; errors are unknown', async () => {
  const now = opens;
  const answer = (status: number, body: unknown): Fetch => async (url, init) => {
    assert.equal(url, 'https://api.revenuecat.com/v1/subscribers/u%2F1');
    assert.equal(init.headers.authorization, 'Bearer sk_test');
    return { status, json: async () => body };
  };
  const pro = (e: unknown) => ({ subscriber: { entitlements: e === undefined ? {} : { pro: e } } });
  const ask = (f: Fetch) => revenueCatPro(f, 'sk_test', 'u/1', now);
  assert.equal(await ask(answer(200, pro({ expires_date: null }))), true);
  assert.equal(await ask(answer(200, pro({ expires_date: new Date(now + day).toISOString() }))), true);
  assert.equal(
    await ask(answer(200, pro({ expires_date: new Date(now - day).toISOString(), grace_period_expires_date: new Date(now + day).toISOString() }))),
    true,
  );
  assert.equal(await ask(answer(200, pro({ expires_date: new Date(now - day).toISOString() }))), false);
  assert.equal(await ask(answer(200, pro(undefined))), false);
  assert.equal(await ask(answer(500, {})), null);
  assert.equal(await ask(async () => { throw new Error('offline'); }), null);
  assert.equal(await revenueCatPro(answer(200, pro({ expires_date: null })), undefined, 'u/1', now), null, 'no key');
});
