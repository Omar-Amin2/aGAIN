// Sending a program and the coach's templates (src/coach/programs.ts, templates.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';

import { handle, type CoachDeps } from '../src/coach/server.ts';
import { itemInputs, parseProgram } from '../src/coach/programs.ts';
import { seedExercises } from '../src/mcp/library.ts';
import { type Data, MemoryStore } from '../src/mcp/store.ts';

const t0 = Date.UTC(2026, 10, 3, 9);

function setup(opts: { access?: boolean; link?: 'active' | 'ended' | 'none'; backup?: boolean } = {}) {
  const { access = true, link = 'active', backup = true } = opts;
  const store = new MemoryStore(() => t0);
  if (access) store.docs.set('coach_access/coach1', { enabled: true });
  store.docs.set('profiles/coach1', { name: 'Karim' });
  if (link !== 'none') {
    store.docs.set('coachLinks/coach1_client1', {
      coachUid: 'coach1', clientUid: 'client1', status: link, scopes: { body: false }, endedAt: null,
      createdAt: { millis: t0 - 60_000 },
    });
  }
  store.docs.set('users/client1', backup ? { consent: { version: 1, cloudAt: 5 } } : {});
  const deps: CoachDeps = {
    store,
    verifyIdToken: async (t) => (t === 'good' ? 'coach1' : t === 'client' ? 'client1' : null),
    now: () => t0,
    library: seedExercises,
    readAvatar: async () => null,
  };
  return { store, deps };
}

const call = (deps: CoachDeps, path: string, body: unknown, raw?: string, token = 'good') =>
  handle(
    { method: 'POST', path, query: {}, headers: { authorization: `Bearer ${token}` }, body: raw ?? JSON.stringify(body) },
    deps,
  );

const ex = (over: Record<string, unknown> = {}) => ({ id: 'seed-bench-press', name: 'Barbell Bench Press', sets: 3, reps: 8, ...over });
const day = (name = 'Push', exercises: unknown[] = [ex()]) => ({ format: 'workout_tracker_routine', name, exercises });
const program = (over: Record<string, unknown> = {}) => ({ name: 'Strength', daysPerWeek: 3, days: [day()], ...over });
const send = (deps: CoachDeps, body: unknown = program(), raw?: string) =>
  call(deps, '/api/coach/clients/client1/programs', body, raw);
const sent = (store: MemoryStore) => [...store.docs].filter(([k]) => k.startsWith('users/client1/coachPrograms/'));

test('send stores a pending program and nothing under routines', async () => {
  const { store, deps } = setup();
  const r = await send(deps);
  assert.equal(r.status, 201);
  const { id } = JSON.parse(r.body);
  const doc = store.docs.get(`users/client1/coachPrograms/${id}`)!;
  assert.equal(doc.status, 'pending');
  assert.equal(doc.coachName, 'Karim');
  assert.equal(doc.linkId, 'coach1_client1');
  assert.equal(doc.coachUid, 'coach1');
  assert.equal(doc.name, 'Strength');
  assert.equal(doc.daysPerWeek, 3);
  assert.equal(doc.acceptedAt, null);
  assert.deepEqual(doc.sentAt, { millis: t0 });
  assert.equal([...store.docs.keys()].filter((k) => k.includes('/routines/')).length, 0);
});

test('a second send replaces the first', async () => {
  const { store, deps } = setup();
  const a = JSON.parse((await send(deps)).body).id;
  const b = JSON.parse((await send(deps)).body).id;
  assert.equal(store.docs.get(`users/client1/coachPrograms/${a}`)!.status, 'replaced');
  const second = store.docs.get(`users/client1/coachPrograms/${b}`)!;
  assert.equal(second.status, 'pending');
  assert.equal(second.update, false);
});

test('send after an accepted one is an update', async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/coachPrograms/old', { linkId: 'coach1_client1', status: 'accepted', sentAt: { millis: t0 - 1000 } });
  store.docs.set('users/client1/coachPrograms/other', { linkId: 'coach9_client1', status: 'pending' });
  const id = JSON.parse((await send(deps)).body).id;
  assert.equal(store.docs.get(`users/client1/coachPrograms/${id}`)!.update, true);
  assert.equal(store.docs.get('users/client1/coachPrograms/old')!.status, 'accepted');
  assert.equal(store.docs.get('users/client1/coachPrograms/other')!.status, 'pending');
});

test('no link → 403 notLinked', async () => {
  const r = await send(setup({ link: 'none' }).deps);
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
});

