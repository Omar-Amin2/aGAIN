// The MCP server (src/mcp), with the account in memory: library search,
// tool input brought into the app's ranges, the documents it writes (the
// security rules' contract, and test/fixtures/mcp_routine.json, which the
// app's own sync engine reads in test/cloud/sync/mcp_documents_test.dart),
// and OAuth and MCP end to end over handle().
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

import { bundledLibrary, findByName, search } from '../src/mcp/library.ts';
import { revokeAll } from '../src/mcp/oauth.ts';
import {
  Account,
  ToolError,
  createRoutine,
  deleteRoutine,
  deletedPath,
  listDeleted,
  listPrograms,
  moveRoutine,
  renameProgram,
  restoreRoutine,
  resolveItems,
  updateRoutine,
} from '../src/mcp/routines.ts';
import { type Request, handle } from '../src/mcp/server.ts';
import { type Data, MemoryStore } from '../src/mcp/store.ts';

const library = bundledLibrary(JSON.parse(readFileSync(new URL('../../assets/data/exercises.json', import.meta.url), 'utf8')));
const base = 'https://wt.example';
const day = 86_400_000;
const t0 = Date.UTC(2026, 9, 12, 9);

function account(backup = true): { store: MemoryStore; account: Account } {
  const store = new MemoryStore(() => t0);
  if (backup) store.docs.set('users/u1', { consent: { version: 1, cloudAt: t0 - day, changedAt: t0 - day }, displayName: 'Omar' });
  return { store, account: new Account(store, 'u1') };
}

test('the library: 870-odd exercises, the seeds first; search ranks names; a name matches however it is spelled', () => {
  assert.ok(library.length > 800);
  assert.equal(library[0].id, 'seed-bench-press');
  const incline = search(library, 'incline dumbbell press', { limit: 5 });
  assert.ok(incline.length > 0 && incline.every((e) => /incline/i.test(e.name)), JSON.stringify(incline.map((e) => e.name)));
  assert.equal(search(library, 'back squat')[0].id, 'seed-back-squat');
  assert.equal(search(library, 'lateral raise')[0].name, 'Side Lateral Raise', 'the plain one before "- With Bands"');
  assert.ok(search(library, '', { muscleGroup: 'Core', limit: 50 }).every((e) => e.muscleGroup === 'Core'));
  assert.equal(search(library, 'push up', { limit: 3 })[0].name, 'Pushups', 'words run together still match the plain one');
  assert.equal(findByName(library, 'barbell bench-press')?.id, 'seed-bench-press');
  const pullups = findByName(library, 'Pull-ups');
  assert.ok(pullups && /pull/i.test(pullups.name));
});

test('tool input is brought into the ranges the phone accepts', () => {
  const [a, b, c, d] = resolveItems(
    [
      { exercise_id: 'seed-back-squat', sets: 99, reps: '8', reps_max: 6, rest_seconds: 5000, warmup_sets: 40, rpe: 12, weight_kg: -5 },
      { exercise_id: 'seed-leg-press', sets: 3, reps: 12, reps_max: 15, rest_seconds: 5, rpe: 8 },
      { name: 'Wall Sit', muscle_group: 'legs', sets: 3, duration_seconds: 45, rest_seconds: 0 },
      { name: 'wall sit', sets: 2, duration_seconds: 30 },
    ],
    library,
  );
  assert.deepEqual([a.sets, a.reps, a.repsMax, a.restSeconds, a.warmupSets, a.rpe, a.weightKg], [50, 8, null, 900, 10, null, 0]);
  assert.deepEqual([b.repsMax, b.restSeconds, b.rpe], [15, 15, 8]);
  assert.equal(c.isNew, true);
  assert.deepEqual([c.reps, c.durationSeconds, c.restSeconds, c.exercise.muscleGroup], [0, 45, 0, 'Legs']);
  assert.equal((c.exercise as { tracking: string }).tracking, 'duration');
  assert.equal(d.exercise.id, c.exercise.id, 'one new exercise per name');

  const err = (items: unknown, message: RegExp) => assert.throws(() => resolveItems(items, library), (e) => e instanceof ToolError && message.test(e.message));
  err([], /at least one exercise/);
  err([{ exercise_id: 'seed-back-squat', sets: 0, reps: 5 }], /"sets"/);
  err([{ exercise_id: 'seed-back-squat', sets: 3 }], /give "reps"/);
  err([{ exercise_id: 'nope', sets: 3, reps: 5 }], /no exercise has the id/);
  err([{ name: 'Zercher Hold Walk', sets: 3, reps: 5 }], /muscle_group/);
});

