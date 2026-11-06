// Coach push triggers (src/coach/triggers.ts) with a fake messenger.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { PushMessage } from '../src/coach/push.ts';
import { eventWindowMs, onLinkWritten, onProgramCreated, onWorkoutEvent } from '../src/coach/triggers.ts';
import { type Data, MemoryStore } from '../src/mcp/store.ts';
import { FakeMessenger } from './fake_messenger.ts';

const hour = 3_600_000;
const t0 = Date.UTC(2026, 10, 5, 12);
const id = 'coach1_client1';

function world(now = t0) {
  const store = new MemoryStore(() => now);
  store.docs.set('profiles/coach1', { name: 'Karim' });
  store.docs.set('profiles/client1', { name: 'Mona' });
  store.docs.set('users/coach1/pushTokens/a', { token: 'coachTok', lang: 'en', platform: 'android' });
  store.docs.set('users/client1/pushTokens/b', { token: 'clientTok', lang: 'en', platform: 'ios' });
  const messenger = new FakeMessenger();
  const deps = { store, messenger, now: () => now };
  const sent = (): PushMessage[] => messenger.calls.flat();
  return { store, messenger, deps, sent };
}

const link = (status: string, extra: Data = {}): Data => ({
  coachUid: 'coach1',
  clientUid: 'client1',
  status,
  scopes: { body: true },
  createdAt: { millis: t0 - hour },
  endedAt: null,
  endedBy: null,
  notifyWorkouts: false,
  notifyPRs: false,
  ...extra,
});

// ---- links ----

test('accept pushes the coach "Mona accepted your invite" with linkId', async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, null, link('active'));
  assert.deepEqual(sent().map((m) => [m.token, m.data.type, m.data.linkId]), [['coachTok', 'inviteAccepted', 'coach1_client1']]);
  assert.equal(sent()[0].title, 'Mona accepted your invite');
  assert.equal(sent()[0].data.targetId, '');
});

test('re-accepting an ended link pushes again', async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, null, link('active'));
  await onLinkWritten(deps, id, link('active'), link('ended', { endedAt: { millis: t0 } }));
  await onLinkWritten(deps, id, link('ended', { endedAt: { millis: t0 } }), link('active', { createdAt: { millis: t0 + 1 } }));
  assert.deepEqual(sent().map((m) => m.data.type), ['inviteAccepted', 'linkEndedByClient', 'inviteAccepted']);
});

test('a scopes.body change pushes nothing', async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, link('active'), link('active', { scopes: { body: false } }));
  assert.equal(sent().length, 0);
});

test('the coach ends (endedBy coach1) → the client hears "Coach Karim ended coaching"', async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, link('active'), link('ended', { endedAt: { millis: t0 }, endedBy: 'coach1' }));
  assert.deepEqual(sent().map((m) => [m.token, m.data.type, m.title]), [['clientTok', 'linkEndedByCoach', 'Coach Karim ended coaching']]);
});

test("the client's own end (endedBy null) → the coach hears \"Mona ended coaching\"", async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, link('active'), link('ended', { endedAt: { millis: t0 } }));
  assert.deepEqual(sent().map((m) => [m.token, m.data.type, m.title]), [['coachTok', 'linkEndedByClient', 'Mona ended coaching']]);
});

test('a deleted link or an ended link edited pushes nothing', async () => {
  const { deps, sent } = world();
  await onLinkWritten(deps, id, link('active'), null);
  await onLinkWritten(deps, id, link('ended'), link('ended', { scopes: { body: false } }));
  assert.equal(sent().length, 0);
});

test('a link trigger delivered twice pushes once', async () => {
  const { deps, sent } = world();
  const ended = link('ended', { endedAt: { millis: t0 }, endedBy: 'coach1' });
  await onLinkWritten(deps, id, null, link('active'));
  await onLinkWritten(deps, id, null, link('active'));
  await onLinkWritten(deps, id, link('active'), ended);
  await onLinkWritten(deps, id, link('active'), ended);
  assert.deepEqual(sent().map((m) => m.data.type), ['inviteAccepted', 'linkEndedByCoach']);
});

// ---- programs ----

const send = (extra: Data = {}): Data => ({
  linkId: id,
  coachUid: 'coach1',
  coachName: 'Karim',
  name: 'Push Pull Legs',
  sentAt: { millis: t0 },
  status: 'pending',
  update: false,
  ...extra,
});

