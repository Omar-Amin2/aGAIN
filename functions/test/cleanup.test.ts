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
