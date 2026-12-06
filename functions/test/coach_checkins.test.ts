// Check-in requests and repeats (src/coach/checkins.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle, type CoachDeps } from '../src/coach/server.ts';
import { linkCheckinFields, nextDue } from '../src/coach/checkins.ts';
import { seedExercises } from '../src/mcp/library.ts';
import { FieldValue } from 'firebase-admin/firestore';

import { toFirestore } from '../src/mcp/firestore_store.ts';
import { MemoryStore } from '../src/mcp/store.ts';

const t0 = Date.UTC(2026, 10, 4, 10); // a Wednesday
const day = 86_400_000;
const iso = (t: number) => new Date(t).toISOString();

function setup(opts: { access?: boolean; link?: 'active' | 'ended'; backup?: boolean; profile?: Record<string, unknown> } = {}) {
  const { access = true, link = 'active', backup = true, profile = { name: 'Mona', tz: 'Africa/Cairo' } } = opts;
  let now = t0;
  const store = new MemoryStore(() => now);
  if (access) store.docs.set('coach_access/c1', { enabled: true });
  store.docs.set('profiles/c1', { name: 'Karim' });
  store.docs.set('profiles/u1', profile);
  store.docs.set('coachLinks/c1_u1', { coachUid: 'c1', clientUid: 'u1', status: link, scopes: { body: false }, createdAt: { millis: t0 - 1000 }, endedAt: null });
  store.docs.set('users/u1', backup ? { consent: { version: 1, cloudAt: 5 } } : {});
  const deps: CoachDeps = {
    store,
    verifyIdToken: async (t) => (t === 'coach' ? 'c1' : t === 'client' ? 'u1' : null),
    now: () => now,
    library: seedExercises,
    readAvatar: async () => null,
  };
  return { store, deps, setNow: (t: number) => { now = t; } };
}

const ask = (deps: CoachDeps, body: unknown, token = 'coach') =>
  handle(
    { method: 'POST', path: '/api/coach/clients/u1/checkins', query: {}, headers: { authorization: `Bearer ${token}` }, body: JSON.stringify(body) },
    deps,
  );
const requests = (store: MemoryStore) => [...store.docs].filter(([k]) => k.startsWith('users/u1/checkinRequests/'));
const repeatBody = (over: Record<string, unknown> = {}) => ({ parts: ['weight', 'note'], repeat: { weekday: 5, minute: 18 * 60, tz: 'Africa/Cairo', ...over } });

test('nextDue: Friday 18:00 in Cairo from Wednesday', () => {
  assert.equal(new Date(nextDue(Date.UTC(2026, 10, 4, 10), 5, 18 * 60, 'Africa/Cairo')).toISOString(), '2026-11-06T16:00:00.000Z');
});

test('nextDue: the same minute is not "after"', () => {
  const at = Date.UTC(2026, 10, 6, 16);
  assert.equal(iso(nextDue(at, 5, 18 * 60, 'Africa/Cairo')), '2026-11-13T16:00:00.000Z');
  assert.equal(iso(nextDue(at - 1, 5, 18 * 60, 'Africa/Cairo')), '2026-11-06T16:00:00.000Z');
});

test("nextDue across Cairo's DST start (last Friday of April 2027, 00:00 skipped) lands at 01:00", () => {
  // Friday 30 April 2027: 00:00 does not exist, the clock goes to 01:00 (+03:00 = 22:00Z the day before).
  assert.equal(iso(nextDue(Date.UTC(2027, 3, 28), 5, 0, 'Africa/Cairo')), '2027-04-29T22:00:00.000Z');
  assert.equal(iso(nextDue(Date.UTC(2027, 3, 28), 5, 30, 'Africa/Cairo')), '2027-04-29T22:00:00.000Z');
  assert.equal(iso(nextDue(Date.UTC(2027, 3, 28), 5, 60, 'Africa/Cairo')), '2027-04-29T22:00:00.000Z');
});

test('nextDue in America/New_York across 14 Mar 2027', () => {
  assert.equal(iso(nextDue(Date.UTC(2027, 2, 13, 12), 7, 9 * 60, 'America/New_York')), '2027-03-14T13:00:00.000Z');
});

test('nextDue on a repeated hour takes the first one after', () => {
  // New York 7 Nov 2027, 01:30 happens twice (05:30Z, 06:30Z).
  assert.equal(iso(nextDue(Date.UTC(2027, 10, 6, 12), 7, 90, 'America/New_York')), '2027-11-07T05:30:00.000Z');
  assert.equal(iso(nextDue(Date.UTC(2027, 10, 7, 5, 30), 7, 90, 'America/New_York')), '2027-11-07T06:30:00.000Z');
});

