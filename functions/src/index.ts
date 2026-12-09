// Cloud Functions for AGAIN (P9, p9d). Source only: nothing here is
// deployed until Omar runs the deploy in docs/plan/manual-steps.md (Blaze
// plan needed).
import { readFileSync } from 'node:fs';

import * as functions from 'firebase-functions/v1';
import { defineSecret, defineString } from 'firebase-functions/params';
import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';
import { getStorage } from 'firebase-admin/storage';

import { cleanUpUser } from './cleanup.ts';
import { FirestoreStore, fromFirestore } from './mcp/firestore_store.ts';
import { type Exercise, bundledLibrary } from './mcp/library.ts';
import { revokeAll } from './mcp/oauth.ts';
import { parseOpensAt, revenueCatPro } from './mcp/pro.ts';
import { cleanUpCoachData } from './coach/links.ts';
import { type MediaDeps, unshareLink } from './coach/photos.ts';
import { type PushDeps, type SendResult, toFcm } from './coach/push.ts';
import { GeminiPlanReader } from './coach/gemini.ts';
import { cleanUpFormCheckUsage, handleFormCheck } from './form/check.ts';
import { GeminiFormReviewer } from './form/gemini.ts';
import { handleImport, pdfPageCount } from './coach/import.ts';
import { importPrompt } from './coach/import_prompt.ts';
import { handle as handleCoach } from './coach/server.ts';
import {
  onCheckinCreated,
  onCheckinRequestCreated,
  onCoachEvent,
  onLinkWritten,
  onProgramCreated,
  runCheckinSchedule,
} from './coach/triggers.ts';
import { handle } from './mcp/server.ts';

initializeApp();

/**
 * When a Firebase Auth user is deleted, however it happened, their synced
 * copy goes too (users/{uid}/**), and their progress photos in the default
 * Cloud Storage bucket (users/{uid}/photos/*). Same region family as the
 * database (eur3).
 */
export const deleteUserData = functions
  .region('europe-west1')
  .auth.user()
  .onDelete(async (user) => {
    const db = getFirestore();
    await cleanUpUser(user.uid, {
      recursiveDelete: (path) => db.recursiveDelete(db.doc(path)),
      deleteFiles: async (prefix) => {
        try {
          await getStorage().bucket().deleteFiles({ prefix });
        } catch (e) {
          // No bucket yet (Storage not set up): there are no photos to delete.
          if ((e as { code?: number }).code !== 404) throw e;
          console.log(`No Storage bucket: nothing under ${prefix}`);
        }
      },
      // Any AI app the lifter connected loses its access too, even when a
      // delete above failed.
      revokeAccess: async (uid) => {
        await revokeAll(new FirestoreStore(db), uid);
      },
      // Its coach links end, and its invites and profile go.
      cleanUpCoachData: (uid) => cleanUpCoachData(new FirestoreStore(db), uid),
      // Its form-check usage counter goes too.
      cleanUpFormCheckUsage: (uid) => cleanUpFormCheckUsage(new FirestoreStore(db), uid),
    });
  });

/**
 * When Pro goes on sale, the app's FOUNDERS_OPENS ("2026-11-01"): from then
 * connecting an AI app needs Pro (src/mcp/pro.ts). Empty (the default)
 * keeps it free for everyone. Set in functions/.env.
 */
const proSalesOpens = defineString('PRO_SALES_OPENS', { default: '' });

/**
 * RevenueCat's secret API key (v1, read only is enough), to ask whether an
 * account has Pro. Created once with `firebase functions:secrets:set
 * REVENUECAT_SECRET_KEY`; a deploy fails until it exists.
 */
const revenueCatKey = defineSecret('REVENUECAT_SECRET_KEY');

/** The bundled exercise library, copied in by `npm run build`. */
let library: Exercise[] | undefined;

const loadLibrary = (): Exercise[] =>
  (library ??= bundledLibrary(JSON.parse(readFileSync(new URL('../data/exercises.json', import.meta.url), 'utf8'))));

/** The import's prompt (src/coach/import_prompt.ts), made once from the bundled library. */
let prompt: string | undefined;

const loadImportPrompt = (): string => (prompt ??= importPrompt(loadLibrary()));

/**
 * The MCP server for AI apps (Claude, ChatGPT, …): OAuth with a pairing code
 * from the app, then tools that read and write the lifter's routines in
 * their synced copy (src/mcp). Served from Hosting's origin through the
 * rewrites in firebase.json, so `/.well-known/…` sits at the root.
 * MCP_BASE_URL overrides the public origin.
 */
