// Check-in and shared-photo pushes, the repeat scheduler (src/coach/triggers.ts)
// and unsharing when a link ends (src/coach/photos.ts), on a MemoryStore with a
// fake messenger and a fixed clock.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { linkCheckinFields, nextDue } from '../src/coach/checkins.ts';
import { unshareLink } from '../src/coach/photos.ts';
import { type PushMessage, pushTag } from '../src/coach/push.ts';
import {
  maxPhotoPushesPerDay,
  onCheckinCreated,
  onCheckinRequestCreated,
  onCoachEvent,
  onWorkoutEvent,
  runCheckinSchedule,
} from '../src/coach/triggers.ts';
import { type Data, MemoryStore } from '../src/mcp/store.ts';
import { FakeMessenger } from './fake_messenger.ts';

const hour = 3_600_000;
const day = 24 * hour;
/** Friday 6 Nov 2026, 18:00 in Dubai (UTC+4, no DST): a repeat's due time. */
const due = Date.UTC(2026, 10, 6, 14);
const t0 = due + 5 * 60_000;
const id = 'coach1_client1';
const reqPath = (r: string) => `users/client1/checkinRequests/${r}`;

function world(now = t0) {
  const store = new MemoryStore(() => now);
  store.docs.set('profiles/coach1', { name: 'Karim' });
  store.docs.set('profiles/client1', { name: 'Mona' });
  store.docs.set('users/coach1/pushTokens/a', { token: 'coachTok', lang: 'en', platform: 'android' });
  store.docs.set('users/client1/pushTokens/b', { token: 'clientTok', lang: 'en', platform: 'ios' });
  store.docs.set('users/client1', { consent: { version: 1, cloudAt: 1, photosAt: 1 } });
  store.docs.set(`coachLinks/${id}`, link('active'));
  const messenger = new FakeMessenger();
  const deps = { store, messenger, now: () => now };
  const sent = (): PushMessage[] => messenger.calls.flat();
  return { store, messenger, deps, sent };
}

function link(status: string, extra: Data = {}): Data {
  return {
    coachUid: 'coach1',
    clientUid: 'client1',
    status,
    createdAt: { millis: t0 - 30 * day },
    notifyWorkouts: false,
    notifyPRs: false,
    ...extra,
  };
}

const request = (extra: Data = {}): Data => ({
  linkId: id,
  coachName: 'Karim',
  parts: ['inbody', 'photos'],
  createdAt: { millis: t0 },
  dueAt: t0,
  repeat: false,
  status: 'open',
  ...extra,
});

// ---- requests ----

test('a request pushes the client once', async () => {
  const { deps, sent } = world();
  await onCheckinRequestCreated(deps, 'client1', 'q1', request());
  await onCheckinRequestCreated(deps, 'client1', 'q1', request());
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title]),
    [['clientTok', { type: 'checkinRequested', linkId: id, targetId: 'q1' }, 'Coach Karim wants your check-in: InBody and photos']],
  );
  assert.equal(sent()[0].tag, pushTag('checkin', id));
});

test('a request on an ended link pushes nothing', async () => {
  const { store, deps, sent } = world();
  store.docs.set(`coachLinks/${id}`, link('ended'));
  await onCheckinRequestCreated(deps, 'client1', 'q1', request());
  assert.equal(sent().length, 0);
});

test('a request naming another client, or not open, pushes nothing', async () => {
  const { deps, sent } = world();
  await onCheckinRequestCreated(deps, 'client2', 'q1', request());
  await onCheckinRequestCreated(deps, 'client1', 'q2', request({ status: 'replaced' }));
  assert.equal(sent().length, 0);
});

test('a repeat created 13 h after its due time pushes nothing', async () => {
  const { deps, sent } = world();
  await onCheckinRequestCreated(deps, 'client1', 'q1', request({ repeat: true, dueAt: t0 - 13 * hour }));
  assert.equal(sent().length, 0);
});

// ---- check-ins ----

const checkin = (extra: Data = {}): Data => ({
  linkId: id,
  requestId: 'q1',
  submittedAt: t0 - hour,
  updatedAt: t0 - hour,
  deviceId: 'phone',
  deleted: false,
  ...extra,
});

function openWorld() {
  const w = world();
  w.store.docs.set(reqPath('q1'), request({ dueAt: t0 - day }));
  w.store.docs.set(`coachLinks/${id}`, link('active', { checkinOpen: 'q1', checkinOpenAt: t0 - day, checkinRemindAt: t0 + day }));
  return w;
}