test('supersets: neighbours with one number become a group, numbered in order; a lone member is none', () => {
  const groups = resolveItems(
    [7, 7, null, 3, 9, 9, 9].map((superset) => ({ exercise_id: 'seed-leg-press', sets: 3, reps: 10, superset })),
    library,
  ).map((i) => i.superset);
  assert.deepEqual(groups, [0, 0, null, null, 1, 1, 1]);
});

test('with backup off nothing is read or written', async () => {
  const { store, account: acc } = account(false);
  await assert.rejects(createRoutine(acc, { name: 'Push', exercises: [{ exercise_id: 'seed-bench-press', sets: 3, reps: 8 }] }, library), /Backup is off/);
  assert.equal(store.docs.size, 0);
});

/** The keys of a document and of its items, for comparing shapes. */
function shape(d: Data): Data {
  const items = Array.isArray(d.items) ? (d.items as Data[]) : null;
  return {
    keys: Object.keys(d).sort(),
    ...(items ? { itemKeys: [...new Set(items.flatMap((i) => Object.keys(i)))].sort() } : {}),
  };
}

test('create_routine writes what a phone writes: stamped, at the top, with its new exercise, and moves the head', async () => {
  const { store, account: acc } = account();
  const out = await createRoutine(
    acc,
    {
      name: '  Push   Day ',
      folder: 'PPL',
      exercises: [
        { exercise_id: 'seed-bench-press', sets: 3, reps: 6, reps_max: 10, rest_seconds: 150, warmup_sets: 1, superset: 1 },
        { exercise_id: 'seed-overhead-press', sets: 3, reps: 8, superset: 1 },
        { name: 'Banded Face Pull', muscle_group: 'Shoulders', equipment: 'band', sets: 3, reps: 15 },
      ],
    },
    library,
  );
  assert.equal(out.name, 'Push Day');
  assert.deepEqual(out.exercises.map((e) => e.isNew), [false, false, true]);
  const routine = store.docs.get(`users/u1/routines/${out.id}`)!;
  // firestore.rules' `stamped`.
  assert.ok(Object.keys(routine).length <= 64);
  assert.equal(routine.updatedAt, t0);
  assert.ok((routine.updatedAt as number) <= t0 + day);
  assert.deepEqual(routine.serverUpdatedAt, { millis: t0 });
  assert.equal(routine.deviceId, 'mcp');
  assert.equal(routine.deleted, false);
  assert.deepEqual([routine.name, routine.folder, routine.position, routine.createdAt, routine.programId], ['Push Day', 'PPL', 0, t0, null]);
  const items = routine.items as Data[];
  assert.deepEqual(items.map((i) => i.order), [0, 1, 2]);
  assert.deepEqual(items.map((i) => i.supersetGroup), [0, 0, null]);
  assert.deepEqual([items[0].exerciseName, items[0].muscleGroup, items[0].equipmentType], ['Barbell Bench Press', 'Chest', 'Barbell']);
  for (const i of items) {
    for (const f of ['id', 'exerciseId', 'targetSets', 'targetReps', 'targetWeightKg', 'order']) assert.notEqual(i[f], undefined, f);
  }
  const [newId] = [...store.docs.keys()].filter((k) => k.startsWith('users/u1/exercises/'));
  const exercise = store.docs.get(newId)!;
  assert.deepEqual(
    [exercise.name, exercise.muscleGroup, exercise.equipmentType, exercise.isCustom, exercise.tracking, exercise.deviceId],
    ['Banded Face Pull', 'Shoulders', 'Band', true, 'weightReps', 'mcp'],
  );
  assert.equal(items[2].exerciseId, newId.split('/').pop());
  const head = store.docs.get('users/u1')!;
  assert.deepEqual([head.lastWriteAt, head.lastWriteDevice, head.displayName], [{ millis: t0 }, 'mcp', 'Omar']);
  assert.ok((head.consent as Data).cloudAt, 'the consent stays');

  // The fixture the app's sync test reads: the same shape as written here.
  const fixtureUrl = new URL('../../test/fixtures/mcp_routine.json', import.meta.url);
  const strip = (d: Data) => Object.fromEntries(Object.entries(d).filter(([k]) => k !== 'serverUpdatedAt'));
  const written = { routine: { id: out.id, ...strip(routine) }, exercise: { id: newId.split('/').pop(), ...strip(exercise) } };
  if (process.env.UPDATE_FIXTURES) writeFileSync(fixtureUrl, `${JSON.stringify(written, null, 2)}\n`);
  const fixture = JSON.parse(readFileSync(fixtureUrl, 'utf8'));
  assert.deepEqual(shape(written.routine), shape(fixture.routine), 'run with UPDATE_FIXTURES=1 after changing the documents');
  assert.deepEqual(shape(written.exercise), shape(fixture.exercise));

  // A second routine with the same new name reuses the exercise; "ppl" is the folder there is.
  const again = await createRoutine(acc, { name: 'Pull', folder: 'ppl', exercises: [{ name: 'banded face pull', sets: 2, reps: 20 }] }, library);
  assert.equal(again.folder, 'PPL');
  assert.deepEqual(again.exercises, [{ name: 'Banded Face Pull', isNew: false }]);
  assert.equal([...store.docs.keys()].filter((k) => k.startsWith('users/u1/exercises/')).length, 1);
});

