#!/usr/bin/env node
// Sync-health report (P9, p9d; money.md §3.11): reads every phone's
// users/{uid}/meta/device_* document and prints who is behind. Read-only:
// it never writes to Firestore.
//
//   SYNC_HEALTH_CREDENTIALS=/path/to/service-account.json node sync_health.mjs
//   node sync_health.mjs --dry-run test/fixture.json    (no Firebase at all)
//
// The service-account key is a file outside the repo (never commit it): make
// one in the Firebase console › Project settings › Service accounts, with
// read access to Firestore only (roles/datastore.viewer).
import { readFileSync } from 'node:fs';

import { render, summarize } from './summarize.mjs';

async function readFirestore(credentialsPath) {
  // Only for a real run, so the dry run needs no packages.
  const { initializeApp, cert } = await import('firebase-admin/app');
  const { getFirestore } = await import('firebase-admin/firestore');
  const key = JSON.parse(readFileSync(credentialsPath, 'utf8'));
  initializeApp({ credential: cert(key), projectId: key.project_id });
  const snap = await getFirestore().collectionGroup('meta').get();
  return snap.docs.map((d) => ({ uid: d.ref.parent.parent?.id ?? '?', id: d.id, data: d.data() }));
}

async function main(argv) {
  const dry = argv.indexOf('--dry-run');
  let docs;
  if (dry >= 0) {
    docs = JSON.parse(readFileSync(argv[dry + 1], 'utf8'));
  } else {
    const path = process.env.SYNC_HEALTH_CREDENTIALS;
    if (!path) {
      console.error('Set SYNC_HEALTH_CREDENTIALS to a service-account JSON file, or pass --dry-run <file>.');
      process.exit(2);
    }
    docs = await readFirestore(path);
  }
  console.log(render(summarize(docs)));
}

main(process.argv.slice(2)).catch((e) => {
  console.error(e);
  process.exit(1);
});