test('a check-in answers its request, clears the link\'s checkinOpen, checkinOpenAt and checkinRemindAt and pushes the coach "Mona sent their check-in"', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', checkin());
  const req = store.docs.get(reqPath('q1'))!;
  assert.equal(req.status, 'answered');
  assert.equal(req.checkinId, 'c1');
  assert.deepEqual(req.answeredAt, { millis: t0 });
  const l = store.docs.get(`coachLinks/${id}`)!;
  for (const f of ['checkinOpen', 'checkinOpenAt', 'checkinRemindAt']) assert.ok(!(f in l), f);
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title]),
    [['coachTok', { type: 'checkinSubmitted', linkId: id, targetId: 'c1' }, 'Mona sent their check-in']],
  );
});

test('a check-in answering a request that is no longer the open one leaves the link fields alone', async () => {
  const { store, deps, sent } = openWorld();
  store.docs.set(reqPath('q0'), request());
  await onCheckinCreated(deps, 'client1', 'c1', checkin({ requestId: 'q0' }));
  assert.equal(store.docs.get(reqPath('q0'))!.status, 'answered');
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinOpen, 'q1');
  assert.equal(sent().length, 1);
});

test("a check-in for another link's request leaves it open and pushes nothing", async () => {
  const { store, deps, sent } = openWorld();
  store.docs.set(reqPath('q1'), request({ linkId: 'coach2_client1' }));
  await onCheckinCreated(deps, 'client1', 'c1', checkin());
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'open');
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinOpen, 'q1');
  assert.equal(sent().length, 0);
});

test('a second check-in for the same request: one push in all', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', checkin());
  await onCheckinCreated(deps, 'client1', 'c2', checkin());
  await onCheckinCreated(deps, 'client1', 'c1', checkin());
  assert.equal(sent().length, 1);
  assert.equal(store.docs.get(reqPath('q1'))!.checkinId, 'c1');
});

test('a check-in with no requestId pushes nothing', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', checkin({ requestId: null }));
  await onCheckinCreated(deps, 'client1', 'c2', checkin({ requestId: undefined }));
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'open');
  assert.equal(sent().length, 0);
});

test('submitted 13 h ago: answered, no push', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', checkin({ submittedAt: t0 - 13 * hour }));
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'answered');
  assert.ok(!('checkinOpen' in store.docs.get(`coachLinks/${id}`)!));
  assert.equal(sent().length, 0);
});

test('submitted 25 h ahead of now: nothing', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', checkin({ submittedAt: t0 + 25 * hour }));
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'open');
  assert.equal(sent().length, 0);
  await onCheckinCreated(deps, 'client1', 'c2', checkin({ submittedAt: t0 + 23 * hour }));
  assert.equal(sent().length, 1);
});

test('a tombstone does nothing', async () => {
  const { store, deps, sent } = openWorld();
  await onCheckinCreated(deps, 'client1', 'c1', { updatedAt: 5, deviceId: 'phone', deleted: true });
  await onCheckinCreated(deps, 'client1', 'c2', checkin({ deleted: true }));
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'open');
  assert.equal(sent().length, 0);
});

test('a check-in on an ended link does nothing', async () => {
  const { store, deps, sent } = openWorld();
  store.docs.set(`coachLinks/${id}`, link('ended', { checkinOpen: 'q1' }));
  await onCheckinCreated(deps, 'client1', 'c1', checkin());
  assert.equal(store.docs.get(reqPath('q1'))!.status, 'open');
  assert.equal(sent().length, 0);
});

// ---- photos and workout events ----

function photoWorld() {
  const w = world();
  w.store.docs.set('users/client1/photos/p1', { sharedWithLink: id, deleted: false, updatedAt: 5 });
  w.store.docs.set('users/client1/photos/p2', { sharedWithLink: id, deleted: false, updatedAt: 5 });
  w.store.docs.set('users/client1/photos/p3', { sharedWithLink: null, deleted: false, updatedAt: 5 });
  return w;
}

const photosEvent = (ids = ['p1', 'p2', 'p3']): Data => ({ kind: 'photosShared', photoIds: ids, at: { millis: t0 } });

test('photos event: two of three ids shared with the link → "Mona shared 2 photos"', async () => {
  const { deps, sent } = photoWorld();
  await onCoachEvent(deps, 'client1', 'e1', photosEvent());
  await onCoachEvent(deps, 'client1', 'e1', photosEvent());
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title]),
    [['coachTok', { type: 'photosShared', linkId: id, targetId: '' }, 'Mona shared 2 photos']],
  );
  assert.equal(sent()[0].tag, pushTag('photos', id));
});

