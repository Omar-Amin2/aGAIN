// How an AI app (Claude, ChatGPT, any MCP client) gets the lifter's
// permission: OAuth 2.1 with PKCE, as the MCP authorization spec asks.
//
// - Discovery: the protected-resource metadata (RFC 9728) names this server
//   as its own authorization server (RFC 8414 metadata).
// - Clients register themselves (RFC 7591 dynamic registration, public
//   clients, no secret).
// - Sign-in is a pairing code from the app, not a password here: the lifter
//   opens AGAIN › Plan with AI › Connect an app, which asks
//   this server for a code with their Firebase ID token ([pair]), and types it
//   on the authorization page. So every sign-in method the app has (Apple,
//   Google, email) works, with no web sign-in to set up.
// - Tokens are random strings; only their SHA-256 is stored (`mcp_tokens`),
//   as are codes (`mcp_codes`, `mcp_pairings`) and clients (`mcp_clients`),
//   top-level collections the security rules let no app read.
// - Connecting is Pro once Pro is on sale; a connection made before keeps
//   working (pro.ts): each token keeps when its connection was made.

import { createHash, randomBytes, randomInt } from 'node:crypto';

import type { Data, Store } from './store.ts';

export const scope = 'routines';
const accessTtlSeconds = 3600;
const refreshTtlSeconds = 30 * 24 * 3600;
const codeTtlSeconds = 300;
export const pairingTtlSeconds = 600;

export class OAuthError extends Error {
  readonly error: string;
  readonly status: number;

  constructor(error: string, message: string, status = 400) {
    super(message);
    this.error = error;
    this.status = status;
  }
}

export const sha256 = (s: string) => createHash('sha256').update(s).digest('hex');
const token = () => randomBytes(32).toString('base64url');

export function protectedResourceMetadata(base: string): Data {
  return {
    resource: `${base}/mcp`,
    authorization_servers: [base],
    scopes_supported: [scope],
    bearer_methods_supported: ['header'],
    resource_name: 'AGAIN',
  };
}

export function authorizationServerMetadata(base: string): Data {
  return {
    issuer: base,
    authorization_endpoint: `${base}/oauth/authorize`,
    token_endpoint: `${base}/oauth/token`,
    registration_endpoint: `${base}/oauth/register`,
    scopes_supported: [scope],
    response_types_supported: ['code'],
    grant_types_supported: ['authorization_code', 'refresh_token'],
    code_challenge_methods_supported: ['S256'],
    token_endpoint_auth_methods_supported: ['none'],
  };
}

/**
 * Whether [uri] may receive codes: https, http on this machine only (a
 * desktop client's loopback), or an app's own scheme; never a scheme a
 * browser would run or read from (javascript:, data:, file:).
 */
export function allowedRedirect(uri: unknown): uri is string {
  if (typeof uri !== 'string' || uri.length > 2000) return false;
  let u: URL;
  try {
    u = new URL(uri);
  } catch {
    return false;
  }
  if (u.hash) return false;
  if (u.protocol === 'https:') return true;
  if (u.protocol === 'http:') return ['localhost', '127.0.0.1', '[::1]'].includes(u.hostname);
  return /^[a-z][a-z0-9+.-]*:$/.test(u.protocol) && !['javascript:', 'data:', 'file:', 'vbscript:', 'blob:'].includes(u.protocol);
}

export interface Client {
  clientId: string;
  clientName: string;
  redirectUris: string[];
}

/** RFC 7591: registers a public client. */
export async function register(store: Store, body: Data): Promise<Data> {
  const uris = body.redirect_uris;
  if (!Array.isArray(uris) || uris.length === 0 || uris.length > 10 || !uris.every(allowedRedirect)) {
    throw new OAuthError('invalid_redirect_uri', 'redirect_uris must be https (or loopback http) addresses');
  }
  const name = typeof body.client_name === 'string' && body.client_name.trim() ? body.client_name.trim().slice(0, 80) : 'An AI app';
  const clientId = token();
  await store.set(`mcp_clients/${clientId}`, { clientName: name, redirectUris: uris, createdAt: store.now() });
  return {
    client_id: clientId,
    client_id_issued_at: Math.floor(store.now() / 1000),
    client_name: name,
    redirect_uris: uris,
    grant_types: ['authorization_code', 'refresh_token'],
    response_types: ['code'],
    token_endpoint_auth_method: 'none',
  };
}

