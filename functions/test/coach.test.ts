// The coach API (src/coach) over handle(), with the account in memory.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle, type CoachDeps } from '../src/coach/server.ts';
import { alphabet, sha256 } from '../src/mcp/oauth.ts';
import { MemoryStore } from '../src/mcp/store.ts';

const day = 86_400_000;
const t0 = Date.UTC(2026, 10, 3, 9);

function setup(allowed = true) {
  const store = new MemoryStore(() => t0);
  if (allowed) store.docs.set('coach_access/coach1', { enabled: true });
  const deps: CoachDeps = {
    store,
    verifyIdToken: async (t) => (t === 'good' ? 'coach1' : null),
    now: () => t0,
  };
  return { store, deps };
}

const post = (deps: CoachDeps, token?: string, path = '/api/coach/invites') =>
  handle(
    { method: 'POST', path, query: {}, headers: token ? { authorization: `Bearer ${token}` } : {}, body: '{}' },
    deps,
  );

test('no token → 401', async () => {
  const r = await post(setup().deps);
  assert.equal(r.status, 401);
  assert.deepEqual(JSON.parse(r.body), { error: 'signedOut' });
});

test('bad token → 401', async () => {
  const r = await post(setup().deps, 'nope');
  assert.equal(r.status, 401);
  assert.deepEqual(JSON.parse(r.body), { error: 'signedOut' });
});

test('no coach_access → 403', async () => {
  const r = await post(setup(false).deps, 'good');
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notAllowed' });
});

test('creates an invite whose hash is stored, not the code', async () => {
  const { store, deps } = setup();
  const r = await post(deps, 'good');
  assert.equal(r.status, 201);
  const out = JSON.parse(r.body);
  const raw = out.code.replace('-', '');
  assert.equal(out.link, `https://againgym.web.app/c/${raw}`);
  const stored = [...store.docs.keys()].filter((k) => k.startsWith('coach_invites/'));
  assert.deepEqual(stored, [`coach_invites/${sha256(raw)}`]);
  assert.ok(!JSON.stringify([...store.docs]).includes(raw));
  const doc = store.docs.get(stored[0])!;
  assert.equal(doc.coachUid, 'coach1');
  assert.equal(doc.createdAt, t0);
});

test('code uses the pairing alphabet and XXXX-XXXX form', async () => {
  const { deps } = setup();
  for (let i = 0; i < 20; i++) {
    const { code } = JSON.parse((await post(deps, 'good')).body);
    assert.match(code, /^[A-Z0-9]{4}-[A-Z0-9]{4}$/);
    for (const c of code.replace('-', '')) assert.ok(alphabet.includes(c), c);
  }
});

test('expires in 7 days', async () => {
  const { store, deps } = setup();
  const out = JSON.parse((await post(deps, 'good')).body);
  assert.equal(out.expiresAt, t0 + 7 * day);
  const [path] = [...store.docs.keys()].filter((k) => k.startsWith('coach_invites/'));
  assert.equal(store.docs.get(path)!.expiresAt, t0 + 7 * day);
});

test('21st unused invite → 409', async () => {
  const { deps } = setup();
  for (let i = 0; i < 20; i++) assert.equal((await post(deps, 'good')).status, 201);
  const r = await post(deps, 'good');
  assert.equal(r.status, 409);
  assert.deepEqual(JSON.parse(r.body), { error: 'tooManyInvites' });
});

test('expired and used invites do not count toward the 20', async () => {
  const { store, deps } = setup();
  for (let i = 0; i < 18; i++) store.docs.set(`coach_invites/e${i}`, { coachUid: 'coach1', createdAt: 0, expiresAt: t0 - 1 });
  store.docs.set('coach_invites/u1', { coachUid: 'coach1', createdAt: 0, expiresAt: t0 + day, usedAt: t0 - 5 });
  for (let i = 0; i < 20; i++) assert.equal((await post(deps, 'good')).status, 201);
  assert.equal((await post(deps, 'good')).status, 409);
});

test('unknown route → 404, wrong method → 405, both after auth', async () => {
  const { deps } = setup();
  const nope = await post(deps, 'good', '/api/coach/nope');
  assert.equal(nope.status, 404);
  assert.deepEqual(JSON.parse(nope.body), { error: 'notFound' });
  const get = await handle({ method: 'GET', path: '/api/coach/invites', query: {}, headers: { authorization: 'Bearer good' }, body: '' }, deps);
  assert.equal(get.status, 405);
  assert.equal((await post(deps, undefined, '/api/coach/nope')).status, 401);
});