export const mcp = onRequest({ region: 'europe-west1', cors: false, maxInstances: 10, secrets: [revenueCatKey] }, async (req, res) => {
  const out = await handle(
    {
      method: req.method,
      path: req.path,
      query: Object.fromEntries(Object.entries(req.query).map(([k, v]) => [k, typeof v === 'string' ? v : undefined])),
      headers: Object.fromEntries(
        Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v]),
      ),
      body: req.rawBody?.toString('utf8') ?? '',
    },
    {
      store: new FirestoreStore(getFirestore()),
      library: loadLibrary(),
      base: process.env.MCP_BASE_URL ?? 'https://againgym.web.app',
      verifyIdToken: async (token) => {
        try {
          return (await getAuth().verifyIdToken(token)).uid;
        } catch {
          return null;
        }
      },
      pro: {
        opensAt: parseOpensAt(proSalesOpens.value()),
        isPro: (uid) => revenueCatPro(fetch, revenueCatKey.value(), uid, Date.now()),
      },
    },
  );
  res.status(out.status).set(out.headers).send(out.body);
});

/**
 * The coach REST API (src/coach): invites, preview, accept and end. Served
 * at /api/coach/** through Hosting's rewrite; the app calls it with the
 * account's Firebase ID token.
 */
export const coach = onRequest({ region: 'europe-west1', cors: false, maxInstances: 10 }, async (req, res) => {
  const out = await handleCoach(
    {
      method: req.method,
      path: req.path,
      query: Object.fromEntries(Object.entries(req.query).map(([k, v]) => [k, typeof v === 'string' ? v : undefined])),
      headers: Object.fromEntries(
        Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v]),
      ),
      body: req.rawBody?.toString('utf8') ?? '',
    },
    {
      store: new FirestoreStore(getFirestore()),
      verifyIdToken: async (token) => {
        try {
          return (await getAuth().verifyIdToken(token)).uid;
        } catch {
          return null;
        }
      },
      now: () => Date.now(),
      library: loadLibrary(),
      // Read with the Admin SDK so a client who is not linked yet can see it.
      readAvatar: async (uid, version) => {
        const file = getStorage().bucket().file(`users/${uid}/avatar/${version}.jpg`);
        try {
          return (await file.download())[0];
        } catch (e) {
          if ((e as { code?: number }).code === 404) return null;
          throw e;
        }
      },
    },
  );
  res.status(out.status).set(out.headers).send(out.body);
});

/**
 * Gemini's API key, for reading a coach's PDF (src/coach/gemini.ts). Created
 * once with `firebase functions:secrets:set GEMINI_API_KEY`; a deploy of
 * coachImport fails until it exists.
 */
const geminiKey = defineSecret('GEMINI_API_KEY');

/** The model that reads an imported PDF, set in functions/.env. Empty (the default) keeps imports off. */
const importModel = defineString('IMPORT_MODEL', { default: '' });

/** The model that reviews exercise form clips, set in functions/.env. Empty keeps form check off. */
const formCheckModel = defineString('FORM_CHECK_MODEL', { default: '' });

/**
 * A coach's PDF read by AI into a program (src/coach/import.ts): POST
 * /api/coach/import, rewritten by Hosting ahead of /api/coach/**. Its own
 * function for the memory, the time and the key. One request an instance:
 * the monthly allowance is counted after the model call, so parallel imports
 * can pass it by the calls in flight, at most maxInstances (coach.md §1.4).
 */
export const coachImport = onRequest(
  {
    region: 'europe-west1',
    cors: false,
    maxInstances: 5,
    concurrency: 1,
    memory: '1GiB',
    timeoutSeconds: 120,
    secrets: [geminiKey],
  },
  async (req, res) => {
    const model = importModel.value();
    const out = await handleImport(
      {
        method: req.method,
        path: req.path,
        query: Object.fromEntries(Object.entries(req.query).map(([k, v]) => [k, typeof v === 'string' ? v : undefined])),
        headers: Object.fromEntries(
          Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v]),
        ),
        body: req.rawBody?.toString('utf8') ?? '',
      },
      {
        store: new FirestoreStore(getFirestore()),
        reader: model === '' ? null : new GeminiPlanReader({ apiKey: geminiKey.value(), model, prompt: loadImportPrompt(), fetch }),
        library: loadLibrary(),
        now: () => Date.now(),
        pageCount: pdfPageCount,
        verifyIdToken: async (token) => {
          try {
            return (await getAuth().verifyIdToken(token)).uid;
          } catch {
            return null;
          }
        },
      },
    );
    res.status(out.status).set(out.headers).send(out.body);
  },
);

/**
 * AI exercise form critique (src/form/check.ts): POST /api/form/check.
 * One request per instance, 1 GiB for inline base64 MP4s up to 12 MB.
 */