test('ended link → 403 notLinked', async () => {
  const r = await send(setup({ link: 'ended' }).deps);
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
});

test('client backup off → 409 backupOff', async () => {
  const { store, deps } = setup({ backup: false });
  const r = await send(deps);
  assert.equal(r.status, 409);
  assert.deepEqual(JSON.parse(r.body), { error: 'backupOff' });
  assert.equal(sent(store).length, 0);
});

test('no coach_access still sends: any account can coach (20 Nov)', async () => {
  const r = await send(setup({ access: false }).deps);
  assert.equal(r.status, 201);
});

test('invalidProgram for', async (t) => {
  const { store, deps } = setup();
  const cases: [string, unknown, string?][] = [
    ['empty days', program({ days: [] })],
    ['29 days', program({ days: Array.from({ length: 29 }, () => day()) })],
    ['a day with no exercises', program({ days: [day('Push', [])] })],
    ['daysPerWeek 8', program({ daysPerWeek: 8 })],
    ['an unknown exercise without muscle_group', program({ days: [day('Push', [{ name: 'Zottman Twist', sets: 3, reps: 8 }])] })],
    ['a wrong format', program({ days: [{ ...day(), format: 'other' }] })],
    ['a nameless program', program({ name: ' ' })],
    ['a body over 256 000 bytes', null, JSON.stringify({ name: 'x', pad: 'x'.repeat(256_001) })],
  ];
  for (const [name, body, raw] of cases) {
    await t.test(name, async () => {
      const r = await send(deps, body, raw);
      assert.equal(r.status, 400);
      assert.deepEqual(JSON.parse(r.body), { error: 'invalidProgram' });
    });
  }
  assert.equal(sent(store).length, 0);
});

test('28 days and 7 a week are fine', async () => {
  const { deps } = setup();
  const r = await send(deps, program({ daysPerWeek: 7, days: Array.from({ length: 28 }, () => day()) }));
  assert.equal(r.status, 201);
});

test('itemInputs keeps a library id and drops a custom one', () => {
  const d = day('Push', [ex(), ex({ id: '6f1c2d7e-0000-4000-8000-000000000000', name: 'My Press' })]);
  assert.deepEqual(itemInputs(d).map((i) => i.exercise_id), ['seed-bench-press', undefined]);
});

test('itemInputs drops what does not travel', () => {
  const [i] = itemInputs(day('Push', [ex({
    set_plan: [1], progression: 'weight', training_max_kg: 100, set_rest_seconds: [60], next_rest_seconds: 30, rest_seconds: 120,
  })]));
  for (const k of ['set_plan', 'progression', 'training_max_kg', 'set_rest_seconds', 'next_rest_seconds']) assert.ok(!(k in i), k);
  assert.equal(i.rest_seconds, 120);
});

test('parseProgram strips what does not travel before storing', () => {
  const p = parseProgram(
    program({ days: [day('Push', [ex({ set_plan: [1], progression: 'weight', training_max_kg: 100, set_rest_seconds: [60], next_rest_seconds: 30 })])] }),
    seedExercises,
  );
  const e = (p.days[0].exercises as Record<string, unknown>[])[0];
  assert.deepEqual(Object.keys(e).sort(), ['id', 'name', 'reps', 'sets']);
});

test('a new exercise made on one day is known on the next', () => {
  const made = { name: 'Zottman Twist', muscle_group: 'Arms', sets: 3, reps: 8 };
  const p = parseProgram(program({ days: [day('A', [made]), day('B', [{ name: 'zottman twist', sets: 2, reps: 10 }])] }), seedExercises);
  assert.equal(p.days.length, 2);
});

test('templates: save, overwrite by id, 101st → 409 tooManyTemplates, delete', async () => {
  const { store, deps } = setup();
  const made = await call(deps, '/api/coach/templates', program());
  assert.equal(made.status, 201);
  const { id } = JSON.parse(made.body);
  assert.deepEqual(
    Object.keys(store.docs.get(`coaches/coach1/templates/${id}`)!).sort(),
    ['days', 'daysPerWeek', 'name', 'updatedAt'],
  );
  const again = await call(deps, '/api/coach/templates', { ...program({ name: 'Renamed' }), id });
  assert.equal(JSON.parse(again.body).id, id);
  assert.equal(store.docs.get(`coaches/coach1/templates/${id}`)!.name, 'Renamed');
  for (let i = 1; i < 100; i++) store.docs.set(`coaches/coach1/templates/t${i}`, { name: `T${i}` });
  const full = await call(deps, '/api/coach/templates', program());
  assert.equal(full.status, 409);
  assert.deepEqual(JSON.parse(full.body), { error: 'tooManyTemplates' });
  // Overwriting at the limit is still fine.
  assert.equal((await call(deps, '/api/coach/templates', { ...program(), id })).status, 201);
  const del = await call(deps, `/api/coach/templates/${id}/delete`, {});
  assert.equal(del.status, 200);
  assert.deepEqual(JSON.parse(del.body), {});
  assert.equal(store.docs.has(`coaches/coach1/templates/${id}`), false);
  assert.equal((await call(deps, `/api/coach/templates/${id}/delete`, {})).status, 200);
});

