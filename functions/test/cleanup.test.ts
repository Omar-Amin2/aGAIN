import { test } from 'node:test';
import assert from 'node:assert/strict';

import { cleanUpUser, userRoot } from '../src/cleanup.ts';

test('deletes users/{uid} and nothing else', async () => {
  const deleted: string[] = [];
  const lines: string[] = [];
  const path = await cleanUpUser('u1', { recursiveDelete: async (p) => { deleted.push(p); } }, (l) => lines.push(l));
  assert.equal(path, 'users/u1');
  assert.deepEqual(deleted, ['users/u1']);
  assert.match(lines[0], /users\/u1/);
});

test("deletes the account's progress photos too, under users/{uid}/ only", async () => {
  const calls: string[] = [];
  await cleanUpUser('u1', {
    recursiveDelete: async (p) => { calls.push(`docs ${p}`); },
    deleteFiles: async (prefix) => { calls.push(`files ${prefix}`); },
  }, () => {});
  assert.deepEqual(calls, ['docs users/u1', 'files users/u1/']);
});

test('a failed file delete is reported after the documents went', async () => {
  const deleted: string[] = [];
  await assert.rejects(
    cleanUpUser('u1', {
      recursiveDelete: async (p) => { deleted.push(p); },
      deleteFiles: async () => { throw new Error('storage unavailable'); },
    }, () => {}),
    /storage unavailable/,
  );
  assert.deepEqual(deleted, ['users/u1']);
});

test("revokes the AI apps' access after the deletes, and even when one fails", async () => {
  const calls: string[] = [];
  await cleanUpUser('u1', {
    recursiveDelete: async (p) => { calls.push(`docs ${p}`); },
    deleteFiles: async (prefix) => { calls.push(`files ${prefix}`); },
    revokeAccess: async (uid) => { calls.push(`revoke ${uid}`); },
  }, () => {});
  assert.deepEqual(calls, ['docs users/u1', 'files users/u1/', 'revoke u1']);

  for (const failing of ['docs', 'files']) {
    const revoked: string[] = [];
    await assert.rejects(
      cleanUpUser('u1', {
        recursiveDelete: async () => { if (failing === 'docs') throw new Error('firestore unavailable'); },
        deleteFiles: async () => { throw new Error('storage unavailable'); },
        revokeAccess: async (uid) => { revoked.push(uid); },
      }, () => {}),
      failing === 'docs' ? /firestore unavailable/ : /storage unavailable/,
      'the failure is still reported',
    );
    assert.deepEqual(revoked, ['u1'], failing);
  }
});

test('refuses anything that is not one document id', () => {
  for (const bad of ['', 'a/b', '.', '..', '__name__', 'x'.repeat(129)]) {
    assert.throws(() => userRoot(bad), /Not a user id/, bad);
  }
  assert.equal(userRoot('Zx9-AbC_123'), 'users/Zx9-AbC_123');
});

test('a second run deletes the same path again: nothing left to remove is fine', async () => {
  const deleted: string[] = [];
  const deleter = { recursiveDelete: async (p: string) => { deleted.push(p); } };
  await cleanUpUser('u1', deleter, () => {});
  await cleanUpUser('u1', deleter, () => {});
  assert.deepEqual(deleted, ['users/u1', 'users/u1']);
});

test('a failed delete is reported, not swallowed (the trigger retries)', async () => {
  await assert.rejects(
    cleanUpUser('u1', { recursiveDelete: async () => { throw new Error('unavailable'); } }, () => {}),
    /unavailable/,
  );
});

// ---- coach data on account deletion (Task 7) ----

import { MemoryStore } from '../src/mcp/store.ts';
import { cleanUpCoachData } from '../src/coach/links.ts';
import { cleanUpFormCheckUsage } from '../src/form/check.ts';

function coachWorld() {
  const store = new MemoryStore(() => 1000);
  const active = (coachUid: string, clientUid: string) => ({ coachUid, clientUid, status: 'active', scopes: { body: true }, endedAt: null });
  store.docs.set('profiles/coach1', { name: 'Sara' });
  store.docs.set('profiles/client1', { name: 'Ali' });
  store.docs.set('coach_invites/a', { coachUid: 'coach1', createdAt: 0, expiresAt: 5 });
  store.docs.set('coach_invites/b', { coachUid: 'coach1', createdAt: 0, expiresAt: 5, usedAt: 2 });
  store.docs.set('coach_invites/c', { coachUid: 'coach2', createdAt: 0, expiresAt: 5 });
  store.docs.set('coaches/coach1/templates/t1', { name: 'PPL' });
  store.docs.set('coaches/coach2/templates/t2', { name: 'Other' });
  store.docs.set('coachLinks/coach1_client1', active('coach1', 'client1'));
  store.docs.set('coachLinks/coach1_client3', active('coach1', 'client3'));
  store.docs.set('coachLinks/coach2_client1', { ...active('coach2', 'client1'), status: 'ended', endedAt: { millis: 9 } });
  store.docs.set('coachLinks/coach2_client4', active('coach2', 'client4'));
  return store;
}