test('update_routine: items keep their ids by exercise, the stamp passes the version it replaces, the rest stays', async () => {
  const { store, account: acc } = account();
  const plan = { sets: [{ reps: 5, percent: 65 }, { reps: 5, percent: 75 }, { reps: 5, percent: 85, amrap: true }] };
  store.docs.set('users/u1/routines/r1', {
    name: 'Legs',
    createdAt: 1,
    position: 3,
    programId: 'p1',
    programDay: 2,
    folder: 'Old',
    futureField: 'kept',
    items: [
      { id: 'i-squat', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5, targetWeightKg: 100, order: 0, setPlan: plan, trainingMaxKg: 120, progression: 'linear' },
      { id: 'i-press', exerciseId: 'seed-leg-press', targetSets: 3, targetReps: 10, targetWeightKg: 150, order: 1, setRestSeconds: [60, 90, 120] },
    ],
    updatedAt: t0 + 5000, // stamped by a phone whose clock is ahead
    deviceId: 'phone-a',
    deleted: false,
  });
  const out = await updateRoutine(
    acc,
    'r1',
    {
      name: 'Leg Day',
      folder: null,
      exercises: [
        { exercise_id: 'seed-leg-press', sets: 4, reps: 10 },
        { exercise_id: 'seed-back-squat', sets: 3, reps: 5 },
        { exercise_id: 'seed-lat-pulldown', sets: 3, reps: 12 },
      ],
    },
    library,
  );
  assert.equal(out.folder, null);
  const d = store.docs.get('users/u1/routines/r1')!;
  assert.equal(d.updatedAt, t0 + 5001, 'past the version it replaces');
  assert.deepEqual([d.name, d.folder, d.position, d.programId, d.programDay, d.createdAt, d.futureField], ['Leg Day', null, 3, 'p1', 2, 1, 'kept']);
  const items = d.items as Data[];
  assert.deepEqual(items.map((i) => i.id).slice(0, 2), ['i-press', 'i-squat']);
  assert.equal(typeof items[2].id, 'string');
  assert.equal(items[0].setRestSeconds, undefined, 'four sets now: the per-set rests went');
  assert.deepEqual([items[1].setPlan, items[1].trainingMaxKg, items[1].progression], [plan, 120, 'linear'], 'same sets and reps: the plan stays');
  assert.equal(items[1].targetWeightKg, 0, 'weights are the tool\'s to give');

  // Only the name: the items stay as they are.
  await updateRoutine(acc, 'r1', { name: 'Legs again' }, library);
  assert.deepEqual((store.docs.get('users/u1/routines/r1')!.items as Data[]).map((i) => i.id), items.map((i) => i.id));

  store.docs.set('users/u1/routines/gone', { updatedAt: 1, deviceId: 'phone-a', deleted: true });
  await assert.rejects(updateRoutine(acc, 'gone', { name: 'X' }, library), /No routine has the id/);
  await assert.rejects(updateRoutine(acc, 'r1', {}, library), /Nothing to change/);
});

/** A synced routine as a phone wrote it. */
function routineDoc(name: string, extra: Data = {}): Data {
  return { name, createdAt: 1, position: 0, folder: null, programId: null, programDay: null, items: [], updatedAt: t0 - day, deviceId: 'phone-a', deleted: false, ...extra };
}

/** Upper Lower: four days, running; an ended program with one day; two of the lifter's own. */
function programs(store: MemoryStore) {
  store.docs.set('users/u1/programs/ul', { templateId: 'custom', name: 'UL', startedAt: t0 - 9 * day, archivedAt: null, updatedAt: t0 - day, deviceId: 'phone-a', deleted: false });
  store.docs.set('users/u1/programs/old', { templateId: 'ppl', name: 'PPL', startedAt: t0 - 99 * day, archivedAt: t0 - 50 * day, updatedAt: t0 - day, deviceId: 'phone-a', deleted: false });
  store.docs.set('users/u1/programs/gone', { updatedAt: 1, deviceId: 'phone-a', deleted: true });
  ['Upper A', 'Lower A', 'Upper B', 'Lower B'].forEach((n, i) => store.docs.set(`users/u1/routines/ul${i}`, routineDoc(n, { programId: 'ul', programDay: i, position: i })));
  store.docs.set('users/u1/routines/push', routineDoc('Push', { programId: 'old', programDay: 0 }));
  store.docs.set('users/u1/routines/arms', routineDoc('Arms', { folder: 'Extras', position: 5 }));
  store.docs.set('users/u1/routines/core', routineDoc('Core', { position: 6 }));
}