test('templates need no coach_access, but a valid program', async () => {
  assert.ok((await call(setup({ access: false }).deps, '/api/coach/templates', program())).status < 300);
  const r = await call(setup().deps, '/api/coach/templates', program({ days: [] }));
  assert.deepEqual(JSON.parse(r.body), { error: 'invalidProgram' });
});

test('send after an accepted one of an ended earlier link is not an update (P17)', async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/coachPrograms/old', { linkId: 'coach1_client1', status: 'accepted', sentAt: { millis: t0 - 120_000 } });
  const id = JSON.parse((await send(deps)).body).id;
  assert.equal(store.docs.get(`users/client1/coachPrograms/${id}`)!.update, false);
});

test('templates: ids ".", ".." and "__x__" → 400 badRequest (P17)', async () => {
  const { store, deps } = setup();
  for (const id of ['.', '..', '__x__', '____']) {
    const r = await call(deps, '/api/coach/templates', { ...program(), id });
    assert.equal(r.status, 400, id);
    assert.deepEqual(JSON.parse(r.body), { error: 'badRequest' });
  }
  assert.equal([...store.docs.keys()].filter((k) => k.startsWith('coaches/')).length, 0);
  assert.equal((await call(deps, '/api/coach/templates', { ...program(), id: '__x' })).status, 201);
});

// Accepting a program (acceptProgram): the client's call.

const folder = 'From Coach Karim';
const banded = { name: 'Banded Face Pull', muscle_group: 'Shoulders', equipment: 'band', sets: 3, reps: 15 };
const threeDays = () =>
  program({ days: [day('Push A', [ex(), banded]), day('Pull', [banded]), day('Legs', [ex({ id: 'seed-back-squat', name: 'Back Squat' })])] });
const accept = (deps: CoachDeps, id: string, body: unknown = { folder }) =>
  call(deps, `/api/coach/programs/${id}/accept`, body, undefined, 'client');
const sendId = async (deps: CoachDeps, body: unknown = threeDays()) => {
  const r = await send(deps, body);
  assert.equal(r.status, 201, r.body);
  return JSON.parse(r.body).id as string;
};
const docsIn = (store: MemoryStore, collection: string) =>
  [...store.docs].filter(([k]) => k.startsWith(`users/client1/${collection}/`)).map(([k, d]) => [k.split('/').pop()!, d] as [string, Data]);
const snapshot = (store: MemoryStore) => structuredClone([...store.docs].sort(([a], [b]) => (a < b ? -1 : 1)));
const bookkeeping = ['deleted', 'deviceId', 'serverUpdatedAt', 'updatedAt'];