export async function client(store: Store, clientId: unknown): Promise<Client | null> {
  if (typeof clientId !== 'string' || !clientId || clientId.includes('/')) return null;
  const d = await store.get(`mcp_clients/${clientId}`);
  if (!d || !Array.isArray(d.redirectUris)) return null;
  return { clientId, clientName: String(d.clientName ?? 'An AI app'), redirectUris: d.redirectUris as string[] };
}

/** An authorization request's parameters, checked. */
export interface AuthRequest {
  client: Client;
  redirectUri: string;
  codeChallenge: string;
  state: string | null;
  scope: string;
}

/**
 * Checks /oauth/authorize's parameters. A bad client or redirect address is
 * shown on the page (never redirected to); anything else goes back to the
 * client as an OAuth error.
 */
export async function authRequest(store: Store, q: Record<string, string | undefined>): Promise<AuthRequest> {
  const c = await client(store, q.client_id);
  if (!c) throw new OAuthError('invalid_client', 'This app isn\'t registered. Start connecting again from the app you came from.');
  const redirectUri = q.redirect_uri ?? (c.redirectUris.length === 1 ? c.redirectUris[0] : undefined);
  if (!redirectUri || !c.redirectUris.includes(redirectUri)) {
    throw new OAuthError('invalid_request', 'The return address doesn\'t match the app\'s. Start connecting again.');
  }
  if (q.response_type !== 'code') throw new OAuthError('unsupported_response_type', 'Only response_type=code.');
  if (!q.code_challenge || q.code_challenge_method !== 'S256' || !/^[A-Za-z0-9_-]{43,128}$/.test(q.code_challenge)) {
    throw new OAuthError('invalid_request', 'PKCE with S256 is required.');
  }
  return { client: c, redirectUri, codeChallenge: q.code_challenge, state: q.state ?? null, scope };
}

/** A pairing code's characters: no 0/O, 1/I/L, so it reads and types cleanly. */
export const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/** "K7Q2-MPX4" without the dash, upper case, other characters dropped. */
export function normalizeCode(raw: unknown): string {
  return typeof raw === 'string' ? raw.toUpperCase().replace(/[^A-Z0-9]/g, '') : '';
}

/**
 * A pairing code for [uid] (the app asked with the lifter's ID token):
 * single use, for [pairingTtlSeconds]. Returned as "XXXX-XXXX".
 */
export async function pair(store: Store, uid: string): Promise<{ code: string; expires_in: number }> {
  const raw = Array.from({ length: 8 }, () => alphabet[randomInt(alphabet.length)]).join('');
  await store.set(`mcp_pairings/${sha256(raw)}`, { uid, expiresAt: store.now() + pairingTtlSeconds * 1000 });
  return { code: `${raw.slice(0, 4)}-${raw.slice(4)}`, expires_in: pairingTtlSeconds };
}

/**
 * Trades a pairing code for an authorization code for [req], used up either
 * way. Returns where to send the browser.
 */
export async function approve(store: Store, req: AuthRequest, pairingCode: unknown): Promise<string> {
  const key = normalizeCode(pairingCode);
  if (key.length !== 8) throw new OAuthError('access_denied', 'Type the 8-character code from the app.');
  const path = `mcp_pairings/${sha256(key)}`;
  const pairing = await store.get(path);
  if (!pairing || typeof pairing.uid !== 'string' || Number(pairing.expiresAt) < store.now()) {
    if (pairing) await store.delete(path);
    throw new OAuthError('access_denied', 'That code isn\'t right or has run out. Get a new one in the app.');
  }
  await store.delete(path);
  const code = token();
  await store.set(`mcp_codes/${sha256(code)}`, {
    uid: pairing.uid,
    clientId: req.client.clientId,
    redirectUri: req.redirectUri,
    codeChallenge: req.codeChallenge,
    expiresAt: store.now() + codeTtlSeconds * 1000,
  });
  const to = new URL(req.redirectUri);
  to.searchParams.set('code', code);
  if (req.state !== null) to.searchParams.set('state', req.state);
  return to.toString();
}

