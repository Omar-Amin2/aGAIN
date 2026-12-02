// The coach API (src/coach) over handle(), with the account in memory.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle, type CoachDeps } from '../src/coach/server.ts';
import { linkCheckinFields } from '../src/coach/checkins.ts';
import { alphabet, sha256 } from '../src/mcp/oauth.ts';
import { seedExercises } from '../src/mcp/library.ts';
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
    library: seedExercises,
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

test('no coach_access still makes an invite: any account can coach (20 Nov)', async () => {
  const r = await post(setup(false).deps, 'good');
  assert.equal(r.status, 201);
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

// ---- preview, accept, end (Task 7) ----

const rawCode = 'K7Q2MPX4';
const shown = 'K7Q2-MPX4';

function world(opts: { avatar?: Buffer | null; now?: () => number } = {}) {
  const store = new MemoryStore(() => t0);
  store.docs.set('coach_access/coach1', { enabled: true });
  store.docs.set('profiles/coach1', { name: 'Sara', bio: 'Strength coach', gym: 'Iron House', photoVersion: 3 });
  store.docs.set(`coach_invites/${sha256(rawCode)}`, { coachUid: 'coach1', createdAt: t0, expiresAt: t0 + day });
  const reads: string[] = [];
  const deps: CoachDeps = {
    store,
    verifyIdToken: async (t) => (t === 'coach' ? 'coach1' : t === 'client' ? 'client1' : t === 'other' ? 'client2' : t === 'stranger' ? 'zed' : null),
    now: opts.now ?? (() => t0),
    library: seedExercises,
    readAvatar: async (uid, version) => {
      reads.push(`${uid}/${version}`);
      return opts.avatar === undefined ? null : opts.avatar;
    },
  };
  return { store, deps, reads };
}

const call = (deps: CoachDeps, token: string, path: string, body: unknown = {}) =>
  handle({ method: 'POST', path, query: {}, headers: { authorization: `Bearer ${token}` }, body: JSON.stringify(body) }, deps);
const preview = (deps: CoachDeps, code: unknown, token = 'client') => call(deps, token, '/api/coach/invites/preview', { code });
const accept = (deps: CoachDeps, code: unknown, token = 'client', body: unknown = true) =>
  call(deps, token, '/api/coach/links/accept', { code, body });
const snapshot = (s: MemoryStore) => JSON.stringify([...s.docs].sort());

test('preview returns name and avatar', async () => {
  const jpeg = Buffer.from([0xff, 0xd8, 1, 2, 3]);
  const { deps, reads } = world({ avatar: jpeg });
  const r = await preview(deps, shown);
  assert.equal(r.status, 200);
  assert.deepEqual(JSON.parse(r.body), {
    coach: { uid: 'coach1', name: 'Sara', bio: 'Strength coach', gym: 'Iron House', avatarJpeg: jpeg.toString('base64') },
  });
  assert.deepEqual(reads, ['coach1/3']);
});

test('preview accepts the code however it is typed, and omits a missing avatar', async () => {
  const { deps } = world();
  for (const c of [rawCode, shown, 'k7q2 mpx4', ' k7q2-mpx4 ']) {
    const r = await preview(deps, c);
    assert.equal(r.status, 200, c);
    assert.equal('avatarJpeg' in JSON.parse(r.body).coach, false);
  }
});

test('preview of an expired code → 410 expired; used → 410 used; unknown or malformed → 404', async () => {
  const { store, deps } = world({ now: () => t0 + 2 * day });
  const e = await preview(deps, shown);
  assert.equal(e.status, 410);
  assert.deepEqual(JSON.parse(e.body), { error: 'expired' });
  store.docs.set(`coach_invites/${sha256(rawCode)}`, { coachUid: 'coach1', createdAt: t0, expiresAt: t0 + 9 * day, usedAt: t0 });
  const u = await preview(deps, shown);
  assert.equal(u.status, 410);
  assert.deepEqual(JSON.parse(u.body), { error: 'used' });
  for (const c of ['AAAAAAAA', 'short', '', 42, null, undefined]) {
    const r = await preview(deps, c);
    assert.equal(r.status, 404, String(c));
    assert.deepEqual(JSON.parse(r.body), { error: 'invalidCode' });
  }
});

test('preview and accept need only a token, not coach_access', async () => {
  const { deps } = world();
  assert.equal((await preview(deps, shown, 'client')).status, 200);
  assert.equal((await call(deps, 'nope', '/api/coach/invites/preview', { code: shown })).status, 401);
});

test('accept creates the link with body scope', async () => {
  const { store, deps } = world();
  const r = await accept(deps, shown, 'client', true);
  assert.equal(r.status, 201);
  assert.deepEqual(JSON.parse(r.body), { linkId: 'coach1_client1' });
  assert.deepEqual(store.docs.get('coachLinks/coach1_client1'), {
    coachUid: 'coach1',
    clientUid: 'client1',
    status: 'active',
    scopes: { body: true },
    createdAt: { millis: t0 },
    endedAt: null,
    endedBy: null,
    notifyWorkouts: false,
    notifyPRs: false,
  });
  assert.equal(store.docs.get(`coach_invites/${sha256(rawCode)}`)!.usedAt, t0);
  assert.equal(store.docs.get(`coach_invites/${sha256(rawCode)}`)!.usedBy, 'client1');
});

test('accept with body false stores the scope as false; a non-boolean body → 400', async () => {
  const { store, deps } = world();
  assert.equal((await accept(deps, shown, 'client', 'yes')).status, 400);
  assert.equal(store.docs.has('coachLinks/coach1_client1'), false);
  assert.equal((await accept(deps, shown, 'client', false)).status, 201);
  assert.deepEqual(store.docs.get('coachLinks/coach1_client1')!.scopes, { body: false });
});

test('accept twice → 410 used', async () => {
  const { deps } = world();
  assert.equal((await accept(deps, shown)).status, 201);
  const r = await accept(deps, shown, 'other');
  assert.equal(r.status, 410);
  assert.deepEqual(JSON.parse(r.body), { error: 'used' });
});

test('accept of an expired or unknown code', async () => {
  const { deps } = world({ now: () => t0 + 2 * day });
  const e = await accept(deps, shown);
  assert.equal(e.status, 410);
  assert.deepEqual(JSON.parse(e.body), { error: 'expired' });
  assert.equal((await accept(deps, 'ZZZZZZZZ')).status, 404);
});

test('own code → 400 ownCode', async () => {
  const { deps } = world();
  const r = await accept(deps, shown, 'coach');
  assert.equal(r.status, 400);
  assert.deepEqual(JSON.parse(r.body), { error: 'ownCode' });
});

test('client with another active coach → 409 alreadyCoached', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach9_client1', { coachUid: 'coach9', clientUid: 'client1', status: 'active' });
  const r = await accept(deps, shown);
  assert.equal(r.status, 409);
  assert.deepEqual(JSON.parse(r.body), { error: 'alreadyCoached' });
});

test('an ended link to another coach does not block', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach9_client1', { coachUid: 'coach9', clientUid: 'client1', status: 'ended' });
  assert.equal((await accept(deps, shown)).status, 201);
});

