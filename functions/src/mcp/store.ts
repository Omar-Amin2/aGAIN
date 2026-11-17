// Where the MCP server reads and writes: Firestore in the function
// (firestore_store.ts), a map here for the tests and the local dev server.
// Paths are Firestore paths: "users/u1/routines/r1".
//
// No Firebase import here, so it is tested with Node alone.

/** Stands for the server's clock in a write (FieldValue.serverTimestamp()). */
export const serverTime = Symbol('serverTime');

export type Data = Record<string, unknown>;

export interface Query {
  where?: [field: string, op: '==' | '<=', value: unknown][];
  orderBy?: [field: string, direction: 'asc' | 'desc'];
  limit?: number;
}

/** A server time's ms, as either store gives it back ({millis}); 0 for none. */
export const millis = (v: unknown): number =>
  typeof v === 'number' ? v : typeof (v as { millis?: unknown } | null)?.millis === 'number' ? (v as { millis: number }).millis : 0;

/** Reads and writes inside one transaction. */
export interface Txn {
  get(path: string): Promise<Data | null>;
  /** A collection's documents, as [id, data], read inside the transaction. */
  query(collection: string, q?: Query): Promise<[string, Data][]>;
  /** Replaces the document, or with [mergeFields] only those fields. */
  set(path: string, data: Data, mergeFields?: string[]): void;
}

export interface Store {
  get(path: string): Promise<Data | null>;
  set(path: string, data: Data, mergeFields?: string[]): Promise<void>;
  delete(path: string): Promise<void>;
  /** A collection's documents, as [id, data]. */
  query(collection: string, q?: Query): Promise<[string, Data][]>;
  /** Runs [body] as one transaction: every read before any write. */
  transact<T>(body: (t: Txn) => Promise<T>): Promise<T>;
  /** The server's time, in ms (what [serverTime] becomes). */
  now(): number;
}

/** A server time as the memory store keeps it (Firestore keeps a Timestamp). */
export interface MemoryTimestamp {
  millis: number;
}

/**
 * [Store] in memory. [serverTime] becomes a [MemoryTimestamp] of [clock],
 * which tests can move.
 */
export class MemoryStore implements Store {
  readonly docs = new Map<string, Data>();
  clock: () => number;

  constructor(clock: () => number = Date.now) {
    this.clock = clock;
  }

  now(): number {
    return this.clock();
  }

  async get(path: string): Promise<Data | null> {
    const d = this.docs.get(path);
    return d === undefined ? null : structuredClone(d);
  }

  async set(path: string, data: Data, mergeFields?: string[]): Promise<void> {
    this.write(path, data, mergeFields);
  }

  async delete(path: string): Promise<void> {
    this.docs.delete(path);
  }

  async query(collection: string, q: Query = {}): Promise<[string, Data][]> {
    const prefix = `${collection}/`;
    let rows: [string, Data][] = [];
    for (const [path, data] of this.docs) {
      if (!path.startsWith(prefix) || path.slice(prefix.length).includes('/')) continue;
      if ((q.where ?? []).every(([f, op, v]) =>
          op === '<=' ? typeof data[f] === 'number' && typeof v === 'number' && data[f] <= v : data[f] === v,
        )) rows.push([path.slice(prefix.length), structuredClone(data)]);
    }
    if (q.orderBy) {
      const [f, dir] = q.orderBy;
      const key = (d: Data) => {
        const v = d[f];
        return typeof v === 'number' ? v : (v as MemoryTimestamp | undefined)?.millis ?? 0;
      };
      rows.sort((a, b) => (dir === 'asc' ? 1 : -1) * (key(a[1]) - key(b[1])));
    }
    if (q.limit !== undefined) rows = rows.slice(0, q.limit);
    return rows;
  }

  async transact<T>(body: (t: Txn) => Promise<T>): Promise<T> {
    const writes: [string, Data, string[] | undefined][] = [];
    const result = await body({
      get: (path) => this.get(path),
      query: (collection, q) => this.query(collection, q),
      set: (path, data, mergeFields) => {
        writes.push([path, data, mergeFields]);
      },
    });
    for (const [path, data, mergeFields] of writes) this.write(path, data, mergeFields);
    return result;
  }

  private write(path: string, data: Data, mergeFields?: string[]): void {
    const stamped = Object.fromEntries(
      Object.entries(data).map(([k, v]) => [k, v === serverTime ? { millis: this.clock() } : structuredClone(v)]),
    );
    if (mergeFields === undefined) {
      this.docs.set(path, stamped);
      return;
    }
    const merged = { ...(this.docs.get(path) ?? {}) };
    for (const f of mergeFields) {
      if (f in stamped) merged[f] = stamped[f];
      else delete merged[f];
    }
    this.docs.set(path, merged);
  }
}