/**
 * A token pair. [connectedAt]: when the lifter connected this app, kept for
 * the record (Pro is checked on every use, whenever it connected: pro.ts; now, for a
 * code; the refreshed token's, kept through refreshes). Undefined for a
 * refresh token from before it was kept, which then carries none either.
 */
async function issue(store: Store, uid: string, clientId: string, connectedAt: number | undefined): Promise<Data> {
  const access = token();
  const refresh = token();
  const now = store.now();
  const since = connectedAt === undefined ? {} : { connectedAt };
  await store.set(`mcp_tokens/${sha256(access)}`, { kind: 'access', uid, clientId, expiresAt: now + accessTtlSeconds * 1000, ...since });
  await store.set(`mcp_tokens/${sha256(refresh)}`, { kind: 'refresh', uid, clientId, expiresAt: now + refreshTtlSeconds * 1000, ...since });
  return { access_token: access, token_type: 'Bearer', expires_in: accessTtlSeconds, refresh_token: refresh, scope };
}

/** /oauth/token: an authorization code (with its PKCE verifier) or a refresh token. */
export async function exchange(store: Store, body: Record<string, string | undefined>): Promise<Data> {
  if (body.grant_type === 'authorization_code') {
    const code = body.code ?? '';
    const path = `mcp_codes/${sha256(code)}`;
    const grant = code ? await store.get(path) : null;
    if (grant) await store.delete(path);
    if (!grant || Number(grant.expiresAt) < store.now()) throw new OAuthError('invalid_grant', 'The code is wrong or has run out.');
    if (body.client_id !== undefined && body.client_id !== grant.clientId) throw new OAuthError('invalid_grant', 'Another client\'s code.');
    if (body.redirect_uri !== undefined && body.redirect_uri !== grant.redirectUri) {
      throw new OAuthError('invalid_grant', 'The redirect_uri doesn\'t match.');
    }
    const verifier = body.code_verifier ?? '';
    if (createHash('sha256').update(verifier).digest('base64url') !== grant.codeChallenge) {
      throw new OAuthError('invalid_grant', 'The code_verifier doesn\'t match.');
    }
    return issue(store, String(grant.uid), String(grant.clientId), store.now());
  }
  if (body.grant_type === 'refresh_token') {
    const path = `mcp_tokens/${sha256(body.refresh_token ?? '')}`;
    const t = body.refresh_token ? await store.get(path) : null;
    if (t) await store.delete(path);
    if (!t || t.kind !== 'refresh' || Number(t.expiresAt) < store.now()) {
      throw new OAuthError('invalid_grant', 'The refresh token is wrong or has run out.');
    }
    if (body.client_id !== undefined && body.client_id !== t.clientId) throw new OAuthError('invalid_grant', 'Another client\'s token.');
    return issue(store, String(t.uid), String(t.clientId), typeof t.connectedAt === 'number' ? t.connectedAt : undefined);
  }
  throw new OAuthError('unsupported_grant_type', 'Only authorization_code and refresh_token.');
}

/**
 * The account an access token is for, or null. [connectedAt] is undefined for
 * a token from before connections kept their date.
 */
export async function bearer(
  store: Store,
  authorization: string | undefined,
): Promise<{ uid: string; clientId: string; connectedAt: number | undefined } | null> {
  const m = /^Bearer\s+(\S+)$/i.exec(authorization ?? '');
  if (!m) return null;
  const t = await store.get(`mcp_tokens/${sha256(m[1])}`);
  if (!t || t.kind !== 'access' || Number(t.expiresAt) < store.now() || typeof t.uid !== 'string') return null;
  return { uid: t.uid, clientId: String(t.clientId), connectedAt: typeof t.connectedAt === 'number' ? t.connectedAt : undefined };
}

