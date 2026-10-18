// Connecting an AI app is Pro (owner, 18 Oct: Plan with AI's "Connect an
// app" is Pro, its Copy & paste stays free), checked here as well as in the
// app, so a free account can't connect by calling the server itself.
//
// - Until Pro goes on sale ([ProCheck.opensAt] unset or still ahead) it is
//   free, like the app's other early-access Pro features.
// - Grandfathered: an account that connected an AI app before then keeps
//   connecting and using it without Pro, for good (nothing a lifter set up
//   is taken away). Each token carries when its connection was made
//   (`connectedAt`, kept through refreshes; tokens from before this check
//   have none and count as early), and the account gets an `mcp_early/{uid}`
//   marker, so reconnecting later (a refresh token runs out after 30 unused
//   days) works too.
// - Otherwise Pro is RevenueCat's `pro` entitlement for the account: the app
//   logs in to RevenueCat with the Firebase uid (ProController.setUser), so
//   the server asks RevenueCat's REST API with its secret key, never trusting
//   anything the phone wrote. A yes is cached in `mcp_pro/{uid}` for
//   [freshMs] (a no is asked again each time); when RevenueCat can't be
//   reached, a cached answer up to [staleMs] old stands in.

import type { Store } from './store.ts';

export interface ProCheck {
  /** When connecting starts needing Pro (ms), or null while Pro isn't on sale. */
  opensAt: number | null;

  /** Whether [uid] has Pro now, or null when that couldn't be found out. */
  isPro(uid: string): Promise<boolean | null>;
}

export type Access = 'ok' | 'pro_required' | 'unknown';

/** What a free account is told, in the app's sign-in page and by the AI app. */
export const proRequiredMessage =
  'Connecting an AI app is part of aGAIN Pro. Get Pro in the app (Settings › Pro), then try again. ' +
  'Copy & paste in Plan with AI stays free.';

export const unknownMessage = 'Couldn\'t check your Pro just now. Try again in a minute.';

const freshMs = 10 * 60_000;
const staleMs = 7 * 86_400_000;

/** The date Pro goes on sale ("2026-11-01" or a full ISO time), or null. */
export function parseOpensAt(raw: string | undefined): number | null {
  if (!raw?.trim()) return null;
  const ms = Date.parse(raw.trim());
  return Number.isNaN(ms) ? null : ms;
}

/** Whether connecting is still free for everyone. */
export function earlyAccess(store: Store, check: ProCheck | undefined): boolean {
  return !check || check.opensAt === null || store.now() < check.opensAt;
}

/** Marks [uid] as having connected during early access, once. */
export async function markEarly(store: Store, uid: string): Promise<void> {
  if (!(await store.get(`mcp_early/${uid}`))) await store.set(`mcp_early/${uid}`, { uid, since: store.now() });
}

/**
 * Whether [uid] may connect or use a connection. [connectedAt] is the
 * connection in use (a token's), undefined for one from before this check;
 * null when there is none yet (asking for a pairing code).
 */
export async function access(store: Store, check: ProCheck | undefined, uid: string, connectedAt: number | undefined | null): Promise<Access> {
  if (earlyAccess(store, check)) return 'ok';
  const opensAt = check!.opensAt!;
  if (connectedAt !== null && (connectedAt === undefined || connectedAt < opensAt)) {
    await markEarly(store, uid);
    return 'ok';
  }
  if (await store.get(`mcp_early/${uid}`)) return 'ok';
  if (connectedAt === null && (await connectedEarly(store, uid, opensAt))) {
    await markEarly(store, uid);
    return 'ok';
  }
  const pro = await cachedPro(store, check!, uid);
  return pro === null ? 'unknown' : pro ? 'ok' : 'pro_required';
}

/** A token of [uid] from a connection made before [opensAt] (or before this check). */
async function connectedEarly(store: Store, uid: string, opensAt: number): Promise<boolean> {
  return (await store.query('mcp_tokens', { where: [['uid', '==', uid]] })).some(([, t]) => {
    const at = t.connectedAt;
    return typeof at !== 'number' || at < opensAt;
  });
}

async function cachedPro(store: Store, check: ProCheck, uid: string): Promise<boolean | null> {
  const path = `mcp_pro/${uid}`;
  const cached = await store.get(path);
  const age = cached ? store.now() - Number(cached.checkedAt) : Infinity;
  // Only a yes is reused while fresh: a lifter who just bought Pro is let in
  // on their next try, not ten minutes later.
  if (cached?.pro === true && age < freshMs) return true;
  const pro = await check.isPro(uid);
  if (pro === null) return cached && age < staleMs ? cached.pro === true : null;
  await store.set(path, { uid, pro, checkedAt: store.now() });
  return pro;
}

/** The slice of `fetch` [revenueCatPro] uses. */
export type Fetch = (url: string, init: { headers: Record<string, string> }) => Promise<{ status: number; json(): Promise<unknown> }>;

/**
 * Whether RevenueCat's customer [uid] has the active [entitlement] (`pro`):
 * no expiry (lifetime), an expiry ahead, or in a billing grace period. Null
 * without a [secretKey] or when RevenueCat can't answer. Uses the REST API's
 * `GET /v1/subscribers/{id}`.
 */
export async function revenueCatPro(
  fetch: Fetch,
  secretKey: string | undefined,
  uid: string,
  now: number,
  entitlement = 'pro',
): Promise<boolean | null> {
  if (!secretKey) return null;
  try {
    const res = await fetch(`https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(uid)}`, {
      headers: { authorization: `Bearer ${secretKey}`, accept: 'application/json' },
    });
    if (res.status !== 200) return null;
    const body = (await res.json()) as { subscriber?: { entitlements?: Record<string, { expires_date?: string | null; grace_period_expires_date?: string | null }> } };
    const e = body.subscriber?.entitlements?.[entitlement];
    if (!e) return false;
    const until = (s: string | null | undefined) => (s ? Date.parse(s) : NaN);
    return e.expires_date == null || until(e.expires_date) > now || until(e.grace_period_expires_date) > now;
  } catch {
    return null;
  }
}
