// Photos a client shared with a coach, unshared when the link ends
// (index.ts's coachLinkPush runs [unshareLink] on active → ended). The
// client's phones learn it through their sync: with photo backup on the
// record stays (the image is the backup's) and only loses its mark; with it
// off the image and record existed only for the coach, so both go.

import { Account, put, touchHead } from '../mcp/routines.ts';
import type { Store } from '../mcp/store.ts';
import { clearEndedCheckinFields } from './checkins.ts';
import { coachDevice } from './programs.ts';

export interface MediaDeps {
  store: Store;
  /** Deletes a Cloud Storage object; one already gone is fine. */
  deleteFile(path: string): Promise<void>;
  now(): number;
}

/**
 * Unshares every photo record of [clientUid] shared with [linkId] and clears
 * the link's check-in fields. Answers how many photos it unshared; a second
 * run finds nothing.
 */
export async function unshareLink(deps: MediaDeps, linkId: string, clientUid: string): Promise<number> {
  const account = new Account(deps.store, clientUid);
  if ((await deps.store.get(`coachLinks/${linkId}`))?.status === 'active') {
    // A late run after the link was made again: unsharing anyway fails safe.
    console.warn(`unshareLink: ${linkId} is active again; unsharing its photos anyway`);
  }
  const dir = account.path('photos');
  const shared = { where: [['sharedWithLink', '==', linkId]] as [string, '==', unknown][] };
  const head = await deps.store.get(`users/${clientUid}`);
  const photosAt = (head?.consent as { photosAt?: unknown } | undefined)?.photosAt;
  let count = 0;

  if (typeof photosAt === 'number' && Number.isInteger(photosAt)) {
    count = await deps.store.transact(async (t) => {
      const records = (await t.query(dir, shared)).filter(([, d]) => d.deleted !== true);
      if (records.length === 0) return 0;
      // Explicit null: put merges only the fields it names.
      for (const [id, d] of records) put(t, `${dir}/${id}`, { sharedWithLink: null }, d, deps.now(), coachDevice);
      touchHead(t, account, coachDevice);
      return records.length;
    });
  } else {
    for (const [id] of await deps.store.query(dir, shared)) {
      await deps.deleteFile(`${dir}/${id}`);
      await deps.store.delete(`${dir}/${id}`);
      count++;
    }
  }

  await clearEndedCheckinFields(deps.store, linkId);
  return count;
}