test('accept writes the program and its days under new ids, stamped as the coach', async () => {
  const { store, deps } = setup();
  const id = await sendId(deps);
  const r = await accept(deps, id);
  assert.equal(r.status, 200, r.body);
  const out = JSON.parse(r.body);
  const written = [...docsIn(store, 'routines'), ...docsIn(store, 'programs'), ...docsIn(store, 'exercises')];
  assert.ok(written.length >= 5);
  for (const [, d] of written) {
    assert.equal(d.deviceId, 'coach');
    assert.equal(d.deleted, false);
    assert.ok((d.updatedAt as number) >= t0);
    assert.deepEqual(d.serverUpdatedAt, { millis: t0 });
  }
  const head = store.docs.get('users/client1')!;
  assert.deepEqual([head.lastWriteAt, head.lastWriteDevice], [{ millis: t0 }, 'coach']);
  const [[programId, prog]] = docsIn(store, 'programs');
  assert.equal(out.programId, programId);
  assert.equal(prog.templateId, 'custom:3');
  assert.deepEqual(
    [prog.name, prog.startedAt, prog.archivedAt, prog.coachLinkId, prog.coachProgramId],
    ['Strength', t0, null, 'coach1_client1', id],
  );
  const days = docsIn(store, 'routines').map(([, d]) => d).sort((a, b) => Number(a.programDay) - Number(b.programDay));
  assert.deepEqual(days.map((d) => d.programDay), [0, 1, 2]);
  assert.deepEqual(days.map((d) => d.position), [0, 1, 2]);
  assert.deepEqual(days.map((d) => d.name), ['Push A', 'Pull', 'Legs']);
  for (const d of days) {
    assert.deepEqual([d.folder, d.programId, d.createdAt, d.coachLinkId, d.coachProgramId], [folder, programId, t0, 'coach1_client1', id]);
  }
  const itemIds = days.flatMap((d) => (d.items as Data[]).map((i) => i.id));
  assert.equal(new Set(itemIds).size, itemIds.length);
  assert.deepEqual(out.updated, []);
  assert.deepEqual(out.added, ['Push A', 'Pull', 'Legs']);
  const sendDoc = store.docs.get(`users/client1/coachPrograms/${id}`)!;
  assert.equal(sendDoc.status, 'accepted');
  assert.deepEqual(sendDoc.acceptedAt, { millis: t0 });
  assert.deepEqual(sendDoc.result, out);
});

test('accept makes it the only running program', async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/programs/mine', { name: 'Mine', startedAt: 1, archivedAt: null, updatedAt: 5, deleted: false, deviceId: 'phone' });
  store.docs.set('users/client1/programs/done', { name: 'Done', startedAt: 1, archivedAt: 9, updatedAt: 5, deleted: false, deviceId: 'phone' });
  const out = JSON.parse((await accept(deps, await sendId(deps))).body);
  const mine = store.docs.get('users/client1/programs/mine')!;
  assert.equal(mine.archivedAt, t0);
  assert.deepEqual([mine.deviceId, mine.name], ['coach', 'Mine']);
  assert.equal(store.docs.get('users/client1/programs/done')!.archivedAt, 9);
  const running = docsIn(store, 'programs').filter(([, d]) => d.deleted !== true && d.archivedAt == null);
  assert.deepEqual(running.map(([p]) => p), [out.programId]);
});

test("accept still wins when the client's own program began after the server's clock", async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/programs/mine', { name: 'Mine', startedAt: t0 + 3_600_000, archivedAt: null, updatedAt: 5, deleted: false, deviceId: 'phone' });
  const out = JSON.parse((await accept(deps, await sendId(deps))).body);
  const mine = store.docs.get('users/client1/programs/mine')!;
  const fresh = store.docs.get(`users/client1/programs/${out.programId}`)!;
  assert.ok((fresh.startedAt as number) > (mine.startedAt as number));
  assert.equal(fresh.archivedAt, null);
  // Ended after it began: not read as a program that never ran.
  assert.ok((mine.archivedAt as number) > (mine.startedAt as number));
});

test("a new version tombstones the first version's routines and program", async () => {
  const { store, deps } = setup();
  const first = JSON.parse((await accept(deps, await sendId(deps, program({ days: [day('Push A'), day('Pull')] })))).body);
  const v1 = docsIn(store, 'routines').map(([r]) => r);
  const second = await accept(deps, await sendId(deps, program({ days: [day('push a'), day('Legs')] })));
  const out = JSON.parse(second.body);
  for (const r of v1) assert.deepEqual(Object.keys(store.docs.get(`users/client1/routines/${r}`)!).sort(), bookkeeping);
  const old = store.docs.get(`users/client1/programs/${first.programId}`)!;
  assert.deepEqual(Object.keys(old).sort(), bookkeeping);
  assert.deepEqual([old.deleted, old.deviceId], [true, 'coach']);
  assert.notEqual(out.programId, first.programId);
  assert.deepEqual(out.updated, ['push a']);
  assert.deepEqual(out.added, ['Legs']);
});

test('updated and added name the new days (Push A over Push A)', async () => {
  const { deps } = setup();
  await accept(deps, await sendId(deps, program({ days: [day('Push A'), day('Pull')] })));
  const out = JSON.parse((await accept(deps, await sendId(deps, program({ days: [day('Push A'), day('Legs')] })))).body);
  assert.deepEqual(out.updated, ['Push A']);
  assert.deepEqual(out.added, ['Legs']);
});

