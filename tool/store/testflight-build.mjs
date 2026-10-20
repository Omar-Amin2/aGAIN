#!/usr/bin/env node
// Puts a processed build in front of TestFlight's "Public testers": its What
// to Test (docs/release/testflight-<n>.txt), the group, and beta review.
// Run from AGAIN-dev once App Store Connect has processed the upload:
//
//   node tool/store/testflight-build.mjs 6
//
// The review contact and the public link were set up with build 4
// (testflight-go.mjs). Uses the key in ~/.appstoreconnect/.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';

const APP = '6822027386';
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

const number = process.argv[2];
if (!number) throw new Error('usage: node tool/store/testflight-build.mjs <build number>');
const notes = readFileSync(new URL(`../../docs/release/testflight-${number}.txt`, import.meta.url), 'utf8').trim();

const builds = (await api('GET', `/v1/builds?filter[app]=${APP}&filter[version]=${number}&include=buildBetaDetail`)).data;
if (!builds.length) throw new Error(`build ${number} isn't on App Store Connect yet (still uploading or processing?)`);
const build = builds[0];
if (build.attributes.processingState !== 'VALID') throw new Error(`build ${number} is ${build.attributes.processingState}; try again when it is VALID`);

// What to Test, in the build's English localization.
const locs = (await api('GET', `/v1/builds/${build.id}/betaBuildLocalizations`)).data;
const en = locs.find((l) => l.attributes.locale.startsWith('en'));
if (en) {
  await api('PATCH', `/v1/betaBuildLocalizations/${en.id}`, { data: { type: 'betaBuildLocalizations', id: en.id, attributes: { whatsNew: notes } } });
} else {
  await api('POST', '/v1/betaBuildLocalizations', { data: { type: 'betaBuildLocalizations', attributes: { locale: 'en-US', whatsNew: notes },
    relationships: { build: { data: { type: 'builds', id: build.id } } } } });
}
console.log('what to test set');

await api('POST', `/v1/betaGroups/${GROUP}/relationships/builds`, { data: [{ type: 'builds', id: build.id }] });
console.log('added to Public testers');

try {
  const s = await api('POST', '/v1/betaAppReviewSubmissions', { data: { type: 'betaAppReviewSubmissions',
    relationships: { build: { data: { type: 'builds', id: build.id } } } } });
  console.log(`beta review: ${s.data.attributes.betaReviewState}`);
} catch (e) {
  // One build waits in beta review at a time; build 4 may still be there.
  console.log(`beta review not submitted: ${e.message}`);
}
