// The sync-health report's arithmetic (P9, p9d; money.md §3.11), with no
// Firebase import so it is tested with Node alone.
//
// Each phone writes users/{uid}/meta/device_{installId} now and then:
//   lastSyncAt          ms, the phone's clock at its last sync
//   appVersion          "1.0.0+1"
//   pendingCount        changes waiting to upload
//   oldestPendingAgeSec how long the oldest of them has waited
//   parkedCount         records the server refused (never silently dropped)

/** The beta's bar for charging (manual-steps.md, P9): 99% under a day. */
export const stuckAfterSec = 86400;

/** A phone silent this long with changes waiting is worth a look. */
export const silentAfterMs = 7 * 24 * 3600 * 1000;

/**
 * One row per phone from [docs] (`{uid, id, data}`, the meta documents), with
 * its flags, the worst first. Documents that aren't a phone's health are
 * skipped.
 */
export function summarize(docs, now = Date.now()) {
  const rows = [];
  for (const { uid, id, data } of docs) {
    if (!id.startsWith('device_') || data == null || data.deleted === true) continue;
    const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : 0);
    const lastSyncAt = typeof data.lastSyncAt === 'number' ? data.lastSyncAt : null;
    const row = {
      uid,
      device: id.slice('device_'.length),
      appVersion: typeof data.appVersion === 'string' ? data.appVersion : '?',
      lastSyncAgoSec: lastSyncAt == null ? null : Math.max(0, Math.round((now - lastSyncAt) / 1000)),
      pending: num(data.pendingCount),
      oldestPendingAgeSec: num(data.oldestPendingAgeSec),
      parked: num(data.parkedCount),
    };
    row.flags = [
      ...(row.parked > 0 ? ['parked'] : []),
      ...(row.oldestPendingAgeSec >= stuckAfterSec ? ['stuck'] : []),
      ...(row.pending > 0 && (lastSyncAt == null || now - lastSyncAt >= silentAfterMs) ? ['silent'] : []),
    ];
    rows.push(row);
  }
  return rows.sort((a, b) =>
    b.flags.length - a.flags.length || b.parked - a.parked || b.oldestPendingAgeSec - a.oldestPendingAgeSec);
}

/** The beta's numbers: phones, share under a day's lag, parked total. */
export function totals(rows) {
  const phones = rows.length;
  const underADay = rows.filter((r) => r.oldestPendingAgeSec < stuckAfterSec).length;
  return {
    phones,
    users: new Set(rows.map((r) => r.uid)).size,
    underADayShare: phones === 0 ? 1 : underADay / phones,
    parked: rows.reduce((n, r) => n + r.parked, 0),
    meetsBar: phones > 0 && underADay / phones >= 0.99 && rows.every((r) => r.parked === 0),
  };
}

/** "3 h", "2 d", "45 s"; "never" for null. */
export function age(sec) {
  if (sec == null) return 'never';
  if (sec < 60) return `${sec} s`;
  if (sec < 3600) return `${Math.floor(sec / 60)} min`;
  if (sec < 86400) return `${Math.floor(sec / 3600)} h`;
  return `${Math.floor(sec / 86400)} d`;
}

/** The report as text, uids shortened (it may be pasted in a chat). */
export function render(rows, now = Date.now()) {
  const t = totals(rows);
  const lines = [
    `Sync health, ${new Date(now).toISOString()}`,
    `${t.phones} phones, ${t.users} accounts; ${(t.underADayShare * 100).toFixed(1)}% under a day behind; ` +
      `${t.parked} parked. Bar for charging: ${t.meetsBar ? 'met' : 'not met'}.`,
    '',
    'account   phone     version    last sync  waiting  oldest  parked  flags',
  ];
  for (const r of rows) {
    lines.push([
      r.uid.slice(0, 8).padEnd(9),
      r.device.slice(0, 8).padEnd(9),
      r.appVersion.padEnd(10),
      age(r.lastSyncAgoSec).padEnd(10),
      String(r.pending).padEnd(8),
      age(r.oldestPendingAgeSec).padEnd(7),
      String(r.parked).padEnd(7),
      r.flags.join(','),
    ].join(' '));
  }
  return lines.join('\n');
}
