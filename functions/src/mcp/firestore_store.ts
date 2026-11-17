// [Store] on Cloud Firestore with the Admin SDK (the function's own
// service account). Admin writes skip the security rules, so routines.ts
// writes only under users/{uid} for the uid an access token names, in the
// documents' own contract, and oauth.ts only its mcp_* collections.

import { FieldValue, type Firestore, Timestamp } from 'firebase-admin/firestore';

import { type Data, type Query, type Store, serverTime } from './store.ts';

export function toFirestore(data: Data, mergeFields?: string[]): Data {
  const out = Object.fromEntries(Object.entries(data).map(([k, v]) => [k, v === serverTime ? FieldValue.serverTimestamp() : v]));
  // As in the memory store, a merged field with no value is removed.
  for (const f of mergeFields ?? []) if (!(f in out)) out[f] = FieldValue.delete();
  return out;
}

/** A document's data as the [Store] gives it back: Timestamps become {millis}. */
export function fromFirestore(data: Data | undefined): Data | null {
  if (data === undefined) return null;
  return Object.fromEntries(Object.entries(data).map(([k, v]) => [k, v instanceof Timestamp ? { millis: v.toMillis() } : v]));
}

export class FirestoreStore implements Store {
  private readonly db: Firestore;

  constructor(db: Firestore) {
    this.db = db;
  }

  now(): number {
    return Date.now();
  }

  async get(path: string): Promise<Data | null> {
    return fromFirestore((await this.db.doc(path).get()).data());
  }

  async set(path: string, data: Data, mergeFields?: string[]): Promise<void> {
    await this.db.doc(path).set(toFirestore(data, mergeFields), mergeFields ? { mergeFields } : {});
  }

  async delete(path: string): Promise<void> {
    await this.db.doc(path).delete();
  }

  async query(collection: string, q: Query = {}): Promise<[string, Data][]> {
    let ref: FirebaseFirestore.Query = this.db.collection(collection);
    for (const [f, op, v] of q.where ?? []) ref = ref.where(f, op, v);
    if (q.orderBy) ref = ref.orderBy(q.orderBy[0], q.orderBy[1]);
    if (q.limit !== undefined) ref = ref.limit(q.limit);
    return (await ref.get()).docs.map((d) => [d.id, fromFirestore(d.data())!]);
  }

  transact<T>(body: Parameters<Store['transact']>[0]): Promise<T> {
    return this.db.runTransaction((t) =>
      body({
        get: async (path) => fromFirestore((await t.get(this.db.doc(path))).data()),
        query: async (collection, q = {}) => {
          let ref: FirebaseFirestore.Query = this.db.collection(collection);
          for (const [f, op, v] of q.where ?? []) ref = ref.where(f, op, v);
          if (q.orderBy) ref = ref.orderBy(q.orderBy[0], q.orderBy[1]);
          if (q.limit !== undefined) ref = ref.limit(q.limit);
          return (await t.get(ref)).docs.map((d) => [d.id, fromFirestore(d.data())!] as [string, Data]);
        },
        set: (path, data, mergeFields) => {
          t.set(this.db.doc(path), toFirestore(data, mergeFields), mergeFields ? { mergeFields } : {});
        },
      }),
    ) as Promise<T>;
  }
}