test('photos event: none shared → nothing', async () => {
  const { store, deps, sent } = photoWorld();
  store.docs.set('users/client1/photos/p2', { sharedWithLink: 'coach2_client1', deleted: false });
  store.docs.set('users/client1/photos/p1', { updatedAt: 6, deleted: true });
  await onCoachEvent(deps, 'client1', 'e1', photosEvent());
  await onCoachEvent(deps, 'client1', 'e2', photosEvent([]));
  await onCoachEvent(deps, 'client1', 'e3', photosEvent(Array.from({ length: 21 }, () => 'p1')));
  assert.equal(sent().length, 0);
});

test('photos event: the eleventh event of the day → nothing', async () => {
  const { deps, sent } = photoWorld();
  for (let i = 0; i < 11; i++) await onCoachEvent(deps, 'client1', `e${i}`, photosEvent());
  assert.equal(maxPhotoPushesPerDay, 10);
  assert.equal(sent().length, 10);
});

function finishSession(store: MemoryStore, sid: string) {
  store.docs.set(`users/client1/sessions/${sid}`, { date: t0 - 2 * hour, finishedAt: t0 - hour, deleted: false });
}

test("ten workout pushes today don't stop a photos push", async () => {
  const { store, deps, sent } = photoWorld();
  store.docs.set(`coachLinks/${id}`, link('active', { notifyWorkouts: true }));
  for (let i = 0; i < 10; i++) {
    finishSession(store, `s${i}`);
    await onCoachEvent(deps, 'client1', `s${i}`, { kind: 'workoutFinished', prs: 0 });
  }
  assert.equal(sent().length, 10);
  await onCoachEvent(deps, 'client1', 'e1', photosEvent());
  assert.equal(sent().length, 11);
  assert.equal(sent()[10].data.type, 'photosShared');
});

test('ten photo events leave onWorkoutEvent pushing', async () => {
  const { store, deps, sent } = photoWorld();
  store.docs.set(`coachLinks/${id}`, link('active', { notifyWorkouts: true }));
  for (let i = 0; i < 10; i++) await onCoachEvent(deps, 'client1', `e${i}`, photosEvent());
  finishSession(store, 'w1');
  await onWorkoutEvent(deps, 'client1', 'w1', { kind: 'workoutFinished', prs: 0 });
  assert.equal(sent().length, 11);
  assert.equal(sent()[10].data.type, 'workoutFinished');
});

// ---- the scheduler ----

const repeat = { parts: ['weight', 'photos'], weekday: 5, minute: 18 * 60, tz: 'Asia/Dubai' };

function repeatWorld(nextAt = due, extra: Data = {}) {
  const w = world();
  w.store.docs.set(`coachLinks/${id}`, link('active', { checkinRepeat: repeat, checkinNextAt: nextAt, ...extra }));
  const requests = () => [...w.store.docs].filter(([k]) => k.startsWith('users/client1/checkinRequests/'));
  return { ...w, requests };
}

test('a due repeat creates one request and moves checkinNextAt a week on', async () => {
  const { store, deps, requests } = repeatWorld();
  assert.deepEqual(await runCheckinSchedule(deps, t0), { created: 1, reminded: 0, skipped: 0 });
  const [[path, req]] = requests();
  assert.equal(path, reqPath(`r_${pushTag('repeat', id)}_${due}`));
  assert.equal(req.status, 'open');
  assert.equal(req.repeat, true);
  assert.equal(req.dueAt, due);
  assert.equal(req.coachName, 'Karim');
  assert.deepEqual(req.parts, ['weight', 'photos']);
  const l = store.docs.get(`coachLinks/${id}`)!;
  assert.equal(l.checkinNextAt, due + 7 * day);
  assert.equal(l.checkinOpen, path.split('/').pop());
  assert.equal(l.checkinOpenAt, due);
  assert.equal(l.checkinRemindAt, due + 2 * day);
});

test('run twice at the same now → one request', async () => {
  const { deps, requests } = repeatWorld();
  await runCheckinSchedule(deps, t0);
  assert.deepEqual(await runCheckinSchedule(deps, t0), { created: 0, reminded: 0, skipped: 0 });
  assert.equal(requests().length, 1);
});

test('a run that stopped between the request and the move creates nothing twice', async () => {
  const { store, deps, requests } = repeatWorld();
  await runCheckinSchedule(deps, t0);
  store.docs.set(`coachLinks/${id}`, { ...store.docs.get(`coachLinks/${id}`)!, checkinNextAt: due });
  assert.equal((await runCheckinSchedule(deps, t0)).created, 0);
  assert.equal(requests().length, 1);
});

