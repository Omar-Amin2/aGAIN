// Security-rule tests for firestore.rules (money.md §3.12, last bullet).
//
// Run from the repo root (needs Java 21+ for the emulator):
//   npm --prefix tool/firestore_rules_test install
//   npm --prefix tool/firestore_rules_test run test:emulator
//
// The `demo-` project id keeps the emulator from touching real resources.

import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  Timestamp,
  collection,
  deleteDoc,
  deleteField,
  doc,
  documentId,
  getDoc,
  getDocs,
  limit,
  orderBy,
  query,
  serverTimestamp,
  setDoc,
  setLogLevel,
  startAfter,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const DAY_MS = 24 * 60 * 60 * 1000;

// Every expected denial is otherwise logged as a warning.
setLogLevel('silent');

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-workout-tracker',
    firestore: {
      rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8'),
    },
  });
});

after(async () => {
  await env?.cleanup();
});

// The emulator can answer "client is offline" to the first read after start-up.
before(async () => {
  for (let i = 0; ; i++) {
    try {
      await env.withSecurityRulesDisabled((ctx) => getDoc(doc(ctx.firestore(), 'warmup/x')));
      return;
    } catch (e) {
      if (i >= 20) throw e;
      await new Promise((r) => setTimeout(r, 250));
    }
  }
});

beforeEach(async () => {
  await env.clearFirestore();
});

const alice = () => env.authenticatedContext('alice').firestore();
const bob = () => env.authenticatedContext('bob').firestore();
const guest = () => env.unauthenticatedContext().firestore();

/** A synced document as the sync engine writes it. */
function synced(fields = {}, { updatedAt = Date.now(), deleted = false } = {}) {
  return {
    ...fields,
    updatedAt,
    serverUpdatedAt: serverTimestamp(),
    deviceId: 'device-a',
    deleted,
  };
}

const aSet = (overrides = {}) =>
  synced({ sessionId: 's1', exerciseId: 'seed-bench', reps: 5, weightKg: 100, setNumber: 1 }, overrides);

/** Writes [data] at [path] with the rules off (existing server state). */
async function seed(path, data) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), path), data);
  });
}

describe('deny by default', () => {
  test('a signed-out client reaches nothing', async () => {
    await assertFails(getDoc(doc(guest(), 'users/alice')));
    await assertFails(setDoc(doc(guest(), 'users/alice'), { displayName: 'A' }));
    await assertFails(getDoc(doc(guest(), 'users/alice/sets/x')));
    await assertFails(setDoc(doc(guest(), 'users/alice/sets/x'), aSet()));
  });

  test('paths outside users/{uid} are closed even when signed in', async () => {
    await assertFails(getDoc(doc(alice(), 'config/app')));
    await assertFails(setDoc(doc(alice(), 'config/app'), { a: 1 }));
    await assertFails(getDocs(collection(alice(), 'users')));
  });

  test("another user's tree is closed", async () => {
    await seed('users/bob', { displayName: 'Bob' });
    await seed('users/bob/sets/x', { updatedAt: 1, deviceId: 'b', deleted: false });
    await assertFails(getDoc(doc(alice(), 'users/bob')));
    await assertFails(setDoc(doc(alice(), 'users/bob'), { displayName: 'Mallory' }));
    await assertFails(deleteDoc(doc(alice(), 'users/bob')));
    await assertFails(getDoc(doc(alice(), 'users/bob/sets/x')));
    await assertFails(getDocs(collection(alice(), 'users/bob/sets')));
    await assertFails(setDoc(doc(alice(), 'users/bob/sets/y'), aSet()));
    await assertFails(deleteDoc(doc(alice(), 'users/bob/sets/x')));
  });

  test('unknown collections and deeper paths are closed', async () => {
    await assertFails(setDoc(doc(alice(), 'users/alice/secrets/x'), aSet()));
    await assertFails(getDoc(doc(alice(), 'users/alice/secrets/x')));
    await assertFails(setDoc(doc(alice(), 'users/alice/sets/x/notes/y'), aSet()));
  });
});

describe('users/{uid} head document', () => {
  test('the owner can create, read and delete it', async () => {
    await assertSucceeds(
      setDoc(doc(alice(), 'users/alice'), {
        displayName: 'Alice',
        createdAt: Date.now(),
        consent: { cloudAt: Date.now(), bodyDataAt: null, version: 1 },
      }),
    );
    await assertSucceeds(getDoc(doc(alice(), 'users/alice')));
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice')));
  });

  test('field types and sizes are checked', async () => {
    const ref = doc(alice(), 'users/alice');
    await assertFails(setDoc(ref, { displayName: 'x'.repeat(101) }));
    await assertFails(setDoc(ref, { displayName: 42 }));
    await assertFails(setDoc(ref, { createdAt: '2026-10-06' }));
    await assertFails(setDoc(ref, { consent: { cloudAt: 1, marketing: true } }));
    await assertFails(setDoc(ref, { consent: { cloudAt: 'yes' } }));
    await assertFails(setDoc(ref, { lastWriteDevice: 'd'.repeat(65) }));
    const tooMany = Object.fromEntries(Array.from({ length: 33 }, (_, i) => [`f${i}`, i]));
    await assertFails(setDoc(ref, tooMany));
  });

  test('lastWriteAt is always the server time', async () => {
    const ref = doc(alice(), 'users/alice');
    await assertFails(setDoc(ref, { lastWriteAt: Timestamp.fromMillis(Date.now()) }, { merge: true }));
    await assertSucceeds(
      setDoc(ref, { lastWriteAt: serverTimestamp(), lastWriteDevice: 'device-a' }, { merge: true }),
    );
    await assertFails(updateDoc(ref, { lastWriteAt: Timestamp.fromMillis(Date.now() + DAY_MS) }));
    await assertSucceeds(updateDoc(ref, { lastWriteAt: serverTimestamp() }));
    // Changing other fields leaves the stored lastWriteAt alone, which is fine.
    await assertSucceeds(updateDoc(ref, { displayName: 'Alice' }));
  });

  test('the Pro preview start is set once', async () => {
    const ref = doc(alice(), 'users/alice');
    await assertSucceeds(setDoc(ref, { displayName: 'Alice' }));
    await assertFails(updateDoc(ref, { proPreviewStartedAt: 'now' }));
    await assertSucceeds(updateDoc(ref, { proPreviewStartedAt: 1000 }));
    await assertFails(updateDoc(ref, { proPreviewStartedAt: 2000 }));
    await assertFails(updateDoc(ref, { proPreviewStartedAt: deleteField() }));
    await assertFails(setDoc(ref, { displayName: 'Alice' }));
    await assertSucceeds(updateDoc(ref, { displayName: 'Alice B' }));
  });

  test("the app's preview record merges into a missing or existing head, once", async () => {
    // FirestorePreviewLedger.recordStart: set({proPreviewStartedAt}, merge).
    const ref = doc(alice(), 'users/alice');
    await assertSucceeds(setDoc(ref, { proPreviewStartedAt: 1000 }, { merge: true }));
    await assertSucceeds(setDoc(ref, { proPreviewStartedAt: 1000 }, { merge: true }));
    await assertFails(setDoc(ref, { proPreviewStartedAt: 2000 }, { merge: true }));
    await assertFails(setDoc(doc(bob(), 'users/alice'), { proPreviewStartedAt: 1 }, { merge: true }));

    await seed('users/carol', { displayName: 'Carol', createdAt: 1 });
    const carol = doc(env.authenticatedContext('carol').firestore(), 'users/carol');
    await assertSucceeds(setDoc(carol, { proPreviewStartedAt: 5000 }, { merge: true }));
    const snap = await getDoc(carol);
    if (snap.data().displayName !== 'Carol') throw new Error('merge dropped a field');
  });
});