const days = (store: MemoryStore, program: string) =>
  [...store.docs].filter(([, d]) => d.programId === program && d.deleted === false).sort(([, a], [, b]) => Number(a.programDay) - Number(b.programDay)).map(([p, d]) => [p.split('/').pop(), d.programDay]);

test('list_programs: each live program, the running one marked, its days in order; rename_program renames only', async () => {
  const { store, account: acc } = account();
  programs(store);
  const listed = await listPrograms(acc);
  assert.deepEqual(listed.map((p) => [p.id, p.name, p.active]), [['ul', 'UL', true], ['old', 'PPL', false]]);
  assert.deepEqual(listed[0].days, [
    { day: 1, routine_id: 'ul0', name: 'Upper A' },
    { day: 2, routine_id: 'ul1', name: 'Lower A' },
    { day: 3, routine_id: 'ul2', name: 'Upper B' },
    { day: 4, routine_id: 'ul3', name: 'Lower B' },
  ]);

  await renameProgram(acc, 'ul', '  Upper   Lower ');
  const p = store.docs.get('users/u1/programs/ul')!;
  assert.deepEqual([p.name, p.templateId, p.startedAt, p.archivedAt, p.updatedAt, p.deviceId, p.deleted], ['Upper Lower', 'custom', t0 - 9 * day, null, t0, 'mcp', false]);
  assert.deepEqual(store.docs.get('users/u1')!.lastWriteAt, { millis: t0 });
  await assert.rejects(renameProgram(acc, 'gone', 'X'), /No program has the id/);
  await assert.rejects(renameProgram(acc, 'ul', ' '), /Give the program a name/);
});

test('move_routine: into a program at a day, the days renumbered; out to a folder; the program it leaves closes up', async () => {
  const { store, account: acc } = account();
  programs(store);
  const out = await moveRoutine(acc, 'arms', { programId: 'ul', day: 2 });
  assert.deepEqual(out.program, { id: 'ul', name: 'UL', day: 2 });
  assert.deepEqual(days(store, 'ul'), [['ul0', 0], ['arms', 1], ['ul1', 2], ['ul2', 3], ['ul3', 4]]);
  const arms = store.docs.get('users/u1/routines/arms')!;
  assert.deepEqual([arms.folder, arms.position, arms.deviceId, arms.updatedAt], ['Extras', 5, 'mcp', t0], 'its folder and place stay');
  assert.equal(store.docs.get('users/u1/routines/ul0')!.deviceId, 'phone-a', 'a day whose number is the same is not written');

  // Within the program: to the end; then out, into a folder spelled as the lifter has it.
  await moveRoutine(acc, 'arms', { programId: 'ul' });
  assert.deepEqual(days(store, 'ul').map(([id]) => id), ['ul0', 'ul1', 'ul2', 'ul3', 'arms']);
  const left = await moveRoutine(acc, 'ul1', { programId: null, folder: 'extras' });
  assert.equal(left.folder, 'extras', 'spelled as given: only a program day names Extras now');
  await moveRoutine(acc, 'ul1', { programId: null, folder: 'Legs' });
  const lower = store.docs.get('users/u1/routines/ul1')!;
  assert.deepEqual([lower.programId, lower.programDay, lower.folder], [null, null, 'Legs']);
  assert.deepEqual(days(store, 'ul'), [['ul0', 0], ['ul2', 1], ['ul3', 2], ['arms', 3]]);

  // From the ended program into the running one: the ended one is left with none, which is fine.
  await moveRoutine(acc, 'push', { programId: 'ul', day: 99 });
  assert.deepEqual(days(store, 'ul').at(-1), ['push', 4]);
  assert.deepEqual(days(store, 'old'), []);

  await assert.rejects(moveRoutine(acc, 'core', { programId: 'gone' }), /No program has the id/);
  await assert.rejects(moveRoutine(acc, 'nope', { programId: 'ul' }), /No routine has the id/);
});

