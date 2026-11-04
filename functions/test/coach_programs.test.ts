// Sending a program and the coach's templates (src/coach/programs.ts, templates.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle, type CoachDeps } from '../src/coach/server.ts';
import { itemInputs, parseProgram } from '../src/coach/programs.ts';
import { seedExercises } from '../src/mcp/library.ts';
import { MemoryStore } from '../src/mcp/store.ts';

const t0 = Date.UTC(2026, 10, 3, 9);

function setup(opts: { access?: boolean; link?: 'active' | 'ended' | 'none'; backup?: boolean } = {}) {
  const { access = true, link = 'active', backup = true } = opts;
  const store = new MemoryStore(() => t0);
  if (access) store.docs.set('coach_access/coach1', { enabled: true });
  store.docs.set('profiles/coach1', { name: 'Karim' });
  if (link !== 'none') {
    store.docs.set('coachLinks/coach1_client1', {
      coachUid: 'coach1', clientUid: 'client1', status: link, scopes: { body: false }, endedAt: null,
    });
  }
  store.docs.set('users/client1', backup ? { consent: { version: 1, cloudAt: 5 } } : {});
  const deps: CoachDeps = {
    store,
    verifyIdToken: async (t) => (t === 'good' ? 'coach1' : null),
    now: () => t0,
    library: seedExercises,
    readAvatar: async () => null,
  };
  return { store, deps };
}

const call = (deps: CoachDeps, path: string, body: unknown, raw?: string) =>
  handle(
    { method: 'POST', path, query: {}, headers: { authorization: 'Bearer good' }, body: raw ?? JSON.stringify(body) },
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
  store.docs.set('users/client1/coachPrograms/old', { linkId: 'coach1_client1', status: 'accepted' });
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

test('no coach_access → 403 notAllowed', async () => {
  const r = await send(setup({ access: false }).deps);
  assert.equal(r.status, 403);
  assert.deepEqual(JSON.parse(r.body), { error: 'notAllowed' });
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

test('templates need coach_access and a valid program', async () => {
  assert.equal((await call(setup({ access: false }).deps, '/api/coach/templates', program())).status, 403);
  const r = await call(setup().deps, '/api/coach/templates', program({ days: [] }));
  assert.deepEqual(JSON.parse(r.body), { error: 'invalidProgram' });
});