describe('coach_access/{uid}', () => {
  test('owner can read own', async () => {
    await seed('coach_access/alice', { addedAt: 1 });
    await assertSucceeds(getDoc(doc(alice(), 'coach_access/alice')));
    // An account that isn't listed reads a missing document, which is allowed.
    await assertSucceeds(getDoc(doc(bob(), 'coach_access/bob')));
  });

  test("cannot read another's", async () => {
    await seed('coach_access/bob', { addedAt: 1 });
    await assertFails(getDoc(doc(alice(), 'coach_access/bob')));
    await assertFails(getDoc(doc(guest(), 'coach_access/bob')));
    await assertFails(getDocs(collection(alice(), 'coach_access')));
  });

  test('cannot write own', async () => {
    await assertFails(setDoc(doc(alice(), 'coach_access/alice'), { addedAt: 1 }));
    await seed('coach_access/alice', { addedAt: 1 });
    await assertFails(updateDoc(doc(alice(), 'coach_access/alice'), { addedAt: 2 }));
    await assertFails(deleteDoc(doc(alice(), 'coach_access/alice')));
  });
});

describe('synced entities', () => {
  test('the owner can write every synced collection', async () => {
    for (const col of ['routines', 'sessions', 'sets', 'exercises', 'goals', 'programs', 'measurements', 'meta', 'photos']) {
      await assertSucceeds(setDoc(doc(alice(), `users/alice/${col}/id1`), synced({ name: col })));
      await assertSucceeds(getDoc(doc(alice(), `users/alice/${col}/id1`)));
    }
  });

  test('a cursor query on its own collection is allowed', async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/sets/a'), aSet()));
    const q = query(
      collection(alice(), 'users/alice/sets'),
      where('serverUpdatedAt', '>', Timestamp.fromMillis(0)),
      orderBy('serverUpdatedAt'),
    );
    const snap = await assertSucceeds(getDocs(q));
    if (snap.size !== 1) throw new Error(`expected 1 doc, got ${snap.size}`);
  });

  test('bookkeeping fields are required and typed', async () => {
    const ref = doc(alice(), 'users/alice/sets/a');
    const { serverUpdatedAt, ...noServerTime } = aSet();
    await assertFails(setDoc(ref, noServerTime));
    await assertFails(setDoc(ref, { ...aSet(), serverUpdatedAt: Timestamp.fromMillis(Date.now()) }));
    await assertFails(setDoc(ref, { ...aSet(), updatedAt: String(Date.now()) }));
    await assertFails(setDoc(ref, { ...aSet(), updatedAt: -1 }));
    await assertFails(setDoc(ref, { ...aSet(), deviceId: '' }));
    await assertFails(setDoc(ref, { ...aSet(), deviceId: 'd'.repeat(65) }));
    await assertFails(setDoc(ref, { ...aSet(), deleted: 'no' }));
    const { deleted, ...noDeleted } = aSet();
    await assertFails(setDoc(ref, noDeleted));
    await assertSucceeds(setDoc(ref, aSet()));
  });

  test('ids and field counts are capped', async () => {
    await assertFails(setDoc(doc(alice(), `users/alice/sets/${'x'.repeat(129)}`), aSet()));
    await assertSucceeds(setDoc(doc(alice(), `users/alice/sets/${'x'.repeat(128)}`), aSet()));
    const wide = Object.fromEntries(Array.from({ length: 61 }, (_, i) => [`f${i}`, i]));
    await assertFails(setDoc(doc(alice(), 'users/alice/sets/wide'), synced(wide)));
  });

  test('a clock more than a day ahead is rejected', async () => {
    const ref = doc(alice(), 'users/alice/sets/a');
    await assertFails(setDoc(ref, aSet({ updatedAt: Date.now() + 2 * DAY_MS })));
    await assertSucceeds(setDoc(ref, aSet({ updatedAt: Date.now() + DAY_MS / 2 })));
  });

  test('an older write never replaces a newer one', async () => {
    const ref = doc(alice(), 'users/alice/sets/a');
    await assertSucceeds(setDoc(ref, aSet({ updatedAt: 2000 })));
    await assertFails(setDoc(ref, aSet({ updatedAt: 1999 })));
    // A retried push with the same clock value is harmless.
    await assertSucceeds(setDoc(ref, aSet({ updatedAt: 2000 })));
    await assertSucceeds(setDoc(ref, aSet({ updatedAt: 2001 })));
  });

  test('tombstones carry no data and are final', async () => {
    const ref = doc(alice(), 'users/alice/sets/a');
    await assertSucceeds(setDoc(ref, aSet({ updatedAt: 1000 })));
    // A tombstone may not keep the deleted row's data.
    await assertFails(setDoc(ref, aSet({ updatedAt: 2000, deleted: true })));
    await assertSucceeds(setDoc(ref, synced({}, { updatedAt: 2000, deleted: true })));
    // Not even a newer write brings it back.
    await assertFails(setDoc(ref, aSet({ updatedAt: 3000 })));
    await assertSucceeds(setDoc(ref, synced({}, { updatedAt: 3000, deleted: true })));
    // A tombstone for something never pushed is fine too.
    await assertSucceeds(
      setDoc(doc(alice(), 'users/alice/sessions/gone'), synced({}, { deleted: true })),
    );
  });

  test('the owner can hard-delete for account deletion', async () => {
    await seed('users/alice/sets/a', { updatedAt: 1, deviceId: 'a', deleted: false });
    await seed('users/alice/legacy/x', { anything: true });
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/sets/a')));
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/legacy/x')));
  });

  test("bob can't read alice's synced data", async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/sets/a'), aSet()));
    await assertFails(getDoc(doc(bob(), 'users/alice/sets/a')));
  });
});