test('due 13 h ago → skipped, next week set, no request', async () => {
  const late = due + 13 * hour;
  const { store, deps, requests } = repeatWorld();
  assert.deepEqual(await runCheckinSchedule(deps, late), { created: 0, reminded: 0, skipped: 1 });
  assert.equal(requests().length, 0);
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinNextAt, due + 7 * day);
});

test('client backup off → skipped, next week set, no request', async () => {
  const { store, deps, requests } = repeatWorld();
  store.docs.set('users/client1', { consent: null });
  assert.deepEqual(await runCheckinSchedule(deps, t0), { created: 0, reminded: 0, skipped: 1 });
  assert.equal(requests().length, 0);
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinNextAt, due + 7 * day);
});

test("the profile's tz moved to Europe/London: one request, and the next due time is the following Friday 18:00 London", async () => {
  const { store, deps, requests } = repeatWorld();
  store.docs.set('profiles/client1', { name: 'Mona', tz: 'Europe/London' });
  assert.equal((await runCheckinSchedule(deps, t0)).created, 1);
  const next = store.docs.get(`coachLinks/${id}`)!.checkinNextAt as number;
  assert.equal(next, Date.UTC(2026, 10, 13, 18));
  // Later that Friday (18:00 London has passed) nothing more is due.
  assert.equal((await runCheckinSchedule(deps, Date.UTC(2026, 10, 6, 18, 5))).created, 0);
  assert.equal(requests().length, 1);
});

test('a malformed repeat (weekday 9) or one with no valid zone is cleared and creates no request', async () => {
  for (const bad of [{ ...repeat, weekday: 9 }, { ...repeat, tz: 'Not/AZone' }]) {
    const { store, deps, requests } = repeatWorld();
    store.docs.set(`coachLinks/${id}`, link('active', { checkinRepeat: bad, checkinNextAt: due }));
    await runCheckinSchedule(deps, t0);
    const l = store.docs.get(`coachLinks/${id}`)!;
    assert.ok(!('checkinRepeat' in l) && !('checkinNextAt' in l), JSON.stringify(bad));
    assert.equal(requests().length, 0, JSON.stringify(bad));
  }
});

test("an ended link's five fields are cleared", async () => {
  const { store, deps, requests } = repeatWorld(due, { checkinOpen: 'q1', checkinOpenAt: due, checkinRemindAt: due + 2 * day });
  store.docs.set(`coachLinks/${id}`, { ...store.docs.get(`coachLinks/${id}`)!, status: 'ended' });
  await runCheckinSchedule(deps, t0);
  const l = store.docs.get(`coachLinks/${id}`)!;
  for (const f of linkCheckinFields) assert.ok(!(f in l), f);
  assert.equal(l.status, 'ended');
  assert.equal(requests().length, 0);
});

function remindWorld(status: string) {
  const w = world();
  const openAt = t0 - 2 * day - hour;
  w.store.docs.set(reqPath('q1'), request({ dueAt: openAt, status, parts: ['inbody', 'photos', 'weight'] }));
  w.store.docs.set(`coachLinks/${id}`, link('active', { checkinOpen: 'q1', checkinOpenAt: openAt, checkinRemindAt: openAt + 2 * day }));
  return { ...w, openAt };
}

test('an open request 2 days old reminds once', async () => {
  const { deps, sent } = remindWorld('open');
  assert.deepEqual(await runCheckinSchedule(deps, t0), { created: 0, reminded: 1, skipped: 0 });
  assert.deepEqual(await runCheckinSchedule(deps, t0 + 15 * 60_000), { created: 0, reminded: 0, skipped: 0 });
  assert.deepEqual(
    sent().map((m) => [m.token, m.data, m.title, m.body]),
    [[
      'clientTok',
      { type: 'checkinReminder', linkId: id, targetId: 'q1' },
      'Coach Karim is waiting for your check-in',
      'It takes a minute: InBody, photos and weight.',
    ]],
  );
});

test("an answered one doesn't, and its checkinRemindAt is cleared", async () => {
  const { store, deps, sent } = remindWorld('answered');
  assert.equal((await runCheckinSchedule(deps, t0)).reminded, 0);
  assert.equal(sent().length, 0);
  assert.ok(!('checkinRemindAt' in store.docs.get(`coachLinks/${id}`)!));
});

test('a reminder leaves checkinOpen and checkinOpenAt set', async () => {
  const { store, deps, openAt } = remindWorld('open');
  await runCheckinSchedule(deps, t0);
  const l = store.docs.get(`coachLinks/${id}`)!;
  assert.equal(l.checkinOpen, 'q1');
  assert.equal(l.checkinOpenAt, openAt);
  assert.ok(!('checkinRemindAt' in l));
});

