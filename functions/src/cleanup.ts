// What the account-deletion backstop removes (P9, p9d): every document under
// users/{uid}, the account's synced copy; every file under users/{uid}/ in
// Cloud Storage (progress-photo backup's images, audit C1); and every AI app's
// access to the account (the connector's tokens). The app deletes the first
// two itself when the lifter deletes the account (CloudDataEraser); this
// catches an Auth user deleted any other way (the Firebase console, an admin
// script, a deletion request by email) and a client erase that never finished.
//
// No Firebase import here, so it is tested with Node alone.

/** Deletes a document and everything under it (Firestore's recursiveDelete). */
export interface Deleter {
  recursiveDelete(path: string): Promise<void>;
  /** Deletes every Cloud Storage file whose name starts with [prefix]. */
  deleteFiles?(prefix: string): Promise<void>;
  /**
   * Revokes every AI app's access of [uid] (mcp_tokens, mcp_pairings,
   * mcp_codes, pro.ts's mcp_pro, and the routines an AI app deleted,
   * mcp_deleted: outside users/{uid}, so no delete above reaches them).
   */
  revokeAccess?(uid: string): Promise<void>;
  /**
   * The coach feature's data of [uid]: ends their links as coach and as client,
   * deletes their invites and profiles/{uid} (coach/links.ts).
   */
  cleanUpCoachData?(uid: string): Promise<void>;
  /** Deletes [uid]'s form_check_usage/{uid} quota document (form/check.ts). */
  cleanUpFormCheckUsage?(uid: string): Promise<void>;
}

/** Firestore's own limits on a document id; Firebase Auth uids fit them. */
const maxIdLength = 128;

/**
 * The account's root document, `users/{uid}`. Throws for a uid that isn't one
 * document id: empty, too long, holding a slash, or "." / "..", so no other
 * path can ever be deleted.
 */
export function userRoot(uid: string): string {
  if (typeof uid !== 'string' || uid.length === 0 || uid.length > maxIdLength) {
    throw new Error(`Not a user id: ${JSON.stringify(uid)}`);
  }
  if (uid.includes('/') || uid === '.' || uid === '..' || /^__.*__$/.test(uid)) {
    throw new Error(`Not a user id: ${JSON.stringify(uid)}`);
  }
  return `users/${uid}`;
}

/**
 * Deletes everything stored for [uid]. Safe to run twice: deleting what is
 * already gone does nothing. Returns the path it deleted.
 */
export async function cleanUpUser(
  uid: string,
  deleter: Deleter,
  log: (line: string) => void = console.log,
): Promise<string> {
  const path = userRoot(uid);
  try {
    await deleter.recursiveDelete(path);
    log(`Deleted ${path} and everything under it`);
    // After the documents, so a bucket that isn't there yet (store-setup.md
    // §8.1) never keeps them. The trailing slash: users/abc/ never matches
    // users/abcd/.
    if (deleter.deleteFiles) {
      await deleter.deleteFiles(`${path}/`);
      log(`Deleted the files under ${path}/`);
    }
  } finally {
    // Like the revoke below, whatever happened above: a deleted account never
    // stays linked to a coach or keeps an invite that works.
    try {
      if (deleter.cleanUpCoachData) {
        await deleter.cleanUpCoachData(uid);
        log(`Ended the coach links of ${uid} and deleted its invites and profile`);
      }
      if (deleter.cleanUpFormCheckUsage) {
        await deleter.cleanUpFormCheckUsage(uid);
        log(`Deleted form check usage for ${uid}`);
      }
    } finally {
      await revoke(uid, deleter, log);
    }
  }
  return path;
}

async function revoke(uid: string, deleter: Deleter, log: (line: string) => void): Promise<void> {
  // Whatever happened above: a failed delete is still reported, but the
  // deleted account's AI apps never keep a token that works.
  if (deleter.revokeAccess) {
    await deleter.revokeAccess(uid);
    log(`Revoked every AI app's access of ${uid}`);
  }
}