// The exact shapes lib/services/cloud/firestore_sync_remote.dart writes
// (FirestoreSyncFormat): a live document with mergeFields, a tombstone that
// replaces the document, and the head merged in the same batch.
describe('sync engine writes', () => {
  const consent = { cloudAt: 1790000000000, bodyDataAt: null, version: 1 };

  /** A live write as the engine sends it: every field listed in mergeFields. */
  function engineSet(batch, ref, fields, updatedAt, deviceId = 'install-a') {
    const data = { ...fields, updatedAt, serverUpdatedAt: serverTimestamp(), deviceId, deleted: false };
    batch.set(ref, data, { mergeFields: Object.keys(data) });
  }

  function engineTombstone(batch, ref, updatedAt, deviceId = 'install-a') {
    batch.set(ref, { updatedAt, serverUpdatedAt: serverTimestamp(), deviceId, deleted: true });
  }

  function engineHead(batch, db, deviceId = 'install-a') {
    batch.set(
      doc(db, 'users/alice'),
      { lastWriteAt: serverTimestamp(), lastWriteDevice: deviceId, consent },
      { merge: true },
    );
  }

  test('a push batch (documents, health and head) is accepted', async () => {
    const db = alice();
    const batch = writeBatch(db);
    engineSet(batch, doc(db, 'users/alice/sessions/s1'), { date: 1, durationSeconds: 0, routineId: null, finishedAt: null, writerDeviceId: 'install-a' }, 1000);
    engineSet(batch, doc(db, 'users/alice/sets/e1'), {
      sessionId: 's1', exerciseId: 'seed-bench', exerciseName: 'Bench Press', muscleGroup: 'Chest',
      equipmentType: 'Barbell', reps: 5, weightKg: 100.5, rpe: null, setNumber: 1, loggedAt: 1,
    }, 1001);
    engineSet(batch, doc(db, 'users/alice/routines/r1'), {
      name: 'Push', createdAt: 1,
      items: [{ id: 'i1', exerciseId: 'seed-bench', targetSets: 3, targetReps: 8, targetWeightKg: 60, order: 0, setRestSeconds: [90, null] }],
    }, 1002);
    engineSet(batch, doc(db, 'users/alice/meta/device_install-a'), {
      lastSyncAt: 1, appVersion: '1.0.0', pendingCount: 3, oldestPendingAgeSec: 180, parkedCount: 0,
    }, 1003);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
    const head = (await getDoc(doc(db, 'users/alice'))).data();
    if (head.lastWriteDevice !== 'install-a' || head.consent.version !== 1) throw new Error('head not merged');
  });

  test("a live write keeps fields it doesn't list (a newer app's data)", async () => {
    await seed('users/alice/sets/e1', { reps: 5, futureField: 'kept', updatedAt: 1000, deviceId: 'install-b', deleted: false });
    const db = alice();
    const batch = writeBatch(db);
    engineSet(batch, doc(db, 'users/alice/sets/e1'), { reps: 6, rpe: null }, 2000);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
    const data = (await getDoc(doc(db, 'users/alice/sets/e1'))).data();
    if (data.futureField !== 'kept' || data.reps !== 6) throw new Error(JSON.stringify(data));
  });

  test('a tombstone replaces a live document whole, in a batch with the head', async () => {
    await seed('users/alice/sets/e1', { reps: 5, updatedAt: 1000, deviceId: 'install-b', deleted: false });
    const db = alice();
    const batch = writeBatch(db);
    engineTombstone(batch, doc(db, 'users/alice/sets/e1'), 2000);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
    const keys = Object.keys((await getDoc(doc(db, 'users/alice/sets/e1'))).data()).sort();
    if (keys.join() !== 'deleted,deviceId,serverUpdatedAt,updatedAt') throw new Error(keys.join());
  });

  test('an old tombstone loses to a newer edit; the re-stamped one wins', async () => {
    // A deleted at 1500; B's later edit (2000) reached the server first.
    await seed('users/alice/sets/e1', { reps: 9, updatedAt: 2000, deviceId: 'install-b', deleted: false });
    const db = alice();
    let batch = writeBatch(db);
    engineTombstone(batch, doc(db, 'users/alice/sets/e1'), 1500);
    engineHead(batch, db);
    await assertFails(batch.commit());
    batch = writeBatch(db);
    engineTombstone(batch, doc(db, 'users/alice/sets/e1'), 2001);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
  });

  test('a body measurement (v7) is written, read and erased like the profile', async () => {
    const db = alice();
    const batch = writeBatch(db);
    engineSet(batch, doc(db, 'users/alice/measurements/m1'), {
      measuredAt: 1790000000000, kind: 'weight', value: 81.5, note: null,
    }, 1000);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
    const q = query(
      collection(db, 'users/alice/measurements'),
      where('serverUpdatedAt', '>', Timestamp.fromMillis(0)),
      orderBy('serverUpdatedAt'),
      orderBy(documentId()),
    );
    const snap = await assertSucceeds(getDocs(q));
    if (snap.size !== 1) throw new Error(`expected 1 measurement, got ${snap.size}`);
    await assertFails(getDoc(doc(bob(), 'users/alice/measurements/m1')));
    await assertFails(setDoc(doc(bob(), 'users/alice/measurements/m2'), synced({ kind: 'weight' })));
    // Withdrawing the body-data consent hard-deletes the collection.
    await assertSucceeds(deleteDoc(doc(db, 'users/alice/measurements/m1')));
  });

  test("a progress photo's record (photo backup) is written, deleted for good and erased", async () => {
    const db = alice();
    let batch = writeBatch(db);
    engineSet(batch, doc(db, 'users/alice/photos/p1'), {
      takenAt: 1790000000000, note: null, measurementIds: ['m1'], ext: '.jpg', bytes: 420000,
    }, 1000);
    // The photo switch rides in the agreement, and is typed.
    batch.set(
      doc(db, 'users/alice'),
      { lastWriteAt: serverTimestamp(), lastWriteDevice: 'install-a', consent: { ...consent, photosAt: 1790000000000 } },
      { merge: true },
    );
    await assertSucceeds(batch.commit());
    await assertFails(setDoc(doc(db, 'users/alice'), { consent: { ...consent, photosAt: 'yes' } }, { merge: true }));
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/p1')));
    batch = writeBatch(db);
    engineTombstone(batch, doc(db, 'users/alice/photos/p1'), 2000);
    engineHead(batch, db);
    await assertSucceeds(batch.commit());
    await assertFails(setDoc(doc(db, 'users/alice/photos/p1'), synced({ takenAt: 1 }, { updatedAt: 3000 })));
    // Turning the switch off hard-deletes the records.
    await assertSucceeds(deleteDoc(doc(db, 'users/alice/photos/p1')));
  });

  test('one refused document refuses the whole batch', async () => {
    await seed('users/alice/sets/old', { updatedAt: 5000, deviceId: 'install-b', deleted: false });
    const db = alice();
    const batch = writeBatch(db);
    engineSet(batch, doc(db, 'users/alice/sets/new'), { reps: 1 }, 6000);
    engineSet(batch, doc(db, 'users/alice/sets/old'), { reps: 1 }, 4000);
    engineHead(batch, db);
    await assertFails(batch.commit());
    if ((await getDoc(doc(db, 'users/alice/sets/new'))).exists()) throw new Error('batch was not atomic');
  });

  test('the paged cursor query (serverUpdatedAt, then document id) is allowed', async () => {
    const db = alice();
    const batch = writeBatch(db);
    for (const id of ['a', 'b', 'c']) engineSet(batch, doc(db, `users/alice/sets/${id}`), { reps: 1 }, 1000);
    engineHead(batch, db);
    await batch.commit();
    const base = [
      collection(db, 'users/alice/sets'),
      where('serverUpdatedAt', '>', Timestamp.fromMillis(0)),
      orderBy('serverUpdatedAt'),
      orderBy(documentId()),
      limit(2),
    ];
    const first = await assertSucceeds(getDocs(query(...base)));
    const last = first.docs[first.docs.length - 1];
    const next = await assertSucceeds(getDocs(query(...base, startAfter(last.get('serverUpdatedAt'), last.id))));
    const ids = [...first.docs, ...next.docs].map((d) => d.id).join();
    if (ids !== 'a,b,c') throw new Error(`paged ${ids}`);
  });
});

// The one-phone rule for free backup (lib/services/cloud/backup_phone.dart):
// the backed-up phone named in the head, and the account's list of phones.
describe('the backed-up phone and the list of phones', () => {
  const consent = { cloudAt: 1790000000000, bodyDataAt: null, version: 1 };
  const backup = { backupDevice: 'install-b', backupDeviceName: 'Google Pixel 7', backupMovedAt: 1790000000000 };
  const backupFields = { mergeFields: ['backupDevice', 'backupDeviceName', 'backupMovedAt'] };

  test('an upload names its phone in the head, in the same batch', async () => {
    const db = alice();
    const batch = writeBatch(db);
    const data = { reps: 5, updatedAt: 1000, serverUpdatedAt: serverTimestamp(), deviceId: 'install-b', deleted: false };
    batch.set(doc(db, 'users/alice/sets/e1'), data, { mergeFields: Object.keys(data) });
    batch.set(
      doc(db, 'users/alice'),
      { lastWriteAt: serverTimestamp(), lastWriteDevice: 'install-b', consent, ...backup },
      { mergeFields: ['lastWriteAt', 'lastWriteDevice', 'consent', ...backupFields.mergeFields] },
    );
    await assertSucceeds(batch.commit());
  });

  test('a phone takes the backup on its own; the fields are typed and the rest of the head stays', async () => {
    await seed('users/alice', { displayName: 'Alice', proPreviewStartedAt: 5 });
    const ref = doc(alice(), 'users/alice');
    await assertSucceeds(setDoc(ref, backup, backupFields));
    await assertSucceeds(setDoc(ref, { ...backup, backupDevice: 'install-a', backupDeviceName: '' }, backupFields));
    await assertFails(setDoc(ref, { ...backup, backupDevice: 42 }, backupFields));
    await assertFails(setDoc(ref, { ...backup, backupDevice: 'd'.repeat(65) }, backupFields));
    await assertFails(setDoc(ref, { ...backup, backupDeviceName: 'n'.repeat(65) }, backupFields));
    await assertFails(setDoc(ref, { ...backup, backupMovedAt: 'now' }, backupFields));
    await assertFails(setDoc(doc(bob(), 'users/alice'), backup, backupFields));
    const head = (await getDoc(ref)).data();
    if (head.backupDevice !== 'install-a' || head.displayName !== 'Alice' || head.proPreviewStartedAt !== 5) {
      throw new Error(JSON.stringify(head));
    }
  });

  const entry = (overrides = {}) => ({
    name: 'Google Pixel 7',
    platform: 'android',
    appVersion: '1.0.0',
    lastSeenAt: serverTimestamp(),
    ...overrides,
  });

  test('each phone writes its entry; only the owner reads the list, and can erase it', async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/devices/install-a'), entry()));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/devices/install-b'), entry({ name: 'iPhone', platform: 'ios' })));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/devices/install-a'), entry({ name: '' })));
    const snap = await assertSucceeds(getDocs(collection(alice(), 'users/alice/devices')));
    if (snap.size !== 2) throw new Error(`expected 2 phones, got ${snap.size}`);
    await assertFails(getDocs(collection(bob(), 'users/alice/devices')));
    await assertFails(setDoc(doc(bob(), 'users/alice/devices/install-x'), entry()));
    await assertFails(setDoc(doc(guest(), 'users/alice/devices/install-x'), entry()));
    // Account deletion and turning backup off delete every document.
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/devices/install-b')));
  });

  test('an entry is typed, and seen at the server time', async () => {
    const ref = doc(alice(), 'users/alice/devices/install-a');
    const { appVersion, ...noVersion } = entry();
    await assertFails(setDoc(ref, entry({ lastSeenAt: Timestamp.fromMillis(Date.now()) })));
    await assertFails(setDoc(ref, entry({ platform: 'windows' })));
    await assertFails(setDoc(ref, entry({ name: 'n'.repeat(65) })));
    await assertFails(setDoc(ref, entry({ name: 7 })));
    await assertFails(setDoc(ref, entry({ appVersion: 'v'.repeat(33) })));
    await assertFails(setDoc(doc(alice(), `users/alice/devices/${'x'.repeat(65)}`), entry()));
    await assertSucceeds(setDoc(ref, noVersion));
  });
});