test('move_routine keeps the one day a running program has left', async () => {
  const { store, account: acc } = account();
  store.docs.set('users/u1/programs/p', { templateId: 'x', name: 'Solo', startedAt: 1, archivedAt: null, updatedAt: 1, deviceId: 'phone-a', deleted: false });
  store.docs.set('users/u1/routines/only', routineDoc('Only', { programId: 'p', programDay: 0 }));
  await assert.rejects(moveRoutine(acc, 'only', { programId: null }), /only day "Solo" has left/);
  assert.equal(store.docs.get('users/u1/routines/only')!.programId, 'p');
});

test('delete_routine writes the sync engine\'s tombstone; a running program left with no day ends', async () => {
  const { store, account: acc } = account();
  programs(store);
  const out = await deleteRoutine(acc, 'core');
  assert.deepEqual(out, { id: 'core', name: 'Core', deleted: true, restorable_until: '2026-11-11' });
  // firestore.rules' `stamped`: a tombstone keeps only the bookkeeping fields.
  assert.deepEqual(store.docs.get('users/u1/routines/core'), { updatedAt: t0, serverUpdatedAt: { millis: t0 }, deviceId: 'mcp', deleted: true });
  assert.deepEqual(store.docs.get('users/u1')!.lastWriteDevice, 'mcp');
  await assert.rejects(deleteRoutine(acc, 'core'), /No routine has the id/);

  // A day of a running program: the others stay as they are.
  await deleteRoutine(acc, 'ul1');
  assert.deepEqual(days(store, 'ul'), [['ul0', 0], ['ul2', 2], ['ul3', 3]]);
  assert.equal(store.docs.get('users/u1/programs/ul')!.archivedAt, null);
  for (const id of ['ul0', 'ul2']) await deleteRoutine(acc, id);
  const last = await deleteRoutine(acc, 'ul3');
  assert.equal(last.ended_program, 'UL');
  const ul = store.docs.get('users/u1/programs/ul')!;
  assert.deepEqual([ul.archivedAt, ul.name, ul.deleted], [t0, 'UL', false], 'ended, not deleted');
  // The ended program's last day: nothing more to end.
  assert.equal((await deleteRoutine(acc, 'push')).ended_program, undefined);
  assert.equal(store.docs.get('users/u1/programs/old')!.archivedAt, t0 - 50 * day);
  assert.equal([...store.docs.keys()].filter((k) => k.startsWith('users/u1/routines/')).length, 7, 'no document is removed');
});

test('a deleted routine is kept 30 days off the synced copy, and restore_routine puts it back as a new routine', async () => {
  let now = t0;
  const { store, account: acc } = account();
  store.clock = () => now;
  programs(store);
  store.docs.set('users/u1/routines/ul1', routineDoc('Lower A', {
    programId: 'ul', programDay: 1, position: 1, folder: 'Legs',
    items: [{ id: 'i1', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5, targetWeightKg: 100, order: 0, setPlan: { sets: [] } }],
  }));
  await deleteRoutine(acc, 'ul1');
  const copy = store.docs.get(deletedPath('u1', 'ul1'))!;
  assert.deepEqual([copy.uid, copy.routineId, copy.programName, copy.programDay, copy.endedProgram, copy.deletedAt], ['u1', 'ul1', 'UL', 1, false, t0]);
  assert.ok(copy.expireAt instanceof Date && copy.expireAt.getTime() === t0 + 30 * day, 'the TTL policy\'s field');
  assert.equal((copy.routine as Data).updatedAt, undefined, 'no bookkeeping in the copy');
  assert.deepEqual(await listDeleted(acc), [
    { id: 'ul1', name: 'Lower A', exercises: 1, program: 'UL', deleted_on: '2026-10-12', restorable_until: '2026-11-11' },
  ]);

  now = t0 + day;
  const back = await restoreRoutine(acc, 'ul1');
  assert.notEqual(back.id, 'ul1', 'the tombstone is final: a new id');
  assert.deepEqual(back.program, { id: 'ul', name: 'UL', day: 2 });
  const r = store.docs.get(`users/u1/routines/${back.id}`)!;
  assert.deepEqual([r.name, r.folder, r.programId, r.programDay, r.position, r.createdAt, r.deviceId, r.deleted], ['Lower A', 'Legs', 'ul', 1, 7, 1, 'mcp', false]);
  const [item] = r.items as Data[];
  assert.notEqual(item.id, 'i1');
  assert.deepEqual([item.exerciseId, item.targetWeightKg, item.setPlan], ['seed-back-squat', 100, { sets: [] }]);
  assert.deepEqual(days(store, 'ul').map(([id]) => id), ['ul0', back.id, 'ul2', 'ul3']);
  assert.deepEqual(store.docs.get('users/u1/routines/ul1'), { updatedAt: t0, serverUpdatedAt: { millis: t0 }, deviceId: 'mcp', deleted: true }, 'the tombstone stays');
  assert.equal(store.docs.has(deletedPath('u1', 'ul1')), false, 'the copy goes once restored');
  await assert.rejects(restoreRoutine(acc, 'ul1'), /No routine deleted in the last 30 days/);

  // The last day of the running program: it ends, and runs again with its day back.
  for (const id of ['ul0', back.id, 'ul2']) await deleteRoutine(acc, id as string);
  assert.equal((await deleteRoutine(acc, 'ul3')).ended_program, 'UL');
  const again = await restoreRoutine(acc, 'ul3');
  assert.deepEqual(again.program, { id: 'ul', name: 'UL', day: 1, running_again: true });
  assert.equal(store.docs.get('users/u1/programs/ul')!.archivedAt, null);

  // A routine whose program is gone comes back as the lifter's own; past 30 days nothing comes back.
  await deleteRoutine(acc, 'push');
  store.docs.set('users/u1/programs/old', { updatedAt: t0 + 2 * day, deviceId: 'phone-a', deleted: true });
  const own = await restoreRoutine(acc, 'push');
  assert.equal(own.program, null);
  assert.equal(store.docs.get(`users/u1/routines/${own.id}`)!.programId, null);
  await deleteRoutine(acc, 'arms');
  now = t0 + day + 30 * day;
  await assert.rejects(restoreRoutine(acc, 'arms'), /No routine deleted in the last 30 days/);
  assert.deepEqual(await listDeleted(acc), []);
  assert.equal([...store.docs.keys()].some((k) => k.startsWith('mcp_deleted/')), false, 'past 30 days the copies go');
});