test('51st client → 409 coachFull', async () => {
  const { store, deps } = world();
  for (let i = 0; i < 50; i++) store.docs.set(`coachLinks/coach1_c${i}`, { coachUid: 'coach1', clientUid: `c${i}`, status: 'active' });
  const r = await accept(deps, shown);
  assert.equal(r.status, 409);
  assert.deepEqual(JSON.parse(r.body), { error: 'coachFull' });
  // Ended links do not count.
  store.docs.set('coachLinks/coach1_c0', { coachUid: 'coach1', clientUid: 'c0', status: 'ended' });
  assert.equal((await accept(deps, shown)).status, 201);
});

test('accept writes nothing when it fails, for every error code', async () => {
  const cases: [string, (w: ReturnType<typeof world>) => Promise<{ status: number; body: string }>, string][] = [
    ['invalidCode', (w) => accept(w.deps, 'ZZZZZZZZ'), 'invalidCode'],
    ['expired', (w) => { w.store.docs.set(`coach_invites/${sha256(rawCode)}`, { coachUid: 'coach1', createdAt: 0, expiresAt: t0 - 1 }); return accept(w.deps, shown); }, 'expired'],
    ['used', (w) => { w.store.docs.set(`coach_invites/${sha256(rawCode)}`, { coachUid: 'coach1', createdAt: 0, expiresAt: t0 + day, usedAt: 1 }); return accept(w.deps, shown); }, 'used'],
    ['ownCode', (w) => accept(w.deps, shown, 'coach'), 'ownCode'],
    ['alreadyCoached', (w) => { w.store.docs.set('coachLinks/coach9_client1', { coachUid: 'coach9', clientUid: 'client1', status: 'active' }); return accept(w.deps, shown); }, 'alreadyCoached'],
    ['coachFull', (w) => { for (let i = 0; i < 50; i++) w.store.docs.set(`coachLinks/coach1_c${i}`, { coachUid: 'coach1', clientUid: `c${i}`, status: 'active' }); return accept(w.deps, shown); }, 'coachFull'],
  ];
  for (const [name, run, code] of cases) {
    const w = world();
    // Run once to set up the failing state, then snapshot and run again.
    const first = await run(w);
    assert.equal(JSON.parse(first.body).error, code, name);
    const before = snapshot(w.store);
    const second = await accept(w.deps, name === 'invalidCode' ? 'ZZZZZZZZ' : name === 'ownCode' ? shown : shown, name === 'ownCode' ? 'coach' : 'client');
    assert.notEqual(second.status, 201, name);
    assert.equal(snapshot(w.store), before, name);
  }
});