describe('profiles/{uid}', () => {
  const profile = (overrides = {}) => ({ name: 'Alice', ...overrides });

  test('the owner writes, reads and deletes a valid profile', async () => {
    const ref = doc(alice(), 'profiles/alice');
    await assertSucceeds(setDoc(ref, profile({
      photoVersion: 2, whatsapp: '+201012345678', phone: '+201012345678',
      instagram: 'alice.lifts', bio: 'b'.repeat(140), gym: 'g'.repeat(60),
      isCoach: true, isClient: true,
    })));
    await assertSucceeds(getDoc(ref));
    await assertSucceeds(deleteDoc(ref));
  });

  test('a 141-character bio, a bad phone, an extra key and a missing name fail', async () => {
    const ref = doc(alice(), 'profiles/alice');
    await assertFails(setDoc(ref, profile({ bio: 'b'.repeat(141) })));
    await assertFails(setDoc(ref, profile({ phone: '0101234' })));
    await assertFails(setDoc(ref, profile({ instagram: 'alice lifts' })));
    await assertFails(setDoc(ref, profile({ gym: 'g'.repeat(61) })));
    await assertFails(setDoc(ref, profile({ name: 'n'.repeat(101) })));
    await assertFails(setDoc(ref, profile({ isCoach: 'yes' })));
    await assertFails(setDoc(ref, profile({ role: 'coach' })));
    await assertFails(setDoc(ref, { bio: 'hi' }));
  });

  test("nobody else reads, writes or deletes another's", async () => {
    await seed('profiles/alice', profile());
    await assertFails(getDoc(doc(bob(), 'profiles/alice')));
    await assertFails(getDoc(doc(guest(), 'profiles/alice')));
    await assertFails(setDoc(doc(bob(), 'profiles/alice'), profile({ name: 'Mallory' })));
    await assertFails(deleteDoc(doc(bob(), 'profiles/alice')));
  });

  test('the other side of an active link reads it, either way round; not after it ends', async () => {
    await seed('profiles/alice', profile());
    await seed('profiles/bob', profile({ name: 'Bob' }));
    await seed('coachLinks/bob_alice', link());
    await assertSucceeds(getDoc(doc(bob(), 'profiles/alice')));
    await assertSucceeds(getDoc(doc(alice(), 'profiles/bob')));
    await assertFails(getDoc(doc(carol(), 'profiles/alice')));
    await assertFails(getDoc(doc(guest(), 'profiles/alice')));
    // Reading is all a linked account may do.
    await assertFails(setDoc(doc(bob(), 'profiles/alice'), profile({ name: 'Mallory' })));
    await assertFails(deleteDoc(doc(bob(), 'profiles/alice')));
    await seed('coachLinks/bob_alice', link({ status: 'ended', endedAt: Timestamp.now() }));
    await assertFails(getDoc(doc(bob(), 'profiles/alice')));
    await assertFails(getDoc(doc(alice(), 'profiles/bob')));
  });

  test('a link to someone else, or none at all, opens nothing', async () => {
    await seed('profiles/alice', profile());
    await seed('coachLinks/bob_dave', link({ clientUid: 'dave' }));
    await assertFails(getDoc(doc(bob(), 'profiles/alice')));
  });
});

const carol = () => env.authenticatedContext('carol').firestore();

/** A link as the coach functions write it: bob coaches alice. */
function link(overrides = {}) {
  return {
    coachUid: 'bob', clientUid: 'alice', status: 'active', scopes: { body: false },
    createdAt: Timestamp.now(), endedAt: null, notifyWorkouts: true, notifyPRs: true,
    ...overrides,
  };
}

describe('coachLinks/{coach}_{client}', () => {
  test('the coach and the client get and list their own, by the two queries the app runs', async () => {
    await seed('coachLinks/bob_alice', link());
    await seed('coachLinks/bob_dave', link({ clientUid: 'dave' }));
    await seed('coachLinks/erin_alice', link({ coachUid: 'erin' }));
    await assertSucceeds(getDoc(doc(bob(), 'coachLinks/bob_alice')));
    await assertSucceeds(getDoc(doc(alice(), 'coachLinks/bob_alice')));
    const mine = await assertSucceeds(
      getDocs(query(collection(bob(), 'coachLinks'), where('coachUid', '==', 'bob'))));
    if (mine.size !== 2) throw new Error(`coach listed ${mine.size}`);
    const theirs = await assertSucceeds(
      getDocs(query(collection(alice(), 'coachLinks'), where('clientUid', '==', 'alice'))));
    if (theirs.size !== 2) throw new Error(`client listed ${theirs.size}`);
  });

  test("a stranger can't get or list them, and an unfiltered list is refused", async () => {
    await seed('coachLinks/bob_alice', link());
    await assertFails(getDoc(doc(carol(), 'coachLinks/bob_alice')));
    await assertFails(getDoc(doc(guest(), 'coachLinks/bob_alice')));
    await assertFails(getDocs(query(collection(carol(), 'coachLinks'), where('coachUid', '==', 'bob'))));
    await assertFails(getDocs(query(collection(carol(), 'coachLinks'), where('clientUid', '==', 'alice'))));
    await assertFails(getDocs(collection(alice(), 'coachLinks')));
    await assertFails(getDocs(collection(bob(), 'coachLinks')));
    await assertFails(getDocs(query(collection(guest(), 'coachLinks'), where('clientUid', '==', 'alice'))));
  });

  test('nobody creates or deletes one from a phone', async () => {
    await assertFails(setDoc(doc(bob(), 'coachLinks/bob_alice'), link()));
    await assertFails(setDoc(doc(alice(), 'coachLinks/bob_alice'), link()));
    await seed('coachLinks/bob_alice', link());
    await assertFails(deleteDoc(doc(bob(), 'coachLinks/bob_alice')));
    await assertFails(deleteDoc(doc(alice(), 'coachLinks/bob_alice')));
  });

  test('the client ends an active link with endedAt == request time', async () => {
    await seed('coachLinks/bob_alice', link());
    const ref = doc(alice(), 'coachLinks/bob_alice');
    await assertFails(updateDoc(ref, { status: 'ended' }));
    await assertFails(updateDoc(ref, { status: 'ended', endedAt: Timestamp.fromMillis(1000) }));
    await assertFails(updateDoc(ref, { status: 'revoked', endedAt: serverTimestamp() }));
    await assertSucceeds(updateDoc(ref, { status: 'ended', endedAt: serverTimestamp() }));
  });

  test('the client ending cannot set endedBy', async () => {
    await seed('coachLinks/bob_alice', link());
    const ref = doc(alice(), 'coachLinks/bob_alice');
    await assertFails(
      updateDoc(ref, { status: 'ended', endedAt: serverTimestamp(), endedBy: 'client1' }));
    await assertFails(
      updateDoc(ref, { status: 'ended', endedAt: serverTimestamp(), endedBy: 'alice' }));
    await assertSucceeds(updateDoc(ref, { status: 'ended', endedAt: serverTimestamp() }));
  });

  test('the client toggles scopes.body while active, and only that', async () => {
    await seed('coachLinks/bob_alice', link());
    const ref = doc(alice(), 'coachLinks/bob_alice');
    await assertSucceeds(updateDoc(ref, { scopes: { body: true } }));
    await assertSucceeds(updateDoc(ref, { scopes: { body: false } }));
    await assertFails(updateDoc(ref, { scopes: { body: 'yes' } }));
    await assertFails(updateDoc(ref, { scopes: { body: true, workouts: true } }));
    await assertFails(updateDoc(ref, { scopes: {} }));
    await assertFails(updateDoc(ref, { scopes: { body: true }, notifyPRs: false }));
    await assertFails(updateDoc(ref, { coachUid: 'carol' }));
    await assertFails(updateDoc(ref, { clientUid: 'carol' }));
    await assertFails(updateDoc(ref, { createdAt: Timestamp.now() }));
    await assertFails(updateDoc(ref, { endedAt: serverTimestamp() }));
  });

  test('an ended link stays ended: no scope change, no reactivation', async () => {
    await seed('coachLinks/bob_alice', link({ status: 'ended', endedAt: Timestamp.fromMillis(5000) }));
    const ref = doc(alice(), 'coachLinks/bob_alice');
    await assertFails(updateDoc(ref, { scopes: { body: true } }));
    await assertFails(updateDoc(ref, { status: 'active', endedAt: null }));
    await assertFails(updateDoc(ref, { status: 'active' }));
    await assertFails(updateDoc(ref, { status: 'ended', endedAt: serverTimestamp() }));
  });

  test("the coach can't update anything", async () => {
    await seed('coachLinks/bob_alice', link());
    const ref = doc(bob(), 'coachLinks/bob_alice');
    await assertFails(updateDoc(ref, { status: 'ended', endedAt: serverTimestamp() }));
    await assertFails(updateDoc(ref, { scopes: { body: true } }));
    await assertFails(updateDoc(ref, { notifyPRs: false }));
    await assertFails(updateDoc(doc(carol(), 'coachLinks/bob_alice'), { scopes: { body: true } }));
  });
});