test('restore_routine makes no second copy of a routine the app restored already', async () => {
  const { store, account: acc } = account();
  store.docs.set('users/u1/routines/r', routineDoc('Arms', { createdAt: 42 }));
  await deleteRoutine(acc, 'r');
  // The phone's Recently deleted put it back: a new id, its name and creation date.
  store.docs.set('users/u1/routines/r2', routineDoc('Arms', { createdAt: 42 }));
  await assert.rejects(restoreRoutine(acc, 'r'), /back already \(restored in the app\), with the id "r2"/);
  assert.equal(store.docs.has(deletedPath('u1', 'r')), false, 'its copy goes');
  assert.equal([...store.docs.values()].filter((d) => d.name === 'Arms').length, 1);
});

test('deleting the account erases the copies of deleted routines too', async () => {
  const { store, account: acc } = account();
  store.docs.set('users/u1/routines/r', routineDoc('R'));
  await deleteRoutine(acc, 'r');
  assert.equal(store.docs.has(deletedPath('u1', 'r')), true);
  await revokeAll(store, 'u1');
  assert.equal(store.docs.has(deletedPath('u1', 'r')), false);
});

// ---- over HTTP ---------------------------------------------------------------

function server(backup = true) {
  const { store } = account(backup);
  const call = (method: string, path: string, init: Partial<Request> = {}) =>
    handle(
      { method, path, query: init.query ?? {}, headers: init.headers ?? {}, body: init.body ?? '' },
      { store, library, base, verifyIdToken: async (t) => (t === 'firebase-id-token' ? 'u1' : null) },
    );
  return { store, call };
}

const form = (fields: Record<string, string>) => ({
  headers: { 'content-type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams(fields).toString(),
});

async function connect(call: ReturnType<typeof server>['call']) {
  const reg = await call('POST', '/oauth/register', {
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ client_name: 'Claude', redirect_uris: ['https://claude.ai/api/mcp/auth_callback'] }),
  });
  assert.equal(reg.status, 201);
  const clientId = JSON.parse(reg.body).client_id as string;
  const verifier = randomBytes(32).toString('base64url');
  const params = {
    response_type: 'code',
    client_id: clientId,
    redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
    code_challenge: createHash('sha256').update(verifier).digest('base64url'),
    code_challenge_method: 'S256',
    state: 'xyz',
  };
  return { clientId, verifier, params };
}