test('a reminder not yet due does nothing', async () => {
  const { store, deps, sent, openAt } = remindWorld('open');
  await runCheckinSchedule(deps, openAt + day);
  assert.equal(sent().length, 0);
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinRemindAt, openAt + 2 * day);
});

// ---- unsharing when a link ends ----

function mediaWorld(photosAt: unknown) {
  const store = new MemoryStore(() => t0);
  store.docs.set('users/client1', { consent: { version: 1, cloudAt: 1, photosAt } });
  store.docs.set(`coachLinks/${id}`, link('ended', { checkinRepeat: repeat, checkinNextAt: due, checkinOpen: 'q1' }));
  store.docs.set('users/client1/photos/p1', { date: 1, sharedWithLink: id, updatedAt: 5, deviceId: 'phone', deleted: false });
  store.docs.set('users/client1/photos/p2', { date: 2, sharedWithLink: 'coach2_client1', updatedAt: 5, deviceId: 'phone', deleted: false });
  const deleted: string[] = [];
  const deps = { store, now: () => t0, deleteFile: async (p: string) => void deleted.push(p) };
  return { store, deps, deleted };
}

test('unshareLink with backup on writes sharedWithLink: null with deviceId coach and moves the head', async () => {
  const { store, deps, deleted } = mediaWorld(1);
  assert.equal(await unshareLink(deps, id, 'client1'), 1);
  const rec = store.docs.get('users/client1/photos/p1')!;
  assert.ok('sharedWithLink' in rec && rec.sharedWithLink === null);
  assert.equal(rec.deviceId, 'coach');
  assert.equal(rec.date, 1);
  assert.ok((rec.updatedAt as number) > 5);
  const head = store.docs.get('users/client1')!;
  assert.deepEqual(head.lastWriteAt, { millis: t0 });
  assert.equal(head.lastWriteDevice, 'coach');
  assert.deepEqual(deleted, []);
  const l = store.docs.get(`coachLinks/${id}`)!;
  for (const f of linkCheckinFields) assert.ok(!(f in l), f);
});

test('unshareLink with backup off deletes the file and the record', async () => {
  const { store, deps, deleted } = mediaWorld(null);
  assert.equal(await unshareLink(deps, id, 'client1'), 1);
  assert.deepEqual(deleted, ['users/client1/photos/p1']);
  assert.equal(store.docs.has('users/client1/photos/p1'), false);
});

test('unshareLink: photos shared with another link are untouched', async () => {
  for (const photosAt of [1, null]) {
    const { store, deps } = mediaWorld(photosAt);
    const before = structuredClone(store.docs.get('users/client1/photos/p2'));
    await unshareLink(deps, id, 'client1');
    assert.deepEqual(store.docs.get('users/client1/photos/p2'), before);
  }
});

test('unshareLink: a second run changes nothing', async () => {
  for (const photosAt of [1, null]) {
    const { store, deps, deleted } = mediaWorld(photosAt);
    await unshareLink(deps, id, 'client1');
    const snapshot = structuredClone([...store.docs]);
    const files = deleted.length;
    assert.equal(await unshareLink(deps, id, 'client1'), 0);
    assert.deepEqual([...store.docs], snapshot);
    assert.equal(deleted.length, files);
  }
});

test('unshareLink after a re-link still unshares, warns, and leaves the active link\'s check-in fields alone', async () => {
  const { store, deps } = mediaWorld(1);
  store.docs.set(`coachLinks/${id}`, link('active', { checkinRepeat: repeat, checkinNextAt: due }));
  const warned: unknown[][] = [];
  const orig = console.warn;
  console.warn = (...a: unknown[]) => void warned.push(a);
  try {
    assert.equal(await unshareLink(deps, id, 'client1'), 1);
  } finally {
    console.warn = orig;
  }
  assert.equal(warned.length, 1);
  assert.equal(store.docs.get('users/client1/photos/p1')!.sharedWithLink, null);
  assert.equal(store.docs.get(`coachLinks/${id}`)!.checkinNextAt, due);
});

test('coachLinkPush unshares before it pushes', () => {
  const src = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  const body = src.slice(src.indexOf('export const coachLinkPush'));
  assert.ok(body.indexOf('unshareLink(') < body.indexOf('onLinkWritten('));
});

// ---- wiring ----

test('coachLinkPush is built with failurePolicy', () => {
  const src = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  const decl = src.match(/export const coachLinkPush = [\s\S]*?\.onWrite\(/);
  assert.ok(decl, 'coachLinkPush declared with onWrite');
  assert.ok(decl[0].includes('failurePolicy: true'), decl[0]);
  assert.ok(decl[0].includes("'coachLinks/{id}'"), decl[0]);
});