describe('coach_invites/{hash}', () => {
  test('is for the functions alone: no client reads, lists or writes it', async () => {
    await seed('coach_invites/abc123', { coachUid: 'bob', expiresAt: Timestamp.now() });
    for (const db of [alice(), bob(), guest()]) {
      await assertFails(getDoc(doc(db, 'coach_invites/abc123')));
      await assertFails(getDocs(collection(db, 'coach_invites')));
      await assertFails(setDoc(doc(db, 'coach_invites/zzz'), { coachUid: 'bob' }));
      await assertFails(updateDoc(doc(db, 'coach_invites/abc123'), { coachUid: 'alice' }));
      await assertFails(deleteDoc(doc(db, 'coach_invites/abc123')));
    }
  });
});

const READABLE = ['sessions', 'sets', 'routines', 'programs', 'exercises', 'goals'];
const eve = () => env.authenticatedContext('eve').firestore();

/** Alice has data in every collection and bob coaches her (body off unless said). */
async function seedClientWorld({ body = false } = {}) {
  await seed('coachLinks/bob_alice', link({ scopes: { body } }));
  await seed('users/alice', { displayName: 'Alice' });
  for (const c of [...READABLE, 'measurements', 'meta', 'photos', 'coachPrograms']) {
    await seed(`users/alice/${c}/x`,
      { updatedAt: 1, deviceId: 'a', deleted: false, ...(c === 'coachPrograms' ? { linkId: 'bob_alice' } : {}) });
  }
  await seed('users/alice/devices/d1', { name: 'Pixel', platform: 'android' });
}

describe('a coach with an active link, under users/{client}', () => {
  test('gets and lists sessions, sets, routines, programs, exercises, goals and coachPrograms', async () => {
    await seedClientWorld();
    for (const c of READABLE) {
      await assertSucceeds(getDoc(doc(bob(), `users/alice/${c}/x`)));
      await assertSucceeds(getDocs(collection(bob(), `users/alice/${c}`)));
    }
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/coachPrograms/x')));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/coachPrograms'),
      where('linkId', '==', 'bob_alice'))));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/coachPrograms'),
      where('linkId', '==', 'bob_alice'), orderBy('sentAt', 'desc'), limit(1))));
    // The cursor query and the latest-one query the coach's live view runs.
    const sets = collection(bob(), 'users/alice/sets');
    await assertSucceeds(getDocs(query(sets,
      where('serverUpdatedAt', '>', Timestamp.fromMillis(1)),
      orderBy('serverUpdatedAt'), orderBy(documentId()), limit(50))));
    await assertSucceeds(getDocs(query(sets, orderBy('serverUpdatedAt', 'desc'), limit(1))));
  });

  test("the Clients row's bounded reads (Ruling P26): this week's sessions, the newest few, a program's days", async () => {
    await seedClientWorld();
    const sessions = collection(bob(), 'users/alice/sessions');
    const week = [where('date', '>=', 1), orderBy('date', 'desc'), orderBy(documentId(), 'desc'), limit(50)];
    await assertSucceeds(getDocs(query(sessions, ...week)));
    await assertSucceeds(getDocs(query(sessions, ...week, startAfter(5, 'x'))));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/programs'),
      orderBy('startedAt', 'desc'), orderBy(documentId(), 'desc'), limit(5))));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/routines'),
      where('programId', '==', 'p1'), limit(50))));
    // The same queries from someone who doesn't coach Alice.
    await assertFails(getDocs(query(collection(carol(), 'users/alice/sessions'), ...week)));
    await assertFails(getDocs(query(collection(carol(), 'users/alice/routines'),
      where('programId', '==', 'p1'), limit(50))));
  });

  test("a coach reads only the coachPrograms of their own link", async () => {
    await seedClientWorld();
    await seed('users/alice/coachPrograms/old', { linkId: 'erin_alice', updatedAt: 1, deviceId: 'coach', deleted: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/coachPrograms/old')));
    await assertFails(getDocs(collection(bob(), 'users/alice/coachPrograms')));
    await assertFails(getDocs(query(collection(bob(), 'users/alice/coachPrograms'),
      where('linkId', '==', 'erin_alice'))));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/coachPrograms'),
      where('linkId', '==', 'bob_alice'))));
    await assertSucceeds(getDocs(collection(alice(), 'users/alice/coachPrograms')));
  });

  test('measurements only with scopes.body; not after the client turns it off', async () => {
    await seedClientWorld({ body: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/measurements/x')));
    await assertFails(getDocs(collection(bob(), 'users/alice/measurements')));
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { scopes: { body: true } });
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/measurements/x')));
    await assertSucceeds(getDocs(collection(bob(), 'users/alice/measurements')));
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { scopes: { body: false } });
    await assertFails(getDoc(doc(bob(), 'users/alice/measurements/x')));
    await assertFails(getDocs(collection(bob(), 'users/alice/measurements')));
  });

  test('never the head, devices, meta or photos, even with body on', async () => {
    await seedClientWorld({ body: true });
    await assertFails(getDoc(doc(bob(), 'users/alice')));
    await assertFails(getDoc(doc(bob(), 'users/alice/devices/d1')));
    await assertFails(getDocs(collection(bob(), 'users/alice/devices')));
    await assertFails(setDoc(doc(bob(), 'users/alice/devices/d2'),
      { name: 'x', platform: 'ios', lastSeenAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(bob(), 'users/alice/devices/d1'), { name: 'y', lastSeenAt: serverTimestamp() }));
    for (const c of ['meta', 'photos']) {
      await assertFails(getDoc(doc(bob(), `users/alice/${c}/x`)));
      await assertFails(getDocs(collection(bob(), `users/alice/${c}`)));
    }
  });

  test('reads nothing after the link ends', async () => {
    await seedClientWorld({ body: true });
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'),
      { status: 'ended', endedAt: serverTimestamp() });
    for (const c of [...READABLE, 'measurements', 'coachPrograms']) {
      await assertFails(getDoc(doc(bob(), `users/alice/${c}/x`)));
      await assertFails(getDocs(collection(bob(), `users/alice/${c}`)));
    }
  });

  test('reads nothing while the link is only pending', async () => {
    await seedClientWorld({ body: true });
    await seed('coachLinks/bob_alice', link({ status: 'pending', scopes: { body: true } }));
    for (const c of [...READABLE, 'measurements', 'coachPrograms']) {
      await assertFails(getDoc(doc(bob(), `users/alice/${c}/x`)));
      await assertFails(getDocs(collection(bob(), `users/alice/${c}`)));
    }
  });

  test('a stranger and a coach of someone else read nothing', async () => {
    await seedClientWorld({ body: true });
    await seed('coachLinks/eve_dave', link({ coachUid: 'eve', clientUid: 'dave' }));
    for (const db of [carol(), eve(), guest()]) {
      for (const c of [...READABLE, 'measurements', 'coachPrograms']) {
        await assertFails(getDoc(doc(db, `users/alice/${c}/x`)));
        await assertFails(getDocs(collection(db, `users/alice/${c}`)));
      }
    }
  });

  test('the client is not a coach of the coach: alice reads nothing of bob', async () => {
    await seedClientWorld();
    await seed('users/bob/sets/x', { updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(getDoc(doc(alice(), 'users/bob/sets/x')));
  });

  test('the coach writes nothing under users/{client}', async () => {
    await seedClientWorld({ body: true });
    await assertFails(setDoc(doc(bob(), 'users/alice/sets/y'), aSet()));
    await assertFails(updateDoc(doc(bob(), 'users/alice/sets/x'), aSet()));
    await assertFails(deleteDoc(doc(bob(), 'users/alice/sets/x')));
    await assertFails(setDoc(doc(bob(), 'users/alice/sets/x'),
      synced({}, { deleted: true })));
    await assertFails(setDoc(doc(bob(), 'users/alice/measurements/y'), synced({ kind: 'weight' })));
    await assertFails(updateDoc(doc(bob(), 'users/alice/measurements/x'), synced({ kind: 'weight' })));
    await assertFails(deleteDoc(doc(bob(), 'users/alice/measurements/x')));
    await assertFails(setDoc(doc(bob(), 'users/alice/routines/y'), synced({ name: 'R' })));
    await assertFails(setDoc(doc(bob(), 'users/alice/coachPrograms/y'), { name: 'P' }));
    await assertFails(updateDoc(doc(bob(), 'users/alice/coachPrograms/x'), { name: 'P' }));
    await assertFails(deleteDoc(doc(bob(), 'users/alice/coachPrograms/x')));
    await assertFails(setDoc(doc(bob(), 'users/alice'), { displayName: 'Mallory' }));
  });
});