test('ask now writes an open request and the link\'s open fields', async () => {
  const { store, deps } = setup();
  const r = await ask(deps, { now: true, parts: ['inbody', 'photos'] });
  assert.equal(r.status, 201);
  const out = JSON.parse(r.body);
  assert.equal(out.repeat, null);
  const req = store.docs.get(`users/u1/checkinRequests/${out.id}`)!;
  assert.deepEqual(req, { linkId: 'c1_u1', coachName: 'Karim', parts: ['inbody', 'photos'], createdAt: { millis: t0 }, dueAt: t0, repeat: false, status: 'open' });
  const link = store.docs.get('coachLinks/c1_u1')!;
  assert.equal(link.checkinOpen, out.id);
  assert.equal(link.checkinOpenAt, t0);
  assert.equal(link.checkinRemindAt, t0 + 2 * 86_400_000);
});

test('a second ask now marks the first replaced', async () => {
  const { store, deps } = setup();
  const a = JSON.parse((await ask(deps, { now: true, parts: ['weight'] })).body).id;
  const b = JSON.parse((await ask(deps, { now: true, parts: ['note'] })).body).id;
  assert.equal(store.docs.get(`users/u1/checkinRequests/${a}`)!.status, 'replaced');
  assert.equal(store.docs.get(`users/u1/checkinRequests/${b}`)!.status, 'open');
  assert.equal(store.docs.get('coachLinks/c1_u1')!.checkinOpen, b);
});

test("repeat Friday 18:00 stores checkinRepeat with the client's tz and checkinNextAt", async () => {
  const { store, deps } = setup();
  const r = await ask(deps, repeatBody());
  assert.equal(r.status, 201);
  const out = JSON.parse(r.body);
  assert.equal(out.id, null);
  const nextAt = Date.UTC(2026, 10, 6, 16);
  const stored = { parts: ['weight', 'note'], weekday: 5, minute: 1080, tz: 'Africa/Cairo' };
  assert.deepEqual(out.repeat, { ...stored, nextAt });
  const link = store.docs.get('coachLinks/c1_u1')!;
  assert.deepEqual(link.checkinRepeat, stored);
  assert.equal(link.checkinNextAt, nextAt);
  assert.equal(requests(store).length, 0);
});

test("the client's profile tz wins over the body's", async () => {
  const { store, deps } = setup();
  await ask(deps, repeatBody({ tz: 'America/New_York' }));
  assert.equal((store.docs.get('coachLinks/c1_u1')!.checkinRepeat as { tz: string }).tz, 'Africa/Cairo');
});

test("the body's tz is used when the profile has none", async () => {
  const { store, deps } = setup({ profile: { name: 'Mona' } });
  await ask(deps, repeatBody({ tz: 'America/New_York' }));
  const link = store.docs.get('coachLinks/c1_u1')!;
  assert.equal((link.checkinRepeat as { tz: string }).tz, 'America/New_York');
  assert.equal(link.checkinNextAt, nextDue(t0, 5, 1080, 'America/New_York'));
});

test("a profile tz that isn't a zone ('Foo/Bar') falls back to the body's", async () => {
  const { store, deps } = setup({ profile: { name: 'Mona', tz: 'Foo/Bar' } });
  assert.equal((await ask(deps, repeatBody())).status, 201);
  assert.equal((store.docs.get('coachLinks/c1_u1')!.checkinRepeat as { tz: string }).tz, 'Africa/Cairo');
});

test('now and repeat together do both', async () => {
  const { store, deps } = setup();
  const out = JSON.parse((await ask(deps, { ...repeatBody(), now: true })).body);
  assert.equal(typeof out.id, 'string');
  assert.equal(out.repeat.nextAt, Date.UTC(2026, 10, 6, 16));
  assert.equal(requests(store).length, 1);
  assert.equal((requests(store)[0][1] as { repeat: boolean }).repeat, false);
});

test('{repeat: null} alone (no parts) clears both', async () => {
  const { store, deps } = setup();
  await ask(deps, repeatBody());
  const r = await ask(deps, { repeat: null });
  assert.equal(r.status, 201);
  assert.deepEqual(JSON.parse(r.body), { id: null, repeat: null });
  const link = store.docs.get('coachLinks/c1_u1')!;
  assert.equal('checkinRepeat' in link, false);
  assert.equal('checkinNextAt' in link, false);
});

test('bad bodies → 400 badRequest', async () => {
  const { store, deps } = setup();
  const bad: unknown[] = [
    { parts: ['inbody'] },
    {},
    { now: true },
    { now: true, parts: [] },
    { now: true, parts: ['x'] },
    { now: true, parts: ['note', 'note'] },
    { now: true, parts: ['inbody', 'photos', 'weight', 'note', 'note'] },
    { now: 'yes', parts: ['note'] },
    { parts: ['note'], repeat: 5 },
    repeatBody({ weekday: 0 }),
    repeatBody({ weekday: 8 }),
    repeatBody({ weekday: 1.5 }),
    repeatBody({ minute: 1440 }),
    repeatBody({ minute: -1 }),
    { parts: ['note'], repeat: {} },
  ];
  for (const b of bad) {
    const r = await ask(deps, b);
    assert.equal(r.status, 400, JSON.stringify(b));
    assert.deepEqual(JSON.parse(r.body), { error: 'badRequest' });
  }
  assert.equal(requests(store).length, 0);
  assert.equal('checkinRepeat' in store.docs.get('coachLinks/c1_u1')!, false);
});