export const formCheck = onRequest(
  {
    region: 'europe-west1',
    cors: false,
    maxInstances: 5,
    concurrency: 1,
    memory: '1GiB',
    timeoutSeconds: 120,
    secrets: [geminiKey],
  },
  async (req, res) => {
    const model = formCheckModel.value();
    const out = await handleFormCheck(
      {
        method: req.method,
        path: req.path,
        query: Object.fromEntries(Object.entries(req.query).map(([k, v]) => [k, typeof v === 'string' ? v : undefined])),
        headers: Object.fromEntries(
          Object.entries(req.headers).map(([k, v]) => [k, Array.isArray(v) ? v.join(', ') : v]),
        ),
        body: req.rawBody?.toString('utf8') ?? '',
      },
      {
        store: new FirestoreStore(getFirestore()),
        reviewer: model === '' ? null : new GeminiFormReviewer({ apiKey: geminiKey.value(), model, fetch }),
        now: () => Date.now(),
        verifyIdToken: async (token) => {
          try {
            return (await getAuth().verifyIdToken(token)).uid;
          } catch {
            return null;
          }
        },
      },
    );
    res.status(out.status).set(out.headers).send(out.body);
  },
);

/** What the push triggers send with: Firestore, FCM (Admin SDK) and the clock. */
function pushDeps(): PushDeps {
  return {
    store: new FirestoreStore(getFirestore()),
    messenger: {
      send: async (messages) => {
        if (messages.length === 0) return [];
        const out = await getMessaging().sendEach(messages.map(toFcm));
        return out.responses.map((r): SendResult => (r.success ? { ok: true } : { ok: false, code: r.error?.code ?? 'unknown' }));
      },
    },
    now: () => Date.now(),
  };
}

const coachTrigger = functions.region('europe-west1').firestore;

/** What unsharing writes and deletes with: Firestore, Storage and the clock. */
function mediaDeps(): MediaDeps {
  return {
    store: new FirestoreStore(getFirestore()),
    deleteFile: async (path) => {
      try {
        await getStorage().bucket().file(path).delete();
      } catch (e) {
        // Already gone (or never uploaded): nothing to delete.
        if ((e as { code?: number }).code !== 404) throw e;
      }
    },
    now: () => Date.now(),
  };
}

/**
 * A coach link accepted or ended: an ended link's shared photos are unshared
 * first (src/coach/photos.ts), then the other side hears it. Retried on failure: the
 * push claims and the unsharing are both idempotent, and a dropped delivery
 * would leave photos readable after the same link is made again.
 */
export const coachLinkPush = functions
  .region('europe-west1')
  .runWith({ failurePolicy: true })
  .firestore.document('coachLinks/{id}')
  .onWrite(async (change, context) => {
    const before = fromFirestore(change.before.data());
    const after = fromFirestore(change.after.data());
    // Unshare first, so privacy never waits on a push; a failure throws and the delivery retries.
    if (before?.status === 'active' && after?.status === 'ended' && typeof after.clientUid === 'string') {
      await unshareLink(mediaDeps(), context.params.id, after.clientUid);
    }
    await onLinkWritten(pushDeps(), context.params.id, before, after);
  });

/** A program a coach sent: the client hears it. */
export const coachProgramPush = coachTrigger.document('users/{uid}/coachPrograms/{id}').onCreate((snap, context) =>
  onProgramCreated(pushDeps(), context.params.uid, context.params.id, fromFirestore(snap.data()) ?? {}),
);

/** A client's finished workout or shared photos (the phone's event): the coach hears it. */
export const coachWorkoutPush = coachTrigger.document('users/{uid}/coachEvents/{id}').onCreate((snap, context) =>
  onCoachEvent(pushDeps(), context.params.uid, context.params.id, fromFirestore(snap.data()) ?? {}),
);

/** A check-in a coach asked for (or the weekly repeat made): the client hears it. */
export const coachCheckinRequestPush = coachTrigger.document('users/{uid}/checkinRequests/{id}').onCreate((snap, context) =>
  onCheckinRequestCreated(pushDeps(), context.params.uid, context.params.id, fromFirestore(snap.data()) ?? {}),
);

/** A client's check-in answering a request: the coach hears it. */
export const coachCheckinPush = coachTrigger.document('users/{uid}/checkins/{id}').onCreate((snap, context) =>
  onCheckinCreated(pushDeps(), context.params.uid, context.params.id, fromFirestore(snap.data()) ?? {}),
);

/** Weekly check-in repeats and two-day reminders (src/coach/triggers.ts). */
export const coachCheckinSchedule = onSchedule({ schedule: 'every 15 minutes', region: 'europe-west1', timeZone: 'UTC' }, async () => {
  await runCheckinSchedule(pushDeps(), Date.now());
});