describe('users/{client}/coachPrograms/{id}', () => {
  test("the client reads and lists its own and can't create or update them", async () => {
    await seedClientWorld();
    await assertSucceeds(getDoc(doc(alice(), 'users/alice/coachPrograms/x')));
    await assertSucceeds(getDocs(collection(alice(), 'users/alice/coachPrograms')));
    await assertFails(setDoc(doc(alice(), 'users/alice/coachPrograms/new'), synced({ name: 'P' })));
    await assertFails(updateDoc(doc(alice(), 'users/alice/coachPrograms/x'), synced({ name: 'P' })));
  });

  test('the client may still delete one (account erase)', async () => {
    await seedClientWorld();
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/coachPrograms/x')));
  });

  test("nobody else reads another account's", async () => {
    await seedClientWorld();
    await assertFails(getDoc(doc(carol(), 'users/alice/coachPrograms/x')));
  });
});

const aToken = (overrides = {}) => ({
  token: 'fcm-token-1',
  lang: 'en',
  platform: 'android',
  updatedAt: serverTimestamp(),
  ...overrides,
});

describe('users/{uid}/pushTokens/{installId}', () => {
  test('the owner writes a valid one and reads it', async () => {
    const ref = doc(alice(), 'users/alice/pushTokens/install-1');
    await assertSucceeds(setDoc(ref, aToken()));
    await assertSucceeds(setDoc(ref, aToken({ lang: 'ar', platform: 'ios', token: 'second' })));
    await assertSucceeds(getDoc(ref));
    await assertSucceeds(getDocs(collection(alice(), 'users/alice/pushTokens')));
    await assertSucceeds(deleteDoc(ref));
  });

  test("refused: lang 'fr', platform, extra key, missing key, size, stale time", async () => {
    const ref = doc(alice(), 'users/alice/pushTokens/install-1');
    await assertFails(setDoc(ref, aToken({ lang: 'fr' })));
    await assertFails(setDoc(ref, aToken({ platform: 'web' })));
    await assertFails(setDoc(ref, aToken({ extra: 1 })));
    await assertFails(setDoc(ref, { token: 't', lang: 'en', platform: 'ios' }));
    await assertFails(setDoc(ref, aToken({ token: '' })));
    await assertFails(setDoc(ref, aToken({ token: 'x'.repeat(4097) })));
    await assertFails(setDoc(ref, aToken({ token: 5 })));
    await assertFails(setDoc(ref, aToken({ updatedAt: Timestamp.fromMillis(1000) })));
    await assertFails(setDoc(ref, aToken({ updatedAt: Date.now() })));
    await assertFails(setDoc(doc(alice(), `users/alice/pushTokens/${'i'.repeat(65)}`), aToken()));
  });

  test("another user can't write or read it, a guest neither", async () => {
    await seed('users/alice/pushTokens/install-1', {
      token: 't', lang: 'en', platform: 'ios', updatedAt: Timestamp.now(),
    });
    await assertFails(setDoc(doc(bob(), 'users/alice/pushTokens/install-2'), aToken()));
    await assertFails(setDoc(doc(guest(), 'users/alice/pushTokens/install-2'), aToken()));
    await assertFails(getDoc(doc(bob(), 'users/alice/pushTokens/install-1')));
    await assertFails(deleteDoc(doc(bob(), 'users/alice/pushTokens/install-1')));
  });

  test("a linked coach can't read the client's tokens", async () => {
    await seedClientWorld();
    await seed('users/alice/pushTokens/install-1', {
      token: 't', lang: 'en', platform: 'ios', updatedAt: Timestamp.now(),
    });
    await assertFails(getDoc(doc(bob(), 'users/alice/pushTokens/install-1')));
    await assertFails(getDocs(collection(bob(), 'users/alice/pushTokens')));
    await assertFails(setDoc(doc(bob(), 'users/alice/pushTokens/install-2'), aToken()));
  });
});

const anEvent = (overrides = {}) => ({
  kind: 'workoutFinished',
  finishedAt: Date.now(),
  prs: 2,
  at: serverTimestamp(),
  ...overrides,
});

describe('users/{uid}/coachEvents/{sessionId}', () => {
  test('the owner creates one', async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/coachEvents/s1'), anEvent()));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/coachEvents/s0'), anEvent({ prs: 0 })));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/coachEvents/s100'), anEvent({ prs: 100 })));
  });

  test('a second write to the same id is refused', async () => {
    const ref = doc(alice(), 'users/alice/coachEvents/s1');
    await assertSucceeds(setDoc(ref, anEvent()));
    await assertFails(setDoc(ref, anEvent({ prs: 3 })));
    await assertFails(updateDoc(ref, { prs: 3 }));
  });

  test("prs 101, kind 'other', extra or missing keys, bad times, long id are refused", async () => {
    const ref = (id) => doc(alice(), `users/alice/coachEvents/${id}`);
    await assertFails(setDoc(ref('a'), anEvent({ prs: 101 })));
    await assertFails(setDoc(ref('b'), anEvent({ prs: -1 })));
    await assertFails(setDoc(ref('c'), anEvent({ prs: 1.5 })));
    await assertFails(setDoc(ref('d'), anEvent({ kind: 'other' })));
    await assertFails(setDoc(ref('e'), anEvent({ extra: 1 })));
    await assertFails(setDoc(ref('f'), { kind: 'workoutFinished', prs: 1, at: serverTimestamp() }));
    await assertFails(setDoc(ref('g'), anEvent({ finishedAt: Date.now() + 2 * DAY_MS })));
    await assertFails(setDoc(ref('h'), anEvent({ finishedAt: 'now' })));
    await assertFails(setDoc(ref('i'), anEvent({ at: Timestamp.fromMillis(1000) })));
    await assertFails(setDoc(ref('j'.repeat(129)), anEvent()));
  });

  test('the owner reads it (the eraser lists ids); the coach, another user and a guest do not', async () => {
    await seedClientWorld();
    await seed('users/alice/coachEvents/s1', {
      kind: 'workoutFinished', finishedAt: 1, prs: 0, at: Timestamp.now(),
    });
    await assertSucceeds(getDoc(doc(alice(), 'users/alice/coachEvents/s1')));
    await assertSucceeds(getDocs(collection(alice(), 'users/alice/coachEvents')));
    await assertFails(getDoc(doc(bob(), 'users/alice/coachEvents/s1')));
    await assertFails(getDocs(collection(bob(), 'users/alice/coachEvents')));
    await assertFails(getDoc(doc(carol(), 'users/alice/coachEvents/s1')));
    await assertFails(getDoc(doc(guest(), 'users/alice/coachEvents/s1')));
    await assertFails(setDoc(doc(bob(), 'users/alice/coachEvents/s2'), anEvent()));
  });

  test('the owner deletes it; nobody else does', async () => {
    await seed('users/alice/coachEvents/s1', {
      kind: 'workoutFinished', finishedAt: 1, prs: 0, at: Timestamp.now(),
    });
    await assertFails(deleteDoc(doc(bob(), 'users/alice/coachEvents/s1')));
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/coachEvents/s1')));
  });
});

