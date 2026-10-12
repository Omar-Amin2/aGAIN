// Cloud Functions for Workout Tracker (P9, p9d). Source only: nothing here is
// deployed until Omar runs the deploy in docs/plan/manual-steps.md (Blaze
// plan needed).
import * as functions from 'firebase-functions/v1';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';

import { cleanUpUser } from './cleanup.js';

initializeApp();

/**
 * When a Firebase Auth user is deleted, however it happened, their synced
 * copy goes too (users/{uid}/**). Same region family as the database (eur3).
 */
export const deleteUserData = functions
  .region('europe-west1')
  .auth.user()
  .onDelete(async (user) => {
    const db = getFirestore();
    await cleanUpUser(user.uid, {
      recursiveDelete: (path) => db.recursiveDelete(db.doc(path)),
    });
  });