test('deleting a coach ends links and deletes invites and profile', async () => {
  const store = coachWorld();
  const calls: string[] = [];
  await cleanUpUser('coach1', {
    recursiveDelete: async (p) => { calls.push(p); },
    cleanUpCoachData: (uid) => cleanUpCoachData(store, uid),
  }, () => {});
  assert.equal(store.docs.has('profiles/coach1'), false);
  assert.equal(store.docs.has('coaches/coach1/templates/t1'), false);
  assert.equal(store.docs.has('coaches/coach2/templates/t2'), true);
  assert.equal(store.docs.has('coach_invites/a'), false);
  assert.equal(store.docs.has('coach_invites/b'), false);
  assert.equal(store.docs.has('coach_invites/c'), true);
  for (const id of ['coach1_client1', 'coach1_client3']) {
    const d = store.docs.get(`coachLinks/${id}`)!;
    assert.equal(d.status, 'ended', id);
    assert.deepEqual(d.endedAt, { millis: 1000 }, id);
  }
  assert.equal(store.docs.get('coachLinks/coach2_client4')!.status, 'active');
  assert.equal(store.docs.has('profiles/client1'), true);
});

test("deleting a coach deletes their import usage (coaches/{uid}), and only theirs", async () => {
  const store = coachWorld();
  store.docs.set('coaches/coach1', { usage: { imports: 3, month: '2026-11' } });
  store.docs.set('coaches/coach2', { usage: { imports: 5, month: '2026-11' } });
  await cleanUpCoachData(store, 'coach1');
  assert.equal(store.docs.has('coaches/coach1'), false);
  assert.equal(store.docs.has('coaches/coach2'), true);
});

test("the profile goes before the links end, so the 'ended' push can't name the deleted person", async () => {
  const store = coachWorld();
  const order: string[] = [];
  const set = store.set.bind(store);
  const del = store.delete.bind(store);
  store.set = async (path, data, fields) => { order.push(`set ${path}`); return set(path, data, fields); };
  store.delete = async (path) => { order.push(`delete ${path}`); return del(path); };
  await cleanUpCoachData(store, 'client1');
  const profile = order.indexOf('delete profiles/client1');
  const ended = order.findIndex((o) => o.startsWith('set coachLinks/'));
  assert.ok(profile >= 0 && ended >= 0);
  assert.ok(profile < ended, order.join(', '));
});

test("deleting a client or a coach removes their links' coach_pushes", async () => {
  const store = coachWorld();
  store.docs.set('coach_pushes/p1', { linkId: 'coach1_client1', at: { millis: 1 } });
  store.docs.set('coach_pushes/p2', { linkId: 'coach2_client1', at: { millis: 1 } });
  store.docs.set('coach_pushes/p3', { linkId: 'coach1_client3', at: { millis: 1 } });
  store.docs.set('coach_pushes/p4', { linkId: 'coach2_client4', at: { millis: 1 } });
  await cleanUpCoachData(store, 'client1');
  assert.deepEqual([...store.docs.keys()].filter((k) => k.startsWith('coach_pushes/')).sort(), ['coach_pushes/p3', 'coach_pushes/p4']);
  await cleanUpCoachData(store, 'coach1');
  assert.deepEqual([...store.docs.keys()].filter((k) => k.startsWith('coach_pushes/')), ['coach_pushes/p4']);
});

test('deleting a coach ends links with endedBy = the coach', async () => {
  const store = coachWorld();
  await cleanUpCoachData(store, 'coach1');
  for (const id of ['coach1_client1', 'coach1_client3']) assert.equal(store.docs.get(`coachLinks/${id}`)!.endedBy, 'coach1', id);
  assert.equal(store.docs.get('coachLinks/coach2_client1')!.endedBy, undefined);
});

test('deleting a client ends its link and keeps ended ones as they were', async () => {
  const store = coachWorld();
  await cleanUpUser('client1', {
    recursiveDelete: async () => {},
    cleanUpCoachData: (uid) => cleanUpCoachData(store, uid),
  }, () => {});
  assert.equal(store.docs.get('coachLinks/coach1_client1')!.status, 'ended');
  assert.deepEqual(store.docs.get('coachLinks/coach2_client1')!.endedAt, { millis: 9 });
  assert.equal(store.docs.get('coachLinks/coach1_client3')!.status, 'active');
  assert.equal(store.docs.has('profiles/client1'), false);
  assert.equal(store.docs.has('coach_invites/a'), true);
});

test('coach data goes even when a delete above failed', async () => {
  const store = coachWorld();
  await assert.rejects(
    cleanUpUser('coach1', {
      recursiveDelete: async () => { throw new Error('firestore unavailable'); },
      cleanUpCoachData: (uid) => cleanUpCoachData(store, uid),
    }, () => {}),
    /firestore unavailable/,
  );
  assert.equal(store.docs.has('profiles/coach1'), false);
});

test('deleting a user deletes their form_check_usage doc and nothing else', async () => {
  const store = new MemoryStore(() => 1000);
  store.docs.set('form_check_usage/u1', { day: '2026-12-09', dayCount: 2, month: '2026-12', monthCount: 5 });
  store.docs.set('form_check_usage/u2', { day: '2026-12-09', dayCount: 1, month: '2026-12', monthCount: 1 });
  await cleanUpUser('u1', {
    recursiveDelete: async () => {},
    cleanUpFormCheckUsage: (uid) => cleanUpFormCheckUsage(store, uid),
  }, () => {});
  assert.equal(store.docs.has('form_check_usage/u1'), false);
  assert.equal(store.docs.has('form_check_usage/u2'), true);
});