describe('coaches/{uid}/templates/{id}', () => {
  test('the owner reads, nobody writes, another coach cannot read', async () => {
    await seed('coaches/bob/templates/t1', { name: 'PPL' });
    await assertSucceeds(getDoc(doc(bob(), 'coaches/bob/templates/t1')));
    await assertSucceeds(getDocs(collection(bob(), 'coaches/bob/templates')));
    await assertFails(getDoc(doc(carol(), 'coaches/bob/templates/t1')));
    await assertFails(getDocs(collection(carol(), 'coaches/bob/templates')));
    await assertFails(getDoc(doc(guest(), 'coaches/bob/templates/t1')));
    await assertFails(setDoc(doc(bob(), 'coaches/bob/templates/t2'), { name: 'x' }));
    await assertFails(updateDoc(doc(bob(), 'coaches/bob/templates/t1'), { name: 'x' }));
    await assertFails(deleteDoc(doc(bob(), 'coaches/bob/templates/t1')));
    await assertFails(setDoc(doc(carol(), 'coaches/bob/templates/t2'), { name: 'x' }));
  });
});

describe('profiles/{uid}.unit', () => {
  test("'kg' and 'lb' are fine, 'stone' and a non-string are refused, absent is fine", async () => {
    const ref = doc(alice(), 'profiles/alice');
    await assertSucceeds(setDoc(ref, { name: 'Alice', unit: 'lb' }));
    await assertSucceeds(setDoc(ref, { name: 'Alice', unit: 'kg' }));
    await assertSucceeds(setDoc(ref, { name: 'Alice' }));
    await assertFails(setDoc(ref, { name: 'Alice', unit: 'stone' }));
    await assertFails(setDoc(ref, { name: 'Alice', unit: 5 }));
  });
});

describe('users/{client}/checkins/{id}', () => {
  const aCheckin = (fields = {}) => synced({ linkId: 'bob_alice', requestId: 'r1', submittedAt: Date.now(), ...fields });

  test('the owner writes a stamped one; the linked coach reads one with his linkId', async () => {
    await seedClientWorld();
    const from = Date.now(); // at or after the link's createdAt
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/checkins/c1'), aCheckin()));
    await assertSucceeds(getDoc(doc(alice(), 'users/alice/checkins/c1')));
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/checkins/c1')));
    // The coach's query bounds submittedAt by the link's createdAt (ms).
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/checkins'),
      where('linkId', '==', 'bob_alice'), where('submittedAt', '>=', from),
      orderBy('submittedAt', 'desc'), limit(1))));
  });

  test("the coach can't read one with another linkId, nor list without the filter, nor after the link ends", async () => {
    await seedClientWorld();
    await seed('users/alice/checkins/old', { linkId: 'erin_alice', updatedAt: 1, deviceId: 'a', deleted: false });
    await seed('users/alice/checkins/c1', { linkId: 'bob_alice', submittedAt: Date.now(), updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/checkins/old')));
    await assertFails(getDocs(collection(bob(), 'users/alice/checkins')));
    await assertFails(getDocs(query(collection(bob(), 'users/alice/checkins'), where('linkId', '==', 'erin_alice'))));
    await assertFails(getDoc(doc(carol(), 'users/alice/checkins/c1')));
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { status: 'ended', endedAt: serverTimestamp() });
    await assertFails(getDoc(doc(bob(), 'users/alice/checkins/c1')));
    await assertFails(getDocs(query(collection(bob(), 'users/alice/checkins'), where('linkId', '==', 'bob_alice'))));
  });

  test("the coach can't write one", async () => {
    await seedClientWorld();
    await assertFails(setDoc(doc(bob(), 'users/alice/checkins/new'), aCheckin()));
    await seed('users/alice/checkins/c1', { linkId: 'bob_alice', updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(updateDoc(doc(bob(), 'users/alice/checkins/c1'), aCheckin({ note: 'x' })));
    await assertFails(deleteDoc(doc(bob(), 'users/alice/checkins/c1')));
  });
});

describe('checkins across a re-made link', () => {
  test("a re-made link's coach is denied an old check-in and allowed a new one", async () => {
    const created = Date.now() - 1000;
    await seed('coachLinks/bob_alice', link({ createdAt: Timestamp.fromMillis(created) }));
    await seed('users/alice/checkins/old', { linkId: 'bob_alice', submittedAt: created - 5000, updatedAt: 1, deviceId: 'a', deleted: false });
    await seed('users/alice/checkins/new', { linkId: 'bob_alice', submittedAt: created + 500, updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/checkins/old')));
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/checkins/new')));
    // The app's query: the link's own id and createdAt (ms) as a lower bound.
    const q = (from) => getDocs(query(collection(bob(), 'users/alice/checkins'),
      where('linkId', '==', 'bob_alice'), where('submittedAt', '>=', from), orderBy('submittedAt', 'desc')));
    const snap = await assertSucceeds(q(created));
    if (snap.size !== 1) throw new Error(`listed ${snap.size}`);
    await assertFails(q(created - 10000));
    await assertFails(getDocs(query(collection(bob(), 'users/alice/checkins'), where('linkId', '==', 'bob_alice'))));
  });
});

describe('users/{client}/checkinRequests/{id}', () => {
  const aRequest = { linkId: 'bob_alice', status: 'open', createdAt: Timestamp.now() };

  test('the owner reads; the coach reads his own link\'s; the owner can\'t create; the coach can\'t update', async () => {
    await seedClientWorld();
    await seed('users/alice/checkinRequests/r1', aRequest);
    await seed('users/alice/checkinRequests/r0', { ...aRequest, linkId: 'erin_alice' });
    await assertSucceeds(getDoc(doc(alice(), 'users/alice/checkinRequests/r1')));
    await assertSucceeds(getDocs(query(collection(alice(), 'users/alice/checkinRequests'), where('status', '==', 'open'))));
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/checkinRequests/r1')));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/checkinRequests'),
      where('linkId', '==', 'bob_alice'), orderBy('createdAt', 'desc'))));
    await assertFails(getDoc(doc(bob(), 'users/alice/checkinRequests/r0')));
    await assertFails(getDocs(collection(bob(), 'users/alice/checkinRequests')));
    await assertFails(getDoc(doc(carol(), 'users/alice/checkinRequests/r1')));
    await assertFails(setDoc(doc(alice(), 'users/alice/checkinRequests/new'), aRequest));
    await assertFails(updateDoc(doc(alice(), 'users/alice/checkinRequests/r1'), { status: 'done' }));
    await assertFails(updateDoc(doc(bob(), 'users/alice/checkinRequests/r1'), { status: 'done' }));
    await assertFails(setDoc(doc(bob(), 'users/alice/checkinRequests/new'), aRequest));
  });

  test('the owner may delete one (account erase); the coach may not', async () => {
    await seedClientWorld();
    await seed('users/alice/checkinRequests/r1', aRequest);
    await assertFails(deleteDoc(doc(bob(), 'users/alice/checkinRequests/r1')));
    await assertSucceeds(deleteDoc(doc(alice(), 'users/alice/checkinRequests/r1')));
  });

  test('reads nothing after the link ends', async () => {
    await seedClientWorld();
    await seed('users/alice/checkinRequests/r1', aRequest);
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { status: 'ended', endedAt: serverTimestamp() });
    await assertFails(getDoc(doc(bob(), 'users/alice/checkinRequests/r1')));
  });
});

