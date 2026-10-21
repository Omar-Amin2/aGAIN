// The MCP server over Streamable HTTP, stateless: each POST to /mcp is one
// JSON-RPC message (or a batch, for 2025-03-26 clients) answered with JSON;
// no SSE stream and no session id, which the spec allows. Plus the OAuth
// endpoints (oauth.ts). Framework-free: [handle] takes a plain request, so
// the Cloud Function (index.ts) and the local dev server (dev.ts) both wrap
// it.

import type { Exercise } from './library.ts';
import {
  OAuthError,
  approve,
  authRequest,
  authorizationServerMetadata,
  authorizePage,
  bearer,
  errorPage,
  exchange,
  pair,
  protectedResourceMetadata,
  register,
} from './oauth.ts';
import { type Access, type ProCheck, access, proRequiredMessage, unknownMessage } from './pro.ts';
import { Account, ToolError } from './routines.ts';
import type { Data, Store } from './store.ts';
import { tools } from './tools.ts';

export const protocolVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

export interface Request {
  method: string;
  /** The path, without the query: "/mcp", "/oauth/token". */
  path: string;
  query: Record<string, string | undefined>;
  headers: Record<string, string | undefined>;
  /** The raw body. */
  body: string;
}

export interface Response {
  status: number;
  headers: Record<string, string>;
  body: string;
}

export interface Deps {
  store: Store;
  library: Exercise[];
  /** The public origin: "https://againgym.web.app". */
  base: string;
  /** The uid of a Firebase ID token, or null (firebase-admin's verifyIdToken). */
  verifyIdToken(token: string): Promise<string | null>;
  /**
   * Who may connect once Pro is on sale (pro.ts). Without it connecting
   * stays free, as before Pro (the local dev server).
   */
  pro?: ProCheck;
}

const json = (status: number, body: unknown, headers: Record<string, string> = {}): Response => ({
  status,
  headers: { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers },
  body: JSON.stringify(body),
});

const html = (status: number, body: string, headers: Record<string, string> = {}): Response => ({
  status,
  headers: {
    'content-type': 'text/html; charset=utf-8',
    'cache-control': 'no-store',
    // The page can't be framed (clickjacking the Connect button).
    'x-frame-options': 'DENY',
    // No form-action: Chrome applies it to the redirect after Connect, which
    // may go to a desktop app's own scheme.
    'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'",
    ...headers,
  },
  body,
});

/** Reads a form or JSON body. */
function fields(req: Request): Record<string, string | undefined> {
  const type = req.headers['content-type'] ?? '';
  if (type.includes('application/json')) {
    try {
      const v = JSON.parse(req.body || '{}');
      return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, typeof x === 'string' ? x : undefined]));
    } catch {
      return {};
    }
  }
  return Object.fromEntries(new URLSearchParams(req.body));
}

function oauthError(e: unknown): Response {
  if (e instanceof OAuthError) return json(e.status, { error: e.error, error_description: e.message });
  throw e;
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  const { store, base } = deps;
  const path = req.path.replace(/\/+$/, '') || '/';
  const cors = { 'access-control-allow-origin': '*' };
  if (req.method === 'OPTIONS') {
    return {
      status: 204,
      headers: {
        ...cors,
        'access-control-allow-methods': 'GET, POST, OPTIONS',
        'access-control-allow-headers': 'authorization, content-type, mcp-protocol-version',
      },
      body: '',
    };
  }
  if (path.startsWith('/.well-known/oauth-protected-resource')) {
    return json(200, protectedResourceMetadata(base), cors);
  }
  if (path.startsWith('/.well-known/oauth-authorization-server')) {
    return json(200, authorizationServerMetadata(base), cors);
  }
  try {
    if (path === '/oauth/register' && req.method === 'POST') {
      let body: Data = {};
      try {
        body = JSON.parse(req.body || '{}');
      } catch {
        throw new OAuthError('invalid_client_metadata', 'The body is not JSON.');
      }
      return json(201, await register(store, body), cors);
    }
    if (path === '/oauth/token' && req.method === 'POST') {
      return json(200, await exchange(store, fields(req)), cors);
    }
    if (path === '/oauth/pair' && req.method === 'POST') {
      // The app, with the lifter's Firebase ID token.
      const m = /^Bearer\s+(\S+)$/i.exec(req.headers.authorization ?? '');
      const uid = m ? await deps.verifyIdToken(m[1]) : null;
      if (!uid) throw new OAuthError('invalid_token', 'Sign in again in the app.', 401);
      try {
        await new Account(store, uid).requireBackup();
      } catch (e) {
        if (e instanceof ToolError) throw new OAuthError('backup_off', e.message, 403);
        throw e;
      }
      // Pro, once Pro is on sale. The app shows Pro for 402.
      const allowed = await access(store, deps.pro, uid);
      if (allowed === 'pro_required') throw new OAuthError('pro_required', proRequiredMessage, 402);
      if (allowed === 'unknown') throw new OAuthError('pro_unknown', unknownMessage, 503);
      return json(200, await pair(store, uid));
    }
  } catch (e) {
    return oauthError(e);
  }
  if (path === '/oauth/authorize' && (req.method === 'GET' || req.method === 'POST')) {
    const params = req.method === 'GET' ? req.query : fields(req);
    let auth;
    try {
      auth = await authRequest(store, params);
    } catch (e) {
      if (e instanceof OAuthError) return html(400, errorPage(e.message));
      throw e;
    }
    if (req.method === 'GET') return html(200, authorizePage(auth));
    try {
      return { status: 302, headers: { location: await approve(store, auth, params.pairing_code), 'cache-control': 'no-store' }, body: '' };
    } catch (e) {
      if (e instanceof OAuthError) return html(400, authorizePage(auth, e.message));
      throw e;
    }
  }
  if (path === '/mcp') {
    if (req.method !== 'POST') return { status: 405, headers: { allow: 'POST', ...cors }, body: '' };
    const who = await bearer(store, req.headers.authorization);
    if (!who) {
      return json(
        401,
        { error: 'invalid_token', error_description: 'Connect with AGAIN first.' },
        {
          ...cors,
          'www-authenticate': `Bearer resource_metadata="${base}/.well-known/oauth-protected-resource", scope="routines"${req.headers.authorization ? ', error="invalid_token"' : ''}`,
        },
      );
    }
    let message: unknown;
    try {
      message = JSON.parse(req.body);
    } catch {
      return json(400, rpcError(null, -32700, 'Parse error'), cors);
    }
    const account = new Account(store, who.uid);
    // Asked once per request, by the first tool call.
    let allowed: Promise<Access> | undefined;
    const gate = () => (allowed ??= access(store, deps.pro, who.uid));
    if (Array.isArray(message)) {
      const answers = (await Promise.all(message.map((m) => rpc(m, account, deps, gate)))).filter((a) => a !== null);
      return answers.length ? json(200, answers, cors) : { status: 202, headers: cors, body: '' };
    }
    const answer = await rpc(message, account, deps, gate);
    return answer === null ? { status: 202, headers: cors, body: '' } : json(200, answer, cors);
  }
  return json(404, { error: 'not_found' });
}