test('accepting while already linked to the same coach keeps the link and succeeds', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', { coachUid: 'coach1', clientUid: 'client1', status: 'active', scopes: { body: false }, createdAt: { millis: 5 }, endedAt: null, notifyWorkouts: true, notifyPRs: false });
  const r = await accept(deps, shown, 'client', true);
  assert.equal(r.status, 201);
  const link = store.docs.get('coachLinks/coach1_client1')!;
  assert.deepEqual(link.createdAt, { millis: 5 });
  assert.equal(link.notifyWorkouts, true);
  assert.deepEqual(link.scopes, { body: true });
});

test('even a full coach can take back a client who is already linked', async () => {
  const { store, deps } = world();
  for (let i = 0; i < 49; i++) store.docs.set(`coachLinks/coach1_c${i}`, { coachUid: 'coach1', clientUid: `c${i}`, status: 'active' });
  store.docs.set('coachLinks/coach1_client1', { coachUid: 'coach1', clientUid: 'client1', status: 'active', scopes: { body: false } });
  assert.equal((await accept(deps, shown)).status, 201);
});

const link = (status = 'active') => ({ coachUid: 'coach1', clientUid: 'client1', status, scopes: { body: true }, createdAt: { millis: 1 }, endedAt: null, notifyWorkouts: false, notifyPRs: false });

test('end by client', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  const r = await call(deps, 'client', '/api/coach/links/coach1_client1/end');
  assert.equal(r.status, 200);
  const d = store.docs.get('coachLinks/coach1_client1')!;
  assert.equal(d.status, 'ended');
  assert.deepEqual(d.endedAt, { millis: t0 });
  assert.deepEqual(d.scopes, { body: true });
});

test('end by coach', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  assert.equal((await call(deps, 'coach', '/api/coach/links/coach1_client1/end')).status, 200);
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.status, 'ended');
});

test('end by a stranger → 403 notYourLink, link unchanged', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  const r = await call(deps, 'stranger', '/api/coach/links/coach1_client1/end');
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notYourLink' });
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.status, 'active');
});

test('end of an unknown link → 404 notFound; already ended is idempotent 200', async () => {
  const { store, deps } = world();
  const r = await call(deps, 'client', '/api/coach/links/coach1_client1/end');
  assert.equal(r.status, 404);
  assert.deepEqual(JSON.parse(r.body), { error: 'notFound' });
  store.docs.set('coachLinks/coach1_client1', { ...link('ended'), endedAt: { millis: 7 } });
  assert.equal((await call(deps, 'client', '/api/coach/links/coach1_client1/end')).status, 200);
  assert.deepEqual(store.docs.get('coachLinks/coach1_client1')!.endedAt, { millis: 7 });
});

test('re-accept after end reactivates the same document', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', { ...link('ended'), endedAt: { millis: 7 }, scopes: { body: false } });
  const r = await accept(deps, shown, 'client', true);
  assert.equal(r.status, 201);
  assert.deepEqual(JSON.parse(r.body), { linkId: 'coach1_client1' });
  const d = store.docs.get('coachLinks/coach1_client1')!;
  assert.equal(d.status, 'active');
  assert.equal(d.endedAt, null);
  assert.deepEqual(d.scopes, { body: true });
  assert.equal([...store.docs.keys()].filter((k) => k.startsWith('coachLinks/')).length, 1);
});

test('an unexpected throw → 500 internal, logged, not rethrown', async () => {
  const { store, deps } = world();
  for (const k of Object.getOwnPropertyNames(Object.getPrototypeOf(store))) {
    if (k !== 'constructor') (store as any)[k] = async () => {
      throw new Error('boom');
    };
  }
  const logged: unknown[][] = [];
  const orig = console.error;
  console.error = (...a: unknown[]) => void logged.push(a);
  try {
    const r = await call(deps, 'coach', '/api/coach/invites');
    assert.equal(r.status, 500);
    assert.deepEqual(JSON.parse(r.body), { error: 'internal' });
    assert.equal(r.headers['cache-control'], 'no-store');
  } finally {
    console.error = orig;
  }
  assert.equal(logged.length, 1);
});