test('the sixth ask in a day → 429 tooManyCheckins', async () => {
  const { store, deps, setNow } = setup();
  for (let i = 0; i < 5; i++) {
    setNow(t0 + i * 1000);
    assert.equal((await ask(deps, { now: true, parts: ['note'] })).status, 201);
  }
  setNow(t0 + 6000);
  const r = await ask(deps, { now: true, parts: ['note'] });
  assert.equal(r.status, 429);
  assert.deepEqual(JSON.parse(r.body), { error: 'tooManyCheckins' });
  assert.equal(requests(store).length, 5);
  // The next UTC day starts afresh; a repeat alone never counts.
  setNow(Math.floor(t0 / day) * day + day + 1000);
  assert.equal((await ask(deps, { now: true, parts: ['note'] })).status, 201);
});

test('a repeat is not limited by the day count', async () => {
  const { deps } = setup();
  for (let i = 0; i < 6; i++) assert.equal((await ask(deps, repeatBody())).status, 201);
});

test('ended link → 403 notLinked', async () => {
  const { store, deps } = setup({ link: 'ended' });
  const r = await ask(deps, { now: true, parts: ['note'] });
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
  assert.equal(requests(store).length, 0);
});

test('client backup off → 409 backupOff', async () => {
  const { store, deps } = setup({ backup: false });
  const r = await ask(deps, { now: true, parts: ['note'] });
  assert.equal(r.status, 409);
  assert.deepEqual(JSON.parse(r.body), { error: 'backupOff' });
  assert.equal(requests(store).length, 0);
});

test('the client calling it → refused (not their link); no token → 401', async () => {
  const { deps } = setup();
  const r = await ask(deps, { now: true, parts: ['note'] }, 'client');
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
  assert.equal((await ask(deps, {}, 'nope')).status, 401);
});

test('GET → 405', async () => {
  const { deps } = setup();
  const r = await handle({ method: 'GET', path: '/api/coach/clients/u1/checkins', query: {}, headers: { authorization: 'Bearer coach' }, body: '' }, deps);
  assert.equal(r.status, 405);
});

test("MemoryStore '<=' filters numbers and skips missing fields", async () => {
  const store = new MemoryStore(() => t0);
  store.docs.set('c/a', { at: 5 });
  store.docs.set('c/b', { at: 10 });
  store.docs.set('c/c', { at: 11 });
  store.docs.set('c/d', { other: 1 });
  store.docs.set('c/e', { at: 'x' });
  const rows = await store.query('c', { where: [['at', '<=', 10]], orderBy: ['at', 'asc'] });
  assert.deepEqual(rows.map(([id]) => id), ['a', 'b']);
});

test('a body tz that is not a zone is a 400 only when the profile has no valid tz', async () => {
  for (const tz of ['Mars/Base', 7]) {
    const none = setup({ profile: { name: 'Mona' } });
    assert.equal((await ask(none.deps, repeatBody({ tz }))).status, 400);
    const bad = setup({ profile: { name: 'Mona', tz: 'Foo/Bar' } });
    assert.equal((await ask(bad.deps, repeatBody({ tz }))).status, 400);
    const { store, deps } = setup();
    assert.equal((await ask(deps, repeatBody({ tz }))).status, 201);
    assert.equal((store.docs.get('coachLinks/c1_u1')!.checkinRepeat as { tz: string }).tz, 'Africa/Cairo');
  }
});

test('a link ended before the write gets no check-in fields back', async () => {
  const { store, deps } = setup();
  // The link is read as active, then ends before the transaction runs.
  const real = store.transact.bind(store);
  store.transact = (async (body: Parameters<typeof real>[0]) => {
    store.docs.set('coachLinks/c1_u1', { ...store.docs.get('coachLinks/c1_u1')!, status: 'ended' });
    return real(body);
  }) as typeof store.transact;
  for (const b of [{ now: true, parts: ['note'] }, repeatBody(), { repeat: null }]) {
    const r = await ask(deps, b);
    assert.equal(r.status, 403, JSON.stringify(b));
    assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
  }
  const link = store.docs.get('coachLinks/c1_u1')!;
  assert.ok(linkCheckinFields.every((f) => !(f in link)));
  assert.equal(requests(store).length, 0);
});

test('toFirestore: a listed field with no value becomes a delete; undefined is left alone', () => {
  const out = toFirestore({ a: 1, u: undefined }, ['a', 'gone']);
  assert.equal(out.a, 1);
  assert.deepEqual(out.gone, FieldValue.delete());
  assert.equal('u' in out && out.u !== undefined, false);
  assert.equal('a' in toFirestore({ a: 1 }), true);
  assert.equal('gone' in toFirestore({ a: 1 }), false);
});
