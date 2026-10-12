// What the account-deletion backstop removes (P9, p9d): every document under
// users/{uid}, the account's synced copy. The app deletes it itself when the
// lifter deletes the account (CloudDataEraser); this catches an Auth user
// deleted any other way (the Firebase console, an admin script, a deletion
// request by email) and a client erase that never finished.
//
// No Firebase import here, so it is tested with Node alone.

/** Deletes a document and everything under it (Firestore's recursiveDelete). */
export interface Deleter {
  recursiveDelete(path: string): Promise<void>;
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
  await deleter.recursiveDelete(path);
  log(`Deleted ${path} and everything under it`);
  return path;
}