test('a routine the client deleted stays the tombstone it was', async () => {
  const { store, deps } = setup();
  await accept(deps, await sendId(deps, program({ days: [day('Push A'), day('Pull')] })));
  const [r] = docsIn(store, 'routines').find(([, d]) => d.name === 'Pull')!;
  const gone = { updatedAt: t0 + 5, serverUpdatedAt: { millis: t0 }, deviceId: 'phone', deleted: true };
  store.docs.set(`users/client1/routines/${r}`, gone);
  const out = JSON.parse((await accept(deps, await sendId(deps, program({ days: [day('Push A'), day('Pull')] })))).body);
  assert.deepEqual(store.docs.get(`users/client1/routines/${r}`), gone);
  assert.deepEqual(out.updated, ['Push A']);
  assert.deepEqual(out.added, ['Pull']);
});

test("the client's own routines and a copy without coachLinkId are untouched", async () => {
  const { store, deps } = setup();
  await accept(deps, await sendId(deps, program({ days: [day('Push A')] })));
  const own = { name: 'Mine', items: [], updatedAt: 3, deviceId: 'phone', deleted: false, folder: null, programId: null };
  const copy = { name: 'Push A', items: [], updatedAt: 4, deviceId: 'phone', deleted: false, folder: folder, coachProgramId: 'x' };
  store.docs.set('users/client1/routines/own', own);
  store.docs.set('users/client1/routines/copy', copy);
  assert.equal((await accept(deps, await sendId(deps))).status, 200);
  assert.deepEqual(store.docs.get('users/client1/routines/own'), own);
  assert.deepEqual(store.docs.get('users/client1/routines/copy'), copy);
});

test('routines of an ended earlier link are left alone (P7)', async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/coachPrograms/old', { linkId: 'coach1_client1', status: 'accepted', sentAt: { millis: t0 - 120_000 } });
  const kept = { name: 'Old', items: [], updatedAt: 3, deviceId: 'coach', deleted: false, coachLinkId: 'coach1_client1', coachProgramId: 'old' };
  const keptProgram = { name: 'Old', archivedAt: 7, updatedAt: 3, deviceId: 'coach', deleted: false, coachLinkId: 'coach1_client1', coachProgramId: 'old' };
  store.docs.set('users/client1/routines/old1', kept);
  store.docs.set('users/client1/programs/oldp', keptProgram);
  const out = JSON.parse((await accept(deps, await sendId(deps))).body);
  assert.deepEqual(store.docs.get('users/client1/routines/old1'), kept);
  assert.deepEqual(store.docs.get('users/client1/programs/oldp'), keptProgram);
  assert.deepEqual(out.updated, []);
});

