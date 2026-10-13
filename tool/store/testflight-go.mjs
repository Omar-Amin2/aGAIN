#!/usr/bin/env node
// Puts build 4 in front of TestFlight's "Public testers" group (13 Oct 2026):
// the beta review contact (copied from Motomart's), the public link, and the
// beta review submission. Run from aGAIN-dev:  node tool/store/testflight-go.mjs
// Uses the App Store Connect key in ~/.appstoreconnect/ (motomart.env +
// private_keys/AuthKey_<id>.p8).
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';

const APP = '6822027386';
const MOTOMART = '6815014075';
const BUILD = '5b39cb74-0427-4fb6-9f9c-36f3c2a226d0'; // 1.0.0 (4)
const GROUP = 'ed7bc86f-0189-493e-b89d-a7cb8ed8fcac'; // Public testers

const env = Object.fromEntries(
  readFileSync(`${homedir()}/.appstoreconnect/motomart.env`, 'utf8').split('\n')
    .filter((l) => /^\w+=/.test(l)).map((l) => [l.slice(0, l.indexOf('=')), l.slice(l.indexOf('=') + 1).trim()]),
);
const key = createPrivateKey(readFileSync(`${homedir()}/.appstoreconnect/private_keys/AuthKey_${env.ASC_KEY_ID}.p8`));
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const head = `${b64({ alg: 'ES256', kid: env.ASC_KEY_ID, typ: 'JWT' })}.${b64({ iss: env.ASC_ISSUER_ID, iat: now, exp: now + 900, aud: 'appstoreconnect-v1' })}`;
const jwt = `${head}.${sign('sha256', Buffer.from(head), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;

async function api(method, p, body) {
  const r = await fetch(`https://api.appstoreconnect.apple.com${p}`, {
    method,
    headers: { Authorization: `Bearer ${jwt}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await r.text();
  if (!r.ok) throw new Error(`${r.status} ${method} ${p}: ${text.slice(0, 400)}`);
  return text ? JSON.parse(text) : null;
}

// 1. Beta review contact, copied from Motomart's.
const m = (await api('GET', `/v1/apps/${MOTOMART}/betaAppReviewDetail`)).data.attributes;
const d = (await api('GET', `/v1/apps/${APP}/betaAppReviewDetail`)).data;
await api('PATCH', `/v1/betaAppReviewDetails/${d.id}`, { data: { type: 'betaAppReviewDetails', id: d.id, attributes: {
  contactFirstName: m.contactFirstName, contactLastName: m.contactLastName,
  contactPhone: m.contactPhone, contactEmail: m.contactEmail,
  demoAccountRequired: false,
  notes: 'No account or sign-in is needed: every feature works offline from the first launch. Optional backup '
    + '(Settings > Account & backup) signs in with Google or email. Pro is not on sale in this build.',
} } });
console.log('review contact set');

// 2. The public link (up to 200 testers, screenshots feedback on).
const g = await api('PATCH', `/v1/betaGroups/${GROUP}`, { data: { type: 'betaGroups', id: GROUP, attributes: {
  publicLinkEnabled: true, publicLinkLimitEnabled: true, publicLinkLimit: 200, feedbackEnabled: true,
} } });
console.log(`public link: ${g.data.attributes.publicLink}`);

// 3. Beta review.
const s = await api('POST', '/v1/betaAppReviewSubmissions', { data: { type: 'betaAppReviewSubmissions',
  relationships: { build: { data: { type: 'builds', id: BUILD } } } } });
console.log(`beta review: ${s.data.attributes.betaReviewState}`);
