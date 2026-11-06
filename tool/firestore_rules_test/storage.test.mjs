// Security-rule tests for storage.rules: progress-photo backup's images
// (Pro, opt-in) at users/{uid}/photos/{photoId}.
//
// Run from the repo root with rules.test.mjs (needs Java 21+ for the
// emulators):
//   npm --prefix tool/firestore_rules_test install
//   npm --prefix tool/firestore_rules_test run test:emulator
//
// The `demo-` project id keeps the emulator from touching real resources.

import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { doc, setDoc, setLogLevel } from 'firebase/firestore';
import { deleteObject, getBytes, listAll, ref, uploadBytes } from 'firebase/storage';

setLogLevel('silent');

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-workout-tracker',
    storage: {
      rules: readFileSync(new URL('../../storage.rules', import.meta.url), 'utf8'),
    },
    // The avatar rules read coachLinks through firestore.get.
    firestore: {
      rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8'),
    },
  });
});

after(async () => {
  await env?.cleanup();
});

beforeEach(async () => {
  await env.clearStorage();
  await env.clearFirestore();
});

const alice = () => env.authenticatedContext('alice').storage();
const bob = () => env.authenticatedContext('bob').storage();
const guest = () => env.unauthenticatedContext().storage();

const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
const asJpeg = { contentType: 'image/jpeg' };

/** Stores an image with the rules off (existing server state). */
async function seed(path, bytes = jpeg) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await uploadBytes(ref(ctx.storage(), path), bytes, asJpeg);
  });
}

describe('progress photos', () => {
  test('the owner uploads, reads, lists and deletes their own', async () => {
    const s = alice();
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/photos/p-1'), jpeg, asJpeg));
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/photos/p-1'), jpeg, { contentType: 'image/heic' }));
    await assertSucceeds(getBytes(ref(s, 'users/alice/photos/p-1')));
    const listed = await assertSucceeds(listAll(ref(s, 'users/alice/photos')));
    if (listed.items.length !== 1) throw new Error(`listed ${listed.items.length}`);
    await assertSucceeds(deleteObject(ref(s, 'users/alice/photos/p-1')));
  });

  test("nobody else reaches them: another user, or no one signed in", async () => {
    await seed('users/alice/photos/p1');
    for (const s of [bob(), guest()]) {
      await assertFails(getBytes(ref(s, 'users/alice/photos/p1')));
      await assertFails(listAll(ref(s, 'users/alice/photos')));
      await assertFails(uploadBytes(ref(s, 'users/alice/photos/p2'), jpeg, asJpeg));
      await assertFails(deleteObject(ref(s, 'users/alice/photos/p1')));
    }
  });

  test('images only, under 10 MB, not empty, with a plain id', async () => {
    const s = alice();
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/p1'), jpeg, { contentType: 'text/plain' }));
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/p1'), jpeg, { contentType: 'image/svg+xml' }));
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/p1'), new Uint8Array(0), asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/p1'), new Uint8Array(10 * 1024 * 1024), asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/a.b'), jpeg, asJpeg));
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/photos/p1'), new Uint8Array(10 * 1024 * 1024 - 1), asJpeg));
  });

  test('nothing else in the bucket is open, even to its owner', async () => {
    const s = alice();
    await assertFails(uploadBytes(ref(s, 'users/alice/other/x'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/photos/p1/deeper'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(s, 'public/x'), jpeg, asJpeg));
    await assertFails(listAll(ref(s, 'users')));
  });
});

describe('profile photos', () => {
  test('the owner uploads, reads, lists and deletes their own', async () => {
    const s = alice();
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), jpeg, asJpeg));
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/avatar/1700000000000.jpg'), jpeg, asJpeg));
    await assertSucceeds(getBytes(ref(s, 'users/alice/avatar/1.jpg')));
    const listed = await assertSucceeds(listAll(ref(s, 'users/alice/avatar')));
    if (listed.items.length !== 2) throw new Error(`listed ${listed.items.length}`);
    await assertSucceeds(deleteObject(ref(s, 'users/alice/avatar/1.jpg')));
  });

  test('nobody else reaches them: another user, or no one signed in', async () => {
    await seed('users/alice/avatar/1.jpg');
    for (const s of [bob(), guest()]) {
      await assertFails(getBytes(ref(s, 'users/alice/avatar/1.jpg')));
      await assertFails(listAll(ref(s, 'users/alice/avatar')));
      await assertFails(uploadBytes(ref(s, 'users/alice/avatar/2.jpg'), jpeg, asJpeg));
      await assertFails(deleteObject(ref(s, 'users/alice/avatar/1.jpg')));
    }
  });

  test('a numbered .jpg, image/jpeg only, under 1 MB, not empty', async () => {
    const s = alice();
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1.png'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/a.jpg'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/12345678901234.jpg'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), jpeg, { contentType: 'image/png' }));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), jpeg, { contentType: 'text/plain' }));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), new Uint8Array(0), asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), new Uint8Array(1024 * 1024), asJpeg));
    await assertSucceeds(uploadBytes(ref(s, 'users/alice/avatar/1.jpg'), new Uint8Array(1024 * 1024 - 1), asJpeg));
    await assertFails(uploadBytes(ref(s, 'users/alice/avatar/1/deeper.jpg'), jpeg, asJpeg));
  });
});