test('sessions and sets are never written', async () => {
  const { store, deps } = setup();
  store.docs.set('users/client1/sessions/s1', { name: 'Push', finishedAt: 5, updatedAt: 5, deleted: false });
  store.docs.set('users/client1/sets/x1', { sessionId: 's1', reps: 5, updatedAt: 5, deleted: false });
  const before = snapshot(store).filter(([k]) => /\/(sessions|sets)\//.test(k));
  await accept(deps, await sendId(deps));
  await accept(deps, await sendId(deps));
  assert.deepEqual(snapshot(store).filter(([k]) => /\/(sessions|sets)\//.test(k)), before);
});

test("a coach's own exercise is made once across days and reused by the next version", async () => {
  const { store, deps } = setup();
  await accept(deps, await sendId(deps));
  await accept(deps, await sendId(deps));
  const named = docsIn(store, 'exercises').filter(([, d]) => d.name === 'Banded Face Pull');
  assert.equal(named.length, 1);
  const [exId] = named[0];
  const live = docsIn(store, 'routines').filter(([, d]) => d.deleted !== true);
  const uses = live.flatMap(([, d]) => (d.items as Data[]).filter((i) => i.exerciseName === 'Banded Face Pull'));
  assert.equal(uses.length, 2);
  for (const i of uses) assert.equal(i.exerciseId, exId);
});

test('accept twice returns the same programId and writes nothing more', async () => {
  const { store, deps } = setup();
  const id = await sendId(deps);
  const a = JSON.parse((await accept(deps, id)).body);
  const before = snapshot(store);
  const again = await accept(deps, id);
  assert.equal(again.status, 200);
  assert.deepEqual(JSON.parse(again.body), a);
  assert.deepEqual(snapshot(store), before);
});

test('accept errors', async (t) => {
  await t.test('replaced → 410', async () => {
    const { store, deps } = setup();
    const a = await sendId(deps);
    await sendId(deps);
    const before = snapshot(store);
    const r = await accept(deps, a);
    assert.equal(r.status, 410);
    assert.deepEqual(JSON.parse(r.body), { error: 'replaced' });
    assert.deepEqual(snapshot(store), before);
  });
  await t.test('ended link → 403 notLinked', async () => {
    const { store, deps } = setup();
    const id = await sendId(deps);
    store.docs.set('coachLinks/coach1_client1', { ...store.docs.get('coachLinks/coach1_client1')!, status: 'ended' });
    const r = await accept(deps, id);
    assert.equal(r.status, 403);
    assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
    assert.equal(docsIn(store, 'routines').length, 0);
  });
  await t.test('a send of an earlier link generation → 403 notLinked', async () => {
    const { store, deps } = setup();
    store.docs.set('users/client1/coachPrograms/stale', { ...program(), linkId: 'coach1_client1', status: 'pending', sentAt: { millis: t0 - 120_000 } });
    const r = await accept(deps, 'stale');
    assert.equal(r.status, 403);
    assert.deepEqual(JSON.parse(r.body), { error: 'notLinked' });
  });
  await t.test("another client's id → 404", async () => {
    const { store, deps } = setup();
    store.docs.set('users/client2/coachPrograms/theirs', { ...program(), linkId: 'coach1_client2', status: 'pending', sentAt: { millis: t0 } });
    const r = await accept(deps, 'theirs');
    assert.equal(r.status, 404);
    assert.deepEqual(JSON.parse(r.body), { error: 'notFound' });
    assert.equal((await accept(deps, 'nothing')).status, 404);
  });
  await t.test('41-character folder → 400', async () => {
    const { store, deps } = setup();
    const id = await sendId(deps);
    const r = await accept(deps, id, { folder: 'x'.repeat(41) });
    assert.equal(r.status, 400);
    assert.deepEqual(JSON.parse(r.body), { error: 'badRequest' });
    assert.equal(docsIn(store, 'routines').length, 0);
    assert.equal(store.docs.get(`users/client1/coachPrograms/${id}`)!.status, 'pending');
  });
  await t.test('backup off → 409 backupOff', async () => {
    const { store, deps } = setup();
    const id = await sendId(deps);
    store.docs.set('users/client1', {});
    const r = await accept(deps, id);
    assert.equal(r.status, 409);
    assert.deepEqual(JSON.parse(r.body), { error: 'backupOff' });
    assert.equal(docsIn(store, 'routines').length, 0);
  });
  await t.test('needs no coach_access, but a token', async () => {
    const { deps } = setup({ access: false });
    deps.store.set('coach_access/coach1', { enabled: true });
    const id = await sendId(deps);
    await deps.store.delete('coach_access/coach1');
    assert.equal((await accept(deps, id)).status, 200);
    const r = await handle({ method: 'POST', path: `/api/coach/programs/${id}/accept`, query: {}, headers: {}, body: '{}' }, deps);
    assert.equal(r.status, 401);
  });
});

/** The keys of a document and of its items, for comparing shapes (as mcp.test.ts does). */
function shape(d: Data): Data {
  const items = Array.isArray(d.items) ? (d.items as Data[]) : null;
  return {
    keys: Object.keys(d).sort(),
    ...(items ? { itemKeys: [...new Set(items.flatMap((i) => Object.keys(i)))].sort() } : {}),
  };
}

test('the fixture matches what accept writes', async () => {
  const { store, deps } = setup();
  await accept(deps, await sendId(deps));
  const strip = (d: Data) => Object.fromEntries(Object.entries(d).filter(([k]) => k !== 'serverUpdatedAt'));
  const [[programId, prog]] = docsIn(store, 'programs');
  const [routineId, routine] = docsIn(store, 'routines').find(([, d]) => d.programDay === 0)!;
  const [exerciseId, exercise] = docsIn(store, 'exercises')[0];
  const written = {
    program: { id: programId, ...strip(prog) },
    routine: { id: routineId, ...strip(routine) },
    exercise: { id: exerciseId, ...strip(exercise) },
  };
  const fixtureUrl = new URL('../../test/fixtures/coach_program.json', import.meta.url);
  if (process.env.UPDATE_FIXTURES) writeFileSync(fixtureUrl, `${JSON.stringify(written, null, 2)}\n`);
  const fixture = JSON.parse(readFileSync(fixtureUrl, 'utf8'));
  for (const k of ['program', 'routine', 'exercise'] as const) {
    assert.deepEqual(shape(written[k]), shape(fixture[k]), 'run with UPDATE_FIXTURES=1 after changing the documents');
  }
});