/**
 * Every token and pairing code for [uid] (the account was deleted), what
 * pro.ts keeps about it, and the copies of routines deleted with the AI app
 * (routines.ts's mcp_deleted).
 */
export async function revokeAll(store: Store, uid: string): Promise<number> {
  let n = 0;
  for (const collection of ['mcp_tokens', 'mcp_pairings', 'mcp_codes', 'mcp_pro', 'mcp_deleted']) {
    for (const [id] of await store.query(collection, { where: [['uid', '==', uid]] })) {
      await store.delete(`${collection}/${id}`);
      n++;
    }
  }
  return n;
}

const escape = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

/**
 * The authorization page: what the app may do, and the box for the code
 * from AGAIN. [error] after a wrong code.
 */
export function authorizePage(req: AuthRequest, error?: string): string {
  const hidden = Object.entries({
    client_id: req.client.clientId,
    redirect_uri: req.redirectUri,
    response_type: 'code',
    code_challenge: req.codeChallenge,
    code_challenge_method: 'S256',
    state: req.state ?? '',
    scope: req.scope,
  })
    .map(([k, v]) => `<input type="hidden" name="${k}" value="${escape(v)}">`)
    .join('');
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Connect to AGAIN</title>
<style>
:root{color-scheme:light dark;--bg:#f4f2ee;--card:#fff;--text:#1b1b1b;--sub:#5d5a55;--line:#d8d4cc;--accent:#c62f2f;--err:#b3261e}
@media (prefers-color-scheme:dark){:root{--bg:#16181b;--card:#22252a;--text:#f2f2f2;--sub:#a9adb3;--line:#3a3e45;--accent:#e04848;--err:#ff8a80}}
body{margin:0;background:var(--bg);color:var(--text);font:16px/1.45 -apple-system,system-ui,sans-serif}
main{max-width:440px;margin:0 auto;padding:32px 16px}
.card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:24px}
h1{font-size:22px;margin:0 0 8px}p{margin:0 0 12px;color:var(--sub)}ul{margin:0 0 16px;padding-left:20px;color:var(--sub)}
ol{padding-left:20px;margin:0 0 16px}label{font-weight:600;display:block;margin-bottom:6px}
input[name=pairing_code]{box-sizing:border-box;width:100%;font:600 24px ui-monospace,monospace;letter-spacing:4px;text-align:center;text-transform:uppercase;padding:12px;border-radius:12px;border:1px solid var(--line);background:transparent;color:var(--text)}
button{margin-top:16px;width:100%;padding:14px;border:0;border-radius:12px;background:var(--accent);color:#fff;font:600 17px system-ui,sans-serif;cursor:pointer}
.err{color:var(--err);font-weight:600;margin:12px 0 0}
</style></head><body><main><div class="card">
<h1>Connect ${escape(req.client.clientName)} to AGAIN</h1>
<p>It will be able to:</p>
<ul><li>see your routines, programs, exercises and recent workouts</li><li>create routines, change them and move them into or out of programs, and rename programs</li><li>delete a routine, only after asking you, and put it back within 30 days</li></ul>
<p>It can't delete your workouts, programs or account. Your backup has to be on in the app.</p>
<ol><li>Open AGAIN on your phone.</li><li>Go to Settings › Plan with AI › Connect an app (or Routines › Create › Plan with AI). The code shows there.</li><li>Type the code here.</li></ol>
<form method="post" action="authorize">${hidden}
<label for="code">Code from the app</label>
<input id="code" name="pairing_code" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" maxlength="9" placeholder="XXXX-XXXX" required autofocus>
${error ? `<p class="err" role="alert">${escape(error)}</p>` : ''}
<button type="submit">Connect</button>
</form></div></main></body></html>`;
}

/** A page for a request that can't go back to the client (bad client or address). */
export function errorPage(message: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>AGAIN</title>
<style>:root{color-scheme:light dark}body{font:16px/1.45 system-ui,sans-serif;max-width:440px;margin:0 auto;padding:32px 16px}</style></head>
<body><h1>Can't connect</h1><p>${escape(message)}</p></body></html>`;
}