test('a pending send pushes programSent with targetId = the send id', async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('active'));
  await onProgramCreated(deps, 'client1', 's1', send());
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title]),
    [['clientTok', { type: 'programSent', linkId: id, targetId: 's1' }, 'Coach Karim sent you Push Pull Legs']],
  );
});

test('update: true → programUpdated', async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('active'));
  await onProgramCreated(deps, 'client1', 's1', send({ update: true }));
  assert.deepEqual(sent().map((m) => m.data.type), ['programUpdated']);
});

test('a send whose link ended meanwhile pushes nothing', async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('ended'));
  await onProgramCreated(deps, 'client1', 's1', send());
  assert.equal(sent().length, 0);
});

test('a replaced or accepted send pushes nothing', async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('active'));
  await onProgramCreated(deps, 'client1', 's1', send({ status: 'replaced' }));
  await onProgramCreated(deps, 'client1', 's2', send({ status: 'accepted' }));
  assert.equal(sent().length, 0);
});

test("a send naming another client's link pushes nothing; a send delivered twice pushes once", async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('active'));
  await onProgramCreated(deps, 'client2', 's1', send());
  await onProgramCreated(deps, 'client1', 's1', send({ linkId: 'a/b' }));
  assert.equal(sent().length, 0);
  await onProgramCreated(deps, 'client1', 's1', send());
  await onProgramCreated(deps, 'client1', 's1', send());
  assert.equal(sent().length, 1);
});

// ---- workout events ----

function workoutWorld(opts: { workouts?: boolean; prs?: boolean; finishedAt?: number; session?: Data | null; linked?: boolean } = {}) {
  const w = world();
  if (opts.linked !== false) {
    w.store.docs.set(`coachLinks/${id}`, link('active', { notifyWorkouts: opts.workouts ?? false, notifyPRs: opts.prs ?? false }));
  }
  const finishedAt = opts.finishedAt ?? t0 - hour;
  const session = opts.session === undefined ? { date: finishedAt - hour, finishedAt, deleted: false } : opts.session;
  if (session !== null) w.store.docs.set('users/client1/sessions/w1', session);
  return w;
}

const event = (extra: Data = {}): Data => ({ kind: 'workoutFinished', finishedAt: t0 - hour, prs: 0, at: { millis: t0 }, ...extra });

test('workout event: both switches off → nothing', async () => {
  const { deps, sent } = workoutWorld();
  await onWorkoutEvent(deps, 'client1', 'w1', event({ prs: 2 }));
  assert.equal(sent().length, 0);
});

test('notifyWorkouts → workoutFinished', async () => {
  const { deps, sent } = workoutWorld({ workouts: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title]),
    [['coachTok', { type: 'workoutFinished', linkId: id, targetId: 'w1' }, 'Mona finished a workout']],
  );
});