describe('users/{client}/photos shared with a coach', () => {
  const aPhoto = (fields = {}) => synced({ takenAt: 1, ...fields });

  test('a record shared with the active link is read by its coach', async () => {
    await seedClientWorld();
    await seed('users/alice/photos/p1', { sharedWithLink: 'bob_alice', pose: 'front', checkinId: 'c1', updatedAt: 1, deviceId: 'a', deleted: false });
    await assertSucceeds(getDoc(doc(bob(), 'users/alice/photos/p1')));
    await assertSucceeds(getDocs(query(collection(bob(), 'users/alice/photos'), where('sharedWithLink', '==', 'bob_alice'))));
  });

  test('never shared -> refused', async () => {
    await seedClientWorld();
    await seed('users/alice/photos/p2', { takenAt: 1, updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/p2')));
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/x')));
    await assertFails(getDocs(collection(bob(), 'users/alice/photos')));
  });

  test('shared with an ended link -> refused', async () => {
    await seedClientWorld();
    await seed('users/alice/photos/p1', { sharedWithLink: 'bob_alice', updatedAt: 1, deviceId: 'a', deleted: false });
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { status: 'ended', endedAt: serverTimestamp() });
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/p1')));
  });

  test('since unshared (sharedWithLink: null) -> refused; shared with another coach -> refused', async () => {
    await seedClientWorld();
    await seed('users/alice/photos/p1', { sharedWithLink: null, updatedAt: 1, deviceId: 'a', deleted: false });
    await seed('users/alice/photos/p3', { sharedWithLink: 'erin_alice', updatedAt: 1, deviceId: 'a', deleted: false });
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/p1')));
    await assertFails(getDoc(doc(bob(), 'users/alice/photos/p3')));
    await assertFails(getDoc(doc(carol(), 'users/alice/photos/p3')));
  });

  test("the client shares only with her active link: a coach she isn't linked to is refused", async () => {
    await seedClientWorld();
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ sharedWithLink: 'bob_alice' })));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ sharedWithLink: null })));
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p2'), aPhoto({ sharedWithLink: 'stranger_client1' })));
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p2'), aPhoto({ sharedWithLink: 'erin_alice' })));
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p2'), aPhoto({ sharedWithLink: 'bob_carol' })));
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p2'), aPhoto({ sharedWithLink: 5 })));
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p2'), aPhoto({ sharedWithLink: 'bob_alice_x' })));
    await assertFails(updateDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ sharedWithLink: 'stranger_alice' })));
  });

  test("she can't share once the link has ended", async () => {
    await seedClientWorld();
    await updateDoc(doc(alice(), 'coachLinks/bob_alice'), { status: 'ended', endedAt: serverTimestamp() });
    await assertFails(setDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ sharedWithLink: 'bob_alice' })));
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ sharedWithLink: null })));
  });

  test("pose 'top' is refused; front, side, back and null are fine; checkinId is a short string or null", async () => {
    const ref = (id) => doc(alice(), `users/alice/photos/${id}`);
    await assertFails(setDoc(ref('a'), aPhoto({ pose: 'top' })));
    await assertFails(setDoc(ref('b'), aPhoto({ pose: 3 })));
    for (const pose of ['front', 'side', 'back', null]) {
      await assertSucceeds(setDoc(ref(`p-${pose}`), aPhoto({ pose })));
    }
    await assertFails(setDoc(ref('c'), aPhoto({ checkinId: 'x'.repeat(129) })));
    await assertFails(setDoc(ref('d'), aPhoto({ checkinId: 5 })));
    await assertSucceeds(setDoc(ref('e'), aPhoto({ checkinId: 'x'.repeat(128) })));
  });

  test('a record with pose: null and checkinId: null is written', async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/photos/p1'), aPhoto({ pose: null, checkinId: null, sharedWithLink: null })));
  });

  test('a tombstone of a shared photo is written', async () => {
    await seedClientWorld();
    await seed('users/alice/photos/p1', { sharedWithLink: 'bob_alice', updatedAt: 1, deviceId: 'a', deleted: false });
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/photos/p1'),
      { updatedAt: Date.now(), serverUpdatedAt: serverTimestamp(), deviceId: 'device-a', deleted: true }));
  });

  test("the photo checks don't touch other collections", async () => {
    await assertSucceeds(setDoc(doc(alice(), 'users/alice/sessions/s1'), synced({ pose: 'top', sharedWithLink: 'x_y' })));
  });
});

describe('coachEvents: photosShared', () => {
  const shared = (overrides = {}) => ({ kind: 'photosShared', photoIds: ['a', 'b', 'c'], at: serverTimestamp(), ...overrides });
  const ids = (n) => Array.from({ length: n }, (_, i) => `p${i}`);

  test('photosShared with 3 ids is created; 1 and 20 too; 0 and 21 ids or an extra key are refused', async () => {
    const ref = (id) => doc(alice(), `users/alice/coachEvents/${id}`);
    await assertSucceeds(setDoc(ref('e1'), shared()));
    await assertSucceeds(setDoc(ref('e2'), shared({ photoIds: ids(1) })));
    await assertSucceeds(setDoc(ref('e3'), shared({ photoIds: ids(20) })));
    await assertFails(setDoc(ref('e4'), shared({ photoIds: ids(21) })));
    await assertFails(setDoc(ref('e5'), shared({ photoIds: [] })));
    await assertFails(setDoc(ref('e6'), shared({ extra: 1 })));
    await assertFails(setDoc(ref('e7'), shared({ photoIds: 'a' })));
    await assertFails(setDoc(ref('e11'), shared({ photoIds: ['a', 5] })));
    await assertFails(setDoc(ref('e12'), shared({ photoIds: ['a', 'x'.repeat(129)] })));
    await assertFails(setDoc(ref('e13'), shared({ photoIds: [...ids(19), 'x'.repeat(129)] })));
    await assertFails(setDoc(ref('e8'), shared({ at: Timestamp.fromMillis(1000) })));
    await assertFails(setDoc(ref('e9'), { kind: 'photosShared', at: serverTimestamp() }));
    await assertFails(setDoc(ref('e10'), shared({ prs: 1 })));
    await assertFails(setDoc(ref('e'.repeat(129)), shared()));
  });

  test('a second write to the same id is refused; the coach cannot write one', async () => {
    await seedClientWorld();
    const ref = doc(alice(), 'users/alice/coachEvents/e1');
    await assertSucceeds(setDoc(ref, shared()));
    await assertFails(setDoc(ref, shared()));
    await assertFails(setDoc(doc(bob(), 'users/alice/coachEvents/e2'), shared()));
  });
});

describe('profiles/{uid}.tz', () => {
  test("'Africa/Cairo' is accepted, 'Cairo time!' refused", async () => {
    const ref = doc(alice(), 'profiles/alice');
    await assertSucceeds(setDoc(ref, { name: 'Alice', tz: 'Africa/Cairo' }));
    await assertSucceeds(setDoc(ref, { name: 'Alice', tz: 'Etc/GMT+3' }));
    await assertSucceeds(setDoc(ref, { name: 'Alice', tz: 'America/Port-au-Prince' }));
    await assertSucceeds(setDoc(ref, { name: 'Alice' }));
    await assertFails(setDoc(ref, { name: 'Alice', tz: 'Cairo time!' }));
    await assertFails(setDoc(ref, { name: 'Alice', tz: '' }));
    await assertFails(setDoc(ref, { name: 'Alice', tz: 'a'.repeat(65) }));
    await assertFails(setDoc(ref, { name: 'Alice', tz: 5 }));
  });
});