test('a body that is not JSON → 400 badRequest', async () => {
  const { deps } = world();
  const r = await handle({ method: 'POST', path: '/api/coach/links/accept', query: {}, headers: { authorization: 'Bearer client' }, body: '{nope' }, deps);
  assert.equal(r.status, 400);
  assert.deepEqual(JSON.parse(r.body), { error: 'badRequest' });
});

// ---- who ended a link, and the notify switches (coach-3 Task 2) ----

test('end by coach writes endedBy coach1', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  assert.equal((await call(deps, 'coach', '/api/coach/links/coach1_client1/end')).status, 200);
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.endedBy, 'coach1');
});

test('end by client writes endedBy client1', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  assert.equal((await call(deps, 'client', '/api/coach/links/coach1_client1/end')).status, 200);
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.endedBy, 'client1');
});

test('accept after end clears endedBy', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', { ...link('ended'), endedAt: { millis: 7 }, endedBy: 'coach1' });
  assert.equal((await accept(deps, shown)).status, 201);
  const d = store.docs.get('coachLinks/coach1_client1')!;
  assert.equal(d.status, 'active');
  assert.equal(d.endedBy, null);
});

const notifyPath = '/api/coach/links/coach1_client1/notify';

test('notify: sets notifyPRs only', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', { ...link(), notifyWorkouts: true });
  const r = await call(deps, 'coach', notifyPath, { prs: true });
  assert.equal(r.status, 200);
  assert.deepEqual(JSON.parse(r.body), { notifyWorkouts: true, notifyPRs: true });
  assert.deepEqual(store.docs.get('coachLinks/coach1_client1'), { ...link(), notifyWorkouts: true, notifyPRs: true });
});

test('notify: sets both', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', { ...link(), notifyPRs: true });
  const r = await call(deps, 'coach', notifyPath, { workouts: true, prs: false });
  assert.equal(r.status, 200);
  assert.deepEqual(JSON.parse(r.body), { notifyWorkouts: true, notifyPRs: false });
});

test('notify by the client → 403 notYourLink', async () => {
  const { store, deps } = world();
  store.docs.set('coach_access/client1', { enabled: true });
  store.docs.set('coachLinks/coach1_client1', link());
  const r = await call(deps, 'client', notifyPath, { prs: true });
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notYourLink' });
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.notifyPRs, false);
});

test('notify on an ended link → 403 notLinked', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link('ended'));
  const r = await call(deps, 'coach', notifyPath, { prs: true });
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
});

test('notify on an unknown link → 404 notFound', async () => {
  const { deps } = world();
  const r = await call(deps, 'coach', notifyPath, { prs: true });
  assert.equal(r.status, 404);
  assert.deepEqual(JSON.parse(r.body), { error: 'notFound' });
});

test('notify {} → 400', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', link());
  for (const body of [{}, { prs: 'yes' }, { prs: true, extra: 1 }, { workouts: null }]) {
    const r = await call(deps, 'coach', notifyPath, body);
    assert.equal(r.status, 400, JSON.stringify(body));
    assert.deepEqual(JSON.parse(r.body), { error: 'badRequest' });
  }
  assert.deepEqual(store.docs.get('coachLinks/coach1_client1'), link());
});

test('notify without coach_access still works on your own link (20 Nov)', async () => {
  const { store, deps } = world();
  store.docs.delete('coach_access/coach1');
  store.docs.set('coachLinks/coach1_client1', link());
  const r = await call(deps, 'coach', notifyPath, { prs: true });
  assert.equal(r.status, 200);
});

// ---- check-in fields on a re-made link (coach-4 Task 1) ----

test('a re-made link carries none of the five check-in fields', async () => {
  const { store, deps } = world();
  store.docs.set('coachLinks/coach1_client1', {
    ...link('ended'),
    endedAt: { millis: 7 },
    checkinRepeat: { parts: ['note'], weekday: 5, minute: 60, tz: 'Africa/Cairo' },
    checkinNextAt: 9,
    checkinOpen: 'r1',
    checkinOpenAt: 8,
    checkinRemindAt: 10,
  });
  assert.equal((await accept(deps, shown)).status, 201);
  const d = store.docs.get('coachLinks/coach1_client1')!;
  assert.equal(d.status, 'active');
  assert.ok(linkCheckinFields.every((f) => !(f in d)));
});