describe('profile photos and links', () => {
  const carol = () => env.authenticatedContext('carol').storage();

  /** bob coaches alice. */
  async function seedLink(status) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'coachLinks/bob_alice'), {
        coachUid: 'bob', clientUid: 'alice', status, scopes: { body: false },
      });
    });
  }

  test('the other side of an active link reads the photo, either way round', async () => {
    await seed('users/alice/avatar/1.jpg');
    await seed('users/bob/avatar/1.jpg');
    await seedLink('active');
    await assertSucceeds(getBytes(ref(bob(), 'users/alice/avatar/1.jpg')));
    await assertSucceeds(getBytes(ref(alice(), 'users/bob/avatar/1.jpg')));
    await assertFails(getBytes(ref(carol(), 'users/alice/avatar/1.jpg')));
    await assertFails(getBytes(ref(guest(), 'users/alice/avatar/1.jpg')));
  });

  test("a linked account reads only: it can't upload, replace or delete", async () => {
    await seed('users/alice/avatar/1.jpg');
    await seedLink('active');
    await assertFails(uploadBytes(ref(bob(), 'users/alice/avatar/2.jpg'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(bob(), 'users/alice/avatar/1.jpg'), jpeg, asJpeg));
    await assertFails(deleteObject(ref(bob(), 'users/alice/avatar/1.jpg')));
  });

  test('not after the link ends, and not without one', async () => {
    await seed('users/alice/avatar/1.jpg');
    await assertFails(getBytes(ref(bob(), 'users/alice/avatar/1.jpg')));
    await seedLink('ended');
    await assertFails(getBytes(ref(bob(), 'users/alice/avatar/1.jpg')));
    await assertFails(getBytes(ref(alice(), 'users/bob/avatar/1.jpg')));
  });

  test('progress photos stay owner-only for a linked coach', async () => {
    await seed('users/alice/photos/p1');
    await seedLink('active');
    await assertFails(getBytes(ref(bob(), 'users/alice/photos/p1')));
    await assertFails(listAll(ref(bob(), 'users/alice/photos')));
  });
});

describe('shared progress photos', () => {
  const carol = () => env.authenticatedContext('carol').storage();

  /** bob coaches alice; her record p1 is shared with [sharedWithLink]. */
  async function seedShare(status, sharedWithLink, id = 'p1') {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'coachLinks/bob_alice'), {
        coachUid: 'bob', clientUid: 'alice', status, scopes: { body: false },
      });
      await setDoc(doc(ctx.firestore(), `users/alice/photos/${id}`), {
        sharedWithLink, updatedAt: 1, deviceId: 'a', deleted: false,
      });
    });
    await seed(`users/alice/photos/${id}`);
  }

  test("the coach reads a shared photo's image", async () => {
    await seedShare('active', 'bob_alice');
    await assertSucceeds(getBytes(ref(bob(), 'users/alice/photos/p1')));
    await assertSucceeds(getBytes(ref(alice(), 'users/alice/photos/p1')));
  });

  test('not shared -> refused (never shared, or since unshared)', async () => {
    await seedShare('active', null);
    await assertFails(getBytes(ref(bob(), 'users/alice/photos/p1')));
    await seed('users/alice/photos/p2');
    await assertFails(getBytes(ref(bob(), 'users/alice/photos/p2')));
    await seedShare('active', 'erin_alice', 'p3');
    await assertFails(getBytes(ref(bob(), 'users/alice/photos/p3')));
  });

  test('link ended -> refused', async () => {
    await seedShare('ended', 'bob_alice');
    await assertFails(getBytes(ref(bob(), 'users/alice/photos/p1')));
  });

  test('a stranger -> refused, and the owner-only list stays closed to the coach', async () => {
    await seedShare('active', 'bob_alice');
    await assertFails(getBytes(ref(carol(), 'users/alice/photos/p1')));
    await assertFails(getBytes(ref(guest(), 'users/alice/photos/p1')));
    await assertFails(listAll(ref(bob(), 'users/alice/photos')));
  });

  test("the coach can't write it", async () => {
    await seedShare('active', 'bob_alice');
    await assertFails(uploadBytes(ref(bob(), 'users/alice/photos/p1'), jpeg, asJpeg));
    await assertFails(uploadBytes(ref(bob(), 'users/alice/photos/p9'), jpeg, asJpeg));
    await assertFails(deleteObject(ref(bob(), 'users/alice/photos/p1')));
  });
});