test('notifyPRs and prs 2 → newRecord only', async () => {
  const { deps, sent } = workoutWorld({ workouts: true, prs: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event({ prs: 2 }));
  assert.equal(sent().length, 1);
  assert.equal(sent()[0].data.type, 'newRecord');
  assert.equal(sent()[0].title, 'Mona set a personal record');
});

test('notifyPRs and prs 0, notifyWorkouts off → nothing', async () => {
  const { deps, sent } = workoutWorld({ prs: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event({ prs: 0 }));
  assert.equal(sent().length, 0);
});

test('finished 13 h ago → nothing', async () => {
  const { deps, sent } = workoutWorld({ workouts: true, finishedAt: t0 - 13 * hour });
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  assert.equal(sent().length, 0);
  assert.equal(eventWindowMs, 12 * hour);
});

test("the session's finishedAt counts, not the event's", async () => {
  const { deps, sent } = workoutWorld({ workouts: true, finishedAt: t0 - 13 * hour });
  await onWorkoutEvent(deps, 'client1', 'w1', event({ finishedAt: t0 - hour }));
  assert.equal(sent().length, 0);
});

test('no session, a deleted one, or an unfinished one → nothing', async () => {
  for (const session of [null, { updatedAt: 5, deleted: true }, { date: t0, finishedAt: t0 - hour, deletedAt: t0 }, { date: t0 }]) {
    const { deps, sent } = workoutWorld({ workouts: true, session });
    await onWorkoutEvent(deps, 'client1', 'w1', event());
    assert.equal(sent().length, 0, JSON.stringify(session));
  }
});

test('no active link → nothing', async () => {
  const { deps, sent } = workoutWorld({ workouts: true, linked: false });
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  assert.equal(sent().length, 0);
});

test('another kind → nothing', async () => {
  const { deps, sent } = workoutWorld({ workouts: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event({ kind: 'other' }));
  assert.equal(sent().length, 0);
});

test('run twice → one push', async () => {
  const { deps, sent } = workoutWorld({ workouts: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  assert.equal(sent().length, 1);
});

test('an event deleted and written again for the same session → one push', async () => {
  const { store, deps, sent } = workoutWorld({ workouts: true });
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  store.docs.delete('users/client1/coachEvents/w1');
  await onWorkoutEvent(deps, 'client1', 'w1', event({ at: { millis: t0 + 1 } }));
  assert.equal(sent().length, 1);
});

test('at most 10 workout pushes per link per day', async () => {
  const { store, deps, sent } = workoutWorld({ workouts: true });
  for (let i = 0; i < 12; i++) {
    store.docs.set(`users/client1/sessions/s${i}`, { date: t0 - 2 * hour, finishedAt: t0 - hour });
    await onWorkoutEvent(deps, 'client1', `s${i}`, event());
  }
  assert.equal(sent().length, 10);
});

test('a session capped today never pushes on a later day', async () => {
  const w = workoutWorld({ workouts: true });
  const late = Date.UTC(2026, 10, 5, 23, 30);
  const lateDeps = { ...w.deps, now: () => late };
  for (let i = 0; i < 11; i++) {
    w.store.docs.set(`users/client1/sessions/s${i}`, { date: late - hour, finishedAt: late - 10 * 60_000 });
    await onWorkoutEvent(lateDeps, 'client1', `s${i}`, event());
  }
  assert.equal(w.sent().length, 10);
  // Delivered again after midnight, still inside the 12 h window.
  await onWorkoutEvent({ ...w.deps, now: () => late + hour }, 'client1', 's10', event());
  assert.equal(w.sent().length, 10);
});

test('a session finished up to 24 h ahead of the clock (a fast phone) still pushes; beyond that, nothing', async () => {
  const fast = workoutWorld({ workouts: true, finishedAt: t0 + 23 * hour });
  await onWorkoutEvent(fast.deps, 'client1', 'w1', event());
  assert.equal(fast.sent().length, 1);
  const tooFar = workoutWorld({ workouts: true, finishedAt: t0 + 25 * hour });
  await onWorkoutEvent(tooFar.deps, 'client1', 'w1', event());
  assert.equal(tooFar.sent().length, 0);
});

test('every claim carries its linkId and expires in 30 days, and holds no names', async () => {
  const day = 86_400_000;
  const { store, deps } = workoutWorld({ workouts: true });
  await onLinkWritten(deps, id, null, link('active'));
  store.docs.set('users/client1/coachPrograms/s1', {});
  await onProgramCreated(deps, 'client1', 's1', send());
  await onWorkoutEvent(deps, 'client1', 'w1', event());
  const claims = [...store.docs].filter(([k]) => k.startsWith('coach_pushes/'));
  assert.equal(claims.length, 3);
  for (const [k, d] of claims) {
    assert.equal(d.linkId, id, k);
    assert.ok(d.expireAt instanceof Date, k);
    assert.equal((d.expireAt as Date).getTime(), t0 + 30 * day, k);
    assert.ok(!JSON.stringify(d).includes('Mona') && !JSON.stringify(d).includes('Karim'), k);
  }
});

test('the daily cap starts over the next day', async () => {
  const w = workoutWorld({ workouts: true });
  for (let i = 0; i < 10; i++) {
    w.store.docs.set(`users/client1/sessions/s${i}`, { date: t0 - 2 * hour, finishedAt: t0 - hour });
    await onWorkoutEvent(w.deps, 'client1', `s${i}`, event());
  }
  const tomorrow = t0 + 24 * hour;
  w.store.docs.set('users/client1/sessions/n1', { date: tomorrow - 2 * hour, finishedAt: tomorrow - hour });
  await onWorkoutEvent({ ...w.deps, now: () => tomorrow }, 'client1', 'n1', event());
  assert.equal(w.sent().length, 11);
});
