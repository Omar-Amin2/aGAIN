import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { age, render, summarize, totals } from '../summarize.mjs';

const fixture = JSON.parse(readFileSync(new URL('./fixture.json', import.meta.url), 'utf8'));
const now = 1791786000000;

test('one row per phone, the worst first; other meta documents skipped', () => {
  const rows = summarize(fixture, now);
  assert.deepEqual(rows.map((r) => r.device), ['phone-2', 'tablet', 'phone-1'], 'most flags first');
  assert.deepEqual(rows[0].flags, ['stuck', 'silent'], 'two days waiting, nine days quiet');
  assert.deepEqual(rows[1].flags, ['parked']);
  assert.deepEqual(rows[2].flags, []);
  assert.equal(rows[2].lastSyncAgoSec, 86000);
});

test("the beta's bar: 99% under a day and nothing parked", () => {
  const t = totals(summarize(fixture, now));
  assert.equal(t.phones, 3);
  assert.equal(t.users, 2);
  assert.equal(t.parked, 2);
  assert.equal(t.meetsBar, false);
  const healthy = fixture.filter((d) => d.id === 'device_phone-1');
  assert.equal(totals(summarize(healthy, now)).meetsBar, true);
  assert.equal(totals([]).meetsBar, false, 'no phones proves nothing');
});

test('a tombstoned or half-written health document is read safely', () => {
  const rows = summarize([
    { uid: 'u', id: 'device_x', data: { deleted: true } },
    { uid: 'u', id: 'device_y', data: { pendingCount: 'many' } },
  ], now);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].lastSyncAgoSec, null);
  assert.equal(rows[0].pending, 0);
});

test('ages read as a person would say them', () => {
  assert.deepEqual([age(null), age(45), age(600), age(7200), age(172800)], ['never', '45 s', '10 min', '2 h', '2 d']);
});

test('the report shortens uids and says whether the bar is met', () => {
  const text = render(summarize(fixture, now), now);
  assert.match(text, /3 phones, 2 accounts/);
  assert.match(text, /Bar for charging: not met/);
  assert.doesNotMatch(text, /user-aaaaaaaa/, 'uids are cut to 8 characters');
});

test('the script runs dry with no Firebase and no credentials', () => {
  const script = fileURLToPath(new URL('../sync_health.mjs', import.meta.url));
  const fixturePath = fileURLToPath(new URL('./fixture.json', import.meta.url));
  const out = execFileSync(process.execPath, [script, '--dry-run', fixturePath], { encoding: 'utf8' });
  assert.match(out, /Sync health, /);
  assert.match(out, /tablet/);
});