test('OAuth: discovery, registration, the page, a pairing code from the app, PKCE, refresh; then MCP', async () => {
  const { store, call } = server();
  const prm = JSON.parse((await call('GET', '/.well-known/oauth-protected-resource')).body);
  assert.deepEqual([prm.resource, prm.authorization_servers], [`${base}/mcp`, [base]]);
  const asm = JSON.parse((await call('GET', '/.well-known/oauth-authorization-server')).body);
  assert.deepEqual([asm.issuer, asm.code_challenge_methods_supported, asm.registration_endpoint], [base, ['S256'], `${base}/oauth/register`]);

  const unauthorized = await call('POST', '/mcp', { body: '{}' });
  assert.equal(unauthorized.status, 401);
  assert.match(unauthorized.headers['www-authenticate'], /resource_metadata="https:\/\/wt\.example\/\.well-known\/oauth-protected-resource"/);

  const bad = await call('POST', '/oauth/register', {
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ redirect_uris: ['javascript:alert(1)'] }),
  });
  assert.equal(JSON.parse(bad.body).error, 'invalid_redirect_uri');

  const { clientId, verifier, params } = await connect(call);
  const page = await call('GET', '/oauth/authorize', { query: params });
  assert.equal(page.status, 200);
  assert.match(page.body, /Connect Claude to AGAIN/);
  assert.equal(page.headers['x-frame-options'], 'DENY');
  assert.match((await call('GET', '/oauth/authorize', { query: { ...params, redirect_uri: 'https://evil.example/cb' } })).body, /return address/);
  assert.match((await call('GET', '/oauth/authorize', { query: { ...params, code_challenge_method: 'plain' } })).body, /PKCE/);

  // A wrong code stays on the page.
  const wrong = await call('POST', '/oauth/authorize', form({ ...params, pairing_code: 'AAAA-BBBB' }));
  assert.equal(wrong.status, 400);
  assert.match(wrong.body, /isn&#39;t right or has run out/);

  // The app asks for a code with the lifter's Firebase ID token.
  assert.equal((await call('POST', '/oauth/pair', { headers: { authorization: 'Bearer nope' } })).status, 401);
  const paired = await call('POST', '/oauth/pair', { headers: { authorization: 'Bearer firebase-id-token' } });
  const { code: pairing, expires_in } = JSON.parse(paired.body);
  assert.match(pairing, /^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/);
  assert.equal(expires_in, 600);

  const ok = await call('POST', '/oauth/authorize', form({ ...params, pairing_code: pairing.toLowerCase().replace('-', ' ') }));
  assert.equal(ok.status, 302);
  const back = new URL(ok.headers.location);
  assert.equal(`${back.origin}${back.pathname}`, 'https://claude.ai/api/mcp/auth_callback');
  assert.equal(back.searchParams.get('state'), 'xyz');
  const code = back.searchParams.get('code')!;
  assert.equal((await call('POST', '/oauth/authorize', form({ ...params, pairing_code: pairing }))).status, 400, 'a code works once');

  const token = (fields: Record<string, string>) => call('POST', '/oauth/token', form(fields));
  const exchange = { grant_type: 'authorization_code', code, client_id: clientId, redirect_uri: params.redirect_uri };
  // A wrong verifier spends the code too.
  assert.equal(JSON.parse((await token({ ...exchange, code_verifier: 'x'.repeat(43) })).body).error, 'invalid_grant');
  const ok2 = await call('POST', '/oauth/authorize', form({ ...params, pairing_code: JSON.parse((await call('POST', '/oauth/pair', { headers: { authorization: 'Bearer firebase-id-token' } })).body).code }));
  const code2 = new URL(ok2.headers.location).searchParams.get('code')!;
  const tokens = JSON.parse((await token({ ...exchange, code: code2, code_verifier: verifier })).body);
  assert.equal(tokens.token_type, 'Bearer');
  assert.equal(tokens.expires_in, 3600);
  assert.equal(JSON.parse((await token({ ...exchange, code: code2, code_verifier: verifier })).body).error, 'invalid_grant', 'used');
  const refreshed = JSON.parse((await token({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token, client_id: clientId })).body);
  assert.ok(refreshed.access_token && refreshed.access_token !== tokens.access_token);
  assert.equal(JSON.parse((await token({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token })).body).error, 'invalid_grant', 'rotated');
  for (const k of store.docs.keys()) assert.ok(!k.includes(refreshed.access_token), 'only hashes are stored');

  // MCP.
  const auth = { authorization: `Bearer ${refreshed.access_token}`, 'content-type': 'application/json' };
  let id = 0;
  const rpc = async (method: string, params?: unknown) => {
    const r = await call('POST', '/mcp', { headers: auth, body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) });
    assert.equal(r.status, 200);
    return JSON.parse(r.body);
  };
  const init = await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } });
  assert.equal(init.result.protocolVersion, '2025-06-18');
  assert.deepEqual(init.result.capabilities, { tools: { listChanged: false } });
  assert.equal((await rpc('initialize', { protocolVersion: '1999-01-01' })).result.protocolVersion, '2025-06-18');
  assert.equal((await call('POST', '/mcp', { headers: auth, body: JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) })).status, 202);
  const names = (await rpc('tools/list')).result.tools.map((t: { name: string }) => t.name);
  assert.deepEqual(names, [
    'search_exercises',
    'list_routines',
    'get_routine',
    'create_routine',
    'update_routine',
    'list_programs',
    'rename_program',
    'move_routine',
    'delete_routine',
    'list_deleted_routines',
    'restore_routine',
    'list_recent_workouts',
  ]);
  const listedTools = (await rpc('tools/list')).result.tools as Data[];
  const del = listedTools.find((t) => t.name === 'delete_routine')!;
  assert.equal((del.annotations as Data).destructiveHint, true);
  assert.match(String(del.description), /confirm/);
  assert.equal((await rpc('nope')).error.code, -32601);
  assert.equal((await call('GET', '/mcp', { headers: auth })).status, 405);

  const tool = async (name: string, args: unknown) => (await rpc('tools/call', { name, arguments: args })).result;
  const found = await tool('search_exercises', { query: 'lat pulldown', limit: 3 });
  assert.equal(found.structuredContent.exercises[0].id, 'seed-lat-pulldown');
  const made = await tool('create_routine', {
    name: 'Pull',
    exercises: [{ exercise_id: 'seed-lat-pulldown', sets: 3, reps: 8, reps_max: 12 }, { exercise_id: 'seed-seated-cable-row', sets: 3, reps: 10 }],
  });
  assert.equal(made.isError, undefined);
  const routineId = made.structuredContent.id;
  const listed = await tool('list_routines', {});
  assert.deepEqual(listed.structuredContent.routines.map((r: Data) => [r.id, r.name, r.exercises]), [[routineId, 'Pull', 2]]);
  const got = await tool('get_routine', { id: routineId });
  assert.deepEqual(got.structuredContent.exercises[0], { exercise_id: 'seed-lat-pulldown', name: 'Lat Pulldown', sets: 3, reps: 8, reps_max: 12, rest_seconds: 90 });
  const unconfirmed = await tool('delete_routine', { id: routineId });
  assert.equal(unconfirmed.isError, true);
  assert.match(unconfirmed.content[0].text, /Nothing was deleted/);
  assert.equal(store.docs.get(`users/u1/routines/${routineId}`)!.deleted, false);
  const refused = await tool('create_routine', { name: 'X', exercises: [] });
  assert.equal(refused.isError, true);
  assert.match(refused.content[0].text, /at least one exercise/);

  // A finished workout with its sets, as the phone synced it.
  store.docs.set('users/u1/sessions/s1', { date: t0 - day, finishedAt: t0 - day + 3600_000, durationSeconds: 3600, name: 'Legs', deleted: false, updatedAt: 1, deviceId: 'phone-a' });
  store.docs.set('users/u1/sessions/s2', { date: t0, deleted: false, updatedAt: 1, deviceId: 'phone-a' }); // in progress
  store.docs.set('users/u1/sets/a', { sessionId: 's1', exerciseId: 'seed-back-squat', reps: 5, weightKg: 100, rpe: 8, setNumber: 1, loggedAt: 1, deleted: false });
  store.docs.set('users/u1/sets/b', { sessionId: 's1', exerciseId: 'seed-back-squat', reps: 5, weightKg: 102.5, setNumber: 2, loggedAt: 2, deleted: false });
  // Logged in lb (110 lb), stored in kg: shown to two decimals.
  store.docs.set('users/u1/sets/c', { sessionId: 's1', exerciseId: 'seed-back-squat', reps: 12, weightKg: 49.8951607011039, setNumber: 3, loggedAt: 3, deleted: false });
  store.docs.set('users/u1/sets/d', { sessionId: 's1', exerciseId: 'seed-back-squat', reps: 15, weightKg: null, setNumber: 4, loggedAt: 4, deleted: false });
  const recent = await tool('list_recent_workouts', {});
  assert.deepEqual(recent.structuredContent.workouts, [
    { date: '2026-10-11', name: 'Legs', duration_minutes: 60, exercises: [{ name: 'Back Squat', sets: ['100 kg × 5 @8', '102.5 kg × 5', '49.9 kg × 12', 'bodyweight × 15'] }] },
  ]);

  // Account deleted: every grant goes.
  assert.ok((await revokeAll(store, 'u1')) >= 1);
  assert.equal((await call('POST', '/mcp', { headers: auth, body: '{}' })).status, 401);
});

test('the app gets no code while backup is off', async () => {
  const { call } = server(false);
  const r = await call('POST', '/oauth/pair', { headers: { authorization: 'Bearer firebase-id-token' } });
  assert.equal(r.status, 403);
  assert.equal(JSON.parse(r.body).error, 'backup_off');
});