function rpcError(id: unknown, code: number, message: string): Data {
  return { jsonrpc: '2.0', id: id ?? null, error: { code, message } };
}

/**
 * One JSON-RPC message: its response, or null for a notification. A tool
 * call without Pro ([gate]) answers with why, for the AI app to pass on;
 * initialize and the tool list still work, so the app shows the connector.
 */
async function rpc(message: unknown, account: Account, deps: Deps, gate: () => Promise<Access>): Promise<Data | null> {
  const m = message as { jsonrpc?: unknown; id?: unknown; method?: unknown; params?: Data };
  if (typeof m !== 'object' || m === null || m.jsonrpc !== '2.0' || typeof m.method !== 'string') {
    return rpcError(m?.id, -32600, 'Invalid request');
  }
  if (m.id === undefined) return null; // a notification (initialized, cancelled)
  const ok = (result: Data) => ({ jsonrpc: '2.0', id: m.id, result });
  switch (m.method) {
    case 'initialize': {
      const asked = m.params?.protocolVersion;
      return ok({
        protocolVersion: typeof asked === 'string' && protocolVersions.includes(asked) ? asked : protocolVersions[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: 'workout-tracker', title: 'AGAIN', version: '1.0.0' },
        instructions:
          'Plans and edits the lifter\'s AGAIN routines. Search exercises first and use their ids. ' +
          'Leave weights out unless asked: the app fills them from the lifter\'s history. A whole plan is one ' +
          'create_routine per training day, in one folder. To tidy a plan, move_routine puts routines into a ' +
          'program (list_programs) at a day or takes them out, and rename_program renames one. delete_routine ' +
          'deletes from every phone: name the routines to the lifter and call it only after they confirm; ' +
          'restore_routine puts one back for 30 days. ' +
          'Changes reach the phone on its next sync.',
      });
    }
    case 'ping':
      return ok({});
    case 'tools/list':
      return ok({
        tools: tools.map(({ name, title, description, inputSchema, annotations }) => ({ name, title, description, inputSchema, annotations })),
      });
    case 'tools/call': {
      const tool = tools.find((t) => t.name === m.params?.name);
      if (!tool) return rpcError(m.id, -32602, `Unknown tool: ${String(m.params?.name)}`);
      const allowed = await gate();
      if (allowed !== 'ok') {
        return ok({ content: [{ type: 'text', text: allowed === 'pro_required' ? proRequiredMessage : unknownMessage }], isError: true });
      }
      const args = (m.params?.arguments ?? {}) as Data;
      try {
        const result = await tool.run(account, typeof args === 'object' && args !== null ? args : {}, deps.library);
        return ok({ content: [{ type: 'text', text: JSON.stringify(result, null, 2) }], structuredContent: result });
      } catch (e) {
        if (e instanceof ToolError) return ok({ content: [{ type: 'text', text: e.message }], isError: true });
        console.error(`Tool ${tool.name} failed`, e);
        return ok({ content: [{ type: 'text', text: 'Something went wrong on the server. Try again.' }], isError: true });
      }
    }
    default:
      return rpcError(m.id, -32601, `Method not found: ${m.method}`);
  }
}
