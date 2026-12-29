/// The Claude connector, end to end, against a running local stack (issue
/// #1650, decisions § 3048): Supabase Auth's OAuth 2.1 server, the `mcp`
/// function and the database role a connector token runs as, driven the way
/// Claude's connector client drives them. handler.test.ts covers the handler
/// with stubbed deps; this file covers what only the live stack can answer:
/// that the token Auth issues is accepted by the function and refused
/// everywhere else, that every tool reads and writes through the real RPCs,
/// and that a revoked grant stops at once.
///
/// Run (stack up, Auth >= v2.200.0, see apps/backend/local_testing.md):
///
///   cd apps/backend && MCP_E2E_ANON_KEY=<ANON_KEY from `bin/supabase status -o env`> \
///     deno test --no-check --allow-net --allow-env supabase/functions/mcp/connector_e2e.test.ts
///
/// MCP_E2E_URL picks another stack (default http://127.0.0.1:24321). Without
/// `--allow-net` (the pure-helper suite) every case is skipped. With it and no
/// reachable stack the cases are skipped with the reason, except under
/// `CI=true`, where they fail: the `mcp-connector-e2e` job boots the stack for
/// this file and a skip there would read as a pass.
///
/// Nothing here prints a token, a code or a key: failures name HTTP statuses,
/// error codes and tool names only.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { hintsFor, TOOL_EFFECTS } from './test_tool_effects.ts';

const BASE = (Deno.env.get('MCP_E2E_URL') ?? 'http://127.0.0.1:24321').replace(/\/+$/, '');
const ANON_KEY = Deno.env.get('MCP_E2E_ANON_KEY') ?? '';
const IN_CI = Deno.env.get('CI') === 'true';
const RESOURCE = `${BASE}/functions/v1/mcp`;
const PRM_URL = `${RESOURCE}/.well-known/oauth-protected-resource`;
const CLAUDE_CALLBACK = 'https://claude.ai/api/mcp/auth_callback';
const PROTOCOL_VERSION = '2025-06-18';

/// The redirect addresses each app documents (sources and dates in
/// docs/features/web_app_auth.md § Which apps can sign in). `redirectUris` is
/// what one client registers; each is signed in through by a client of its
/// own, because Auth asks the user only once per client. The Grok
/// app (grok.com) documents none, so it has no row: add one when xAI does.
const APP_REDIRECTS: ReadonlyArray<{ app: string; redirectUris: readonly string[] }> = [
  { app: 'Claude', redirectUris: [CLAUDE_CALLBACK] },
  // ChatGPT gives each connection its own callback id and does not document
  // the id's form; this one is made up.
  { app: 'ChatGPT', redirectUris: ['https://chatgpt.com/connector/oauth/e2e-callback-id'] },
  // Used instead when the authorization server sends `iss` (RFC 9207), which
  // Auth v2.200.0 does not.
  { app: 'ChatGPT, stable address', redirectUris: ['https://chatgpt.com/connector_platform_oauth_redirect'] },
  {
    app: 'Grok Build',
    redirectUris: ['https://www.cursor.com/agents/mcp/oauth/callback', 'http://localhost:8787/callback'],
  },
];

const RUNNER = { email: 'runner@test.com', password: 'testtest' };
const ALEX = { email: 'alex@test.com', password: 'testtest' };
/// Has no plan of their own, and their own minute of calls to spend.
const MORGAN = { email: 'morgan@test.com', password: 'testtest' };
/// runner@test.com's club session plan (seed.sql): a plan nobody may change
/// through the connector, its author included.
const SEED_CLUB_PLAN_ID = '5e551011-0000-0000-0000-000000000001';

const READ_TOOLS = [
  'get_goals',
  'get_nutrition_plan',
  'get_run',
  'get_nutrition_targets',
  'get_saved_meal',
  'get_session_plan',
  'get_training_load',
  'get_training_plan',
  'get_weekly_totals',
  'get_workout_session',
  'list_badges_and_streaks',
  'list_challenges',
  'list_food_log',
  'list_gear',
  'list_gym_routines',
  'list_gym_workouts',
  'list_personal_records',
  'list_recent_runs',
  'list_run_notes',
  'list_saved_meals',
  'list_saved_routes',
  'list_session_plans',
  'list_settings',
  'list_upcoming_races',
  'list_waiting_changes',
  'list_workout_sessions',
  'search_race_calendar',
];
const WRITE_TOOLS = [
  'add_gear',
  'add_water',
  'correct_added_water',
  'create_gym_routine',
  'create_session_plan',
  'delete_food_entry',
  'delete_gym_routine',
  'delete_session_plan',
  'discard_training_plan_draft',
  'draft_plan_change',
  'draft_race_change',
  'draft_training_plan',
  'link_run_to_route',
  'log_body_weight',
  'log_food',
  'log_gym_workout',
  'log_manual_run',
  'log_saved_meal',
  'log_session',
  'mark_planned_workout',
  'pause_training_plan',
  'rename_route',
  'rename_training_plan',
  'request_gym_routine_delete',
  'request_gym_routine_edit',
  'request_food_entry_delete',
  'request_food_entry_edit',
  'request_gym_workout_delete',
  'request_gym_workout_edit',
  'request_plan_end',
  'request_run_delete',
  'request_run_edit',
  'request_saved_meal_delete',
  'request_saved_meal_edit',
  'request_session_delete',
  'request_session_edit',
  'request_setting_change',
  'request_water_total',
  'resume_training_plan',
  'retire_gear',
  'save_plan_change',
  'set_goals',
  'set_nutrition_plan',
  'tag_run_gear',
  'undo_gym_workout',
  'undo_manual_run',
  'undo_plan_change',
  'update_food_entry',
  'update_session_plan',
];

async function stackProblem(): Promise<string | null> {
  if ((await Deno.permissions.query({ name: 'net' })).state !== 'granted') {
    return 'run with --allow-net to reach the stack';
  }
  try {
    const res = await fetch(PRM_URL, { signal: AbortSignal.timeout(3_000) });
    await res.body?.cancel();
    if (res.status !== 200) {
      return `${PRM_URL} answered ${res.status}: the mcp function is not served or MCP_CONNECTOR_ENABLED is not true`;
    }
  } catch {
    return `no stack reachable at ${BASE} (set MCP_E2E_URL for another one)`;
  }
  if (!ANON_KEY) return 'MCP_E2E_ANON_KEY is not set (ANON_KEY from `bin/supabase status -o env`)';
  return null;
}

const NO_NET = (await Deno.permissions.query({ name: 'net' })).state !== 'granted';
const PROBLEM = await stackProblem();
const SKIP = NO_NET || (PROBLEM !== null && !IN_CI);
if (SKIP) console.warn(`connector_e2e.test.ts skipped: ${PROBLEM}`);

function requireStack() {
  if (PROBLEM) throw new Error(`The Claude connector end-to-end test cannot run: ${PROBLEM}`);
}

// ---------------------------------------------------------------- helpers

const b64url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

const randomB64url = (n: number) => b64url(crypto.getRandomValues(new Uint8Array(n)));
/// For names: random letters can spell a heart rate ("fc5"), which the
/// connector holds back.
const digits = () => String(crypto.getRandomValues(new Uint32Array(1))[0]);

async function s256(verifier: string): Promise<string> {
  return b64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))));
}

function jwtClaims(jwt: string): Record<string, unknown> {
  const b64 = jwt.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
  return JSON.parse(atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4)));
}

/// The error fields of a JSON body, never the rest of it.
async function errorOf(res: Response): Promise<string> {
  const text = await res.text();
  try {
    const j = JSON.parse(text);
    return [j.error, j.error_code, j.code].filter(Boolean).join(' ');
  } catch {
    return '';
  }
}

interface Session {
  token: string;
  userId: string;
}

async function passwordSession(user: { email: string; password: string }): Promise<Session> {
  const res = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: ANON_KEY, 'content-type': 'application/json' },
    body: JSON.stringify(user),
  });
  if (!res.ok) throw new Error(`password sign-in for ${user.email}: HTTP ${res.status} ${await errorOf(res)}`);
  const j = await res.json();
  return { token: j.access_token, userId: j.user.id };
}

interface AuthServer {
  authorization_endpoint: string;
  token_endpoint: string;
  registration_endpoint: string;
  code_challenge_methods_supported?: string[];
  token_endpoint_auth_methods_supported?: string[];
}

async function authServerMetadata(authorizationServer: string): Promise<AuthServer> {
  const res = await fetch(`${authorizationServer}/.well-known/oauth-authorization-server`);
  assertEquals(res.status, 200, 'authorization server metadata');
  return await res.json();
}

/// Dynamic client registration as Claude does it: a public client, no secret,
/// and no apikey header (Claude has none).
async function registerClient(
  as: AuthServer,
  name: string,
  redirectUris: readonly string[] = [CLAUDE_CALLBACK],
): Promise<string> {
  const res = await fetch(as.registration_endpoint, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      client_name: name,
      redirect_uris: redirectUris,
      grant_types: ['authorization_code', 'refresh_token'],
      response_types: ['code'],
      token_endpoint_auth_method: 'none',
    }),
  });
  if (res.status !== 201) throw new Error(`DCR: HTTP ${res.status} ${await errorOf(res)}`);
  const j = await res.json();
  assert(!j.client_secret, 'a public client must not be issued a secret');
  return j.client_id;
}

async function startAuthorize(
  as: AuthServer,
  clientId: string,
  redirectUri: string,
  verifier: string,
  state: string,
): Promise<Response> {
  const q = new URLSearchParams({
    response_type: 'code',
    client_id: clientId,
    redirect_uri: redirectUri,
    code_challenge: await s256(verifier),
    code_challenge_method: 'S256',
    state,
    scope: 'openid email profile offline_access',
    resource: RESOURCE,
  });
  const res = await fetch(`${as.authorization_endpoint}?${q}`, { redirect: 'manual' });
  await res.body?.cancel();
  return res;
}

async function recordConsentPage(user: Session, authorizationId: string, page: number): Promise<void> {
  const res = await fetch(`${BASE}/rest/v1/rpc/record_connector_consent`, {
    method: 'POST',
    headers: { apikey: ANON_KEY, authorization: `Bearer ${user.token}`, 'content-type': 'application/json' },
    body: JSON.stringify({ p_authorization_id: authorizationId, p_page_version: page }),
  });
  if (!res.ok) throw new Error(`consent page record: HTTP ${res.status} ${await errorOf(res)}`);
  await res.body?.cancel();
}

/// Authorize, approve on the consent screen as the signed-in user, exchange
/// the code with PKCE and `resource`, and prove the code is bound to its
/// redirect address and verifier and cannot be replayed. `page` is the consent
/// page version recorded for it as the web page does, null for none.
async function connect(
  as: AuthServer,
  clientId: string,
  clientName: string,
  user: Session,
  redirectUri = CLAUDE_CALLBACK,
  page: number | null = 4,
): Promise<string> {
  const verifier = randomB64url(32);
  const state = randomB64url(16);
  const authorize = await startAuthorize(as, clientId, redirectUri, verifier, state);
  assert(authorize.status >= 300 && authorize.status < 400, `authorize answered ${authorize.status}, not a redirect`);
  const consentPage = new URL(authorize.headers.get('location') ?? '', BASE);
  assertEquals(consentPage.pathname, '/oauth/consent', 'authorize redirects to the consent screen');
  const authorizationId = consentPage.searchParams.get('authorization_id');
  assert(authorizationId, 'the consent redirect carries an authorization_id');

  const userHeaders = { apikey: ANON_KEY, authorization: `Bearer ${user.token}` };
  const details = await fetch(`${BASE}/auth/v1/oauth/authorizations/${authorizationId}`, { headers: userHeaders });
  if (!details.ok) throw new Error(`consent lookup: HTTP ${details.status} ${await errorOf(details)}`);
  const d = await details.json();
  assert(
    d.authorization_id && !d.redirect_url,
    'Auth asks the user; a client already approved would skip the checks here, so register one per sign-in',
  );
  assertEquals(d.client?.name, clientName, 'the consent lookup names the registering client');
  assertEquals(d.redirect_uri, redirectUri, 'the consent lookup carries the address the screen shows');
  const consent = await fetch(`${BASE}/auth/v1/oauth/authorizations/${authorizationId}/consent`, {
    method: 'POST',
    headers: { ...userHeaders, 'content-type': 'application/json' },
    body: JSON.stringify({ action: 'approve' }),
  });
  if (!consent.ok) throw new Error(`consent approve: HTTP ${consent.status} ${await errorOf(consent)}`);
  const redirectUrl: string = (await consent.json()).redirect_url;
  if (page !== null) await recordConsentPage(user, authorizationId, page);
  const back = new URL(redirectUrl);
  assertEquals(`${back.origin}${back.pathname}`, redirectUri, 'approval redirects to the client callback');
  assertEquals(back.searchParams.get('state'), state, 'approval returns the same state');
  const code = back.searchParams.get('code');
  assert(code, 'approval returns a code');

  const form = {
    grant_type: 'authorization_code',
    code,
    redirect_uri: redirectUri,
    client_id: clientId,
    code_verifier: verifier,
    resource: RESOURCE,
  };
  const exchangeCode = (fields: Record<string, string>) =>
    fetch(as.token_endpoint, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams(fields).toString(),
    });
  // Neither refusal spends the code: the exchange after them still works.
  for (const [what, wrong] of [
    ['another redirect address', { redirect_uri: `${redirectUri}/other` }],
    ['another PKCE verifier', { code_verifier: randomB64url(32) }],
  ] as const) {
    const res = await exchangeCode({ ...form, ...wrong });
    const error = await errorOf(res);
    assertEquals(res.status, 400, `the exchange refuses ${what}`);
    assert(error.includes('invalid_grant'), `the exchange with ${what} answered "${error}"`);
  }

  const exchange = await exchangeCode(form);
  if (!exchange.ok) throw new Error(`code exchange: HTTP ${exchange.status} ${await errorOf(exchange)}`);
  const t = await exchange.json();
  assert(typeof t.access_token === 'string', 'the exchange returns an access token');
  assert(typeof t.refresh_token === 'string', 'offline_access returns a refresh token');

  const replay = await exchangeCode(form);
  assertEquals(replay.status, 400, 'a code is single use');
  await replay.body?.cancel();

  const claims = jwtClaims(t.access_token);
  assertEquals(claims.client_id, clientId, 'the token names its client');
  assertEquals(claims.sub, user.userId, 'the token is the consenting user');
  assertEquals(claims.role, 'mcp_connector', 'the custom access token hook narrows the role');
  return t.access_token;
}

interface RpcResult {
  status: number;
  headers: Headers;
  // deno-lint-ignore no-explicit-any
  body: any;
}

/// One JSON-RPC message over Streamable HTTP; the reply may come as JSON or
/// as one SSE `data:` event.
async function mcp(token: string | null, message: Record<string, unknown>): Promise<RpcResult> {
  const headers: Record<string, string> = {
    'content-type': 'application/json',
    accept: 'application/json, text/event-stream',
    'mcp-protocol-version': PROTOCOL_VERSION,
  };
  if (token) headers.authorization = `Bearer ${token}`;
  const res = await fetch(RESOURCE, { method: 'POST', headers, body: JSON.stringify(message) });
  const text = await res.text();
  let body = null;
  try {
    body = JSON.parse(text);
  } catch {
    const line = text.split('\n').find((l) => l.startsWith('data:'));
    if (line) body = JSON.parse(line.slice(5));
  }
  return { status: res.status, headers: res.headers, body };
}

/// The function allows a runner 30 tool calls a minute, whichever app makes
/// them. This test makes more than that per account, so a call that would pass
/// 28 waits for that account's next minute instead of being refused.
const CALLS_A_MINUTE = 28;
const spent = new Map<string, { minute: number; calls: number }>();

/// The limit counts by clock minute.
async function waitForAFreeCall(runner: string) {
  const minuteNow = () => Math.floor(Date.now() / 60_000);
  let own = spent.get(runner);
  if (own?.minute === minuteNow() && own.calls >= CALLS_A_MINUTE) {
    await new Promise((resolve) => setTimeout(resolve, 61_000 - (Date.now() % 60_000)));
  }
  if (own?.minute !== minuteNow()) spent.set(runner, own = { minute: minuteNow(), calls: 0 });
  own.calls++;
}

class Connector {
  #id = 1;
  constructor(readonly token: string) {}

  async initialize(): Promise<RpcResult> {
    const r = await mcp(this.token, {
      jsonrpc: '2.0',
      id: this.#id++,
      method: 'initialize',
      params: { protocolVersion: PROTOCOL_VERSION, capabilities: {}, clientInfo: { name: 'connector-e2e', version: '0' } },
    });
    if (r.status === 200) await mcp(this.token, { jsonrpc: '2.0', method: 'notifications/initialized' });
    return r;
  }

  // deno-lint-ignore no-explicit-any
  async listTools(): Promise<any[]> {
    const r = await mcp(this.token, { jsonrpc: '2.0', id: this.#id++, method: 'tools/list' });
    assertEquals(r.status, 200, 'tools/list');
    return r.body?.result?.tools ?? [];
  }

  /// The tool result; a JSON-RPC error fails the caller's assertion as a
  /// tool error carrying the protocol message.
  // deno-lint-ignore no-explicit-any
  async call(name: string, args: Record<string, unknown> = {}): Promise<any> {
    await waitForAFreeCall(String(jwtClaims(this.token).sub));
    return await this.callAtOnce(name, args);
  }

  // deno-lint-ignore no-explicit-any
  async callAtOnce(name: string, args: Record<string, unknown> = {}): Promise<any> {
    const r = await mcp(this.token, {
      jsonrpc: '2.0',
      id: this.#id++,
      method: 'tools/call',
      params: { name, arguments: args },
    });
    if (r.status !== 200 || !r.body?.result) {
      return { isError: true, content: [{ type: 'text', text: `HTTP ${r.status} ${r.body?.error?.message ?? ''}` }] };
    }
    return r.body.result;
  }
}

// deno-lint-ignore no-explicit-any
const textOf = (result: any): string => result?.content?.[0]?.text ?? '';

// deno-lint-ignore no-explicit-any
function ok(result: any, tool: string) {
  assert(!result.isError, `${tool} returned a tool error: ${textOf(result).slice(0, 200)}`);
  assert(result.structuredContent && typeof result.structuredContent === 'object', `${tool} returned no structuredContent`);
  return result.structuredContent;
}

// deno-lint-ignore no-explicit-any
function refused(result: any, tool: string) {
  assert(result.isError === true, `${tool} should have been refused`);
  assert(textOf(result).length > 0, `${tool}'s refusal carries text for Claude`);
  assert(!textOf(result).includes("Threkir's limit"), `${tool} was refused by the per-minute ceiling, not for what it asked`);
}

async function ownRunIds(user: Session): Promise<Set<string>> {
  const res = await fetch(`${BASE}/rest/v1/runs?select=id&user_id=eq.${user.userId}`, {
    headers: { apikey: ANON_KEY, authorization: `Bearer ${user.token}` },
  });
  assertEquals(res.status, 200, 'first-party runs read');
  return new Set((await res.json()).map((r: { id: string }) => r.id));
}

function rest(token: string, path: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('apikey', ANON_KEY);
  headers.set('authorization', `Bearer ${token}`);
  return fetch(`${BASE}${path}`, { ...init, headers });
}

/// How much the app may change, set as the runner does in Connected apps.
async function setLevel(token: string, p_client_id: string, p_level: string) {
  const res = await rest(token, '/rest/v1/rpc/set_connector_level', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ p_client_id, p_level }),
  });
  assertEquals(await res.json(), p_level, `the runner sets ${p_level}`);
}

const isoDay = (d: Date) => d.toISOString().slice(0, 10);

// ------------------------------------------------------------------ tests

Deno.test({
  name: 'Claude connector: OAuth sign-in, every tool, and every door a connector token must not open',
  ignore: SKIP,
  // Each step depends on the ones before it; one test keeps their order.
  sanitizeResources: true,
  sanitizeOps: true,
  fn: async (t) => {
    requireStack();
    const runner = await passwordSession(RUNNER);
    const alex = await passwordSession(ALEX);
    const morgan = await passwordSession(MORGAN);

    let as!: AuthServer;
    await t.step('protected resource metadata names the resource and its authorization server', async () => {
      const res = await fetch(PRM_URL);
      assertEquals(res.status, 200);
      const prm = await res.json();
      assert(String(prm.resource).endsWith('/functions/v1/mcp'), 'resource is the mcp function');
      assertEquals(prm.authorization_servers.length, 1);
      assert(String(prm.authorization_servers[0]).endsWith('/auth/v1'), 'authorization server is Supabase Auth');
      as = await authServerMetadata(`${BASE}/auth/v1`);
      assert(as.code_challenge_methods_supported?.includes('S256'), 'Auth offers S256 PKCE');
      assert(as.token_endpoint_auth_methods_supported?.includes('none'), 'Auth accepts public clients');
    });

    await t.step('no token: 401 with the challenge that starts Claude\'s sign-in', async () => {
      const r = await mcp(null, { jsonrpc: '2.0', id: 1, method: 'tools/list' });
      assertEquals(r.status, 401);
      const challenge = r.headers.get('www-authenticate') ?? '';
      assert(/^Bearer /i.test(challenge), 'a Bearer challenge');
      assert(challenge.includes('resource_metadata='), 'the challenge points at the resource metadata');
    });

    await t.step('a first-party session token is refused', async () => {
      const r = await mcp(runner.token, { jsonrpc: '2.0', id: 1, method: 'tools/list' });
      assertEquals(r.status, 401);
    });

    const clientName = 'Claude (connector e2e)';
    const clientId = await registerClient(as, clientName);
    const runnerToken = await connect(as, clientId, clientName, runner);
    const alexToken = await connect(as, clientId, clientName, alex);
    const runnerMcp = new Connector(runnerToken);
    const alexMcp = new Connector(alexToken);
    const morganMcp = new Connector(await connect(as, clientId, clientName, morgan));

    await t.step('initialize and tools/list: exactly the tools listed above, with honest annotations', async () => {
      const init = await runnerMcp.initialize();
      assertEquals(init.status, 200, 'initialize');
      assertEquals(init.body?.result?.serverInfo?.name, 'threkir');
      const tools = await runnerMcp.listTools();
      assertEquals(tools.map((x) => x.name).sort(), [...READ_TOOLS, ...WRITE_TOOLS].sort());
      for (const tool of tools) {
        assertEquals(tool.annotations, hintsFor(TOOL_EFFECTS[tool.name]), tool.name);
      }
      assertEquals((await alexMcp.initialize()).status, 200, 'initialize as the second user');
    });

    // Writes first, so the reads below have the logged run and food to find.
    const loggedItem = `E2E oats ${digits()}`;
    let loggedRunId = '';
    let athleteRunId = '';
    await t.step('training and food writes, with their refusals', async () => {
      // Clear of the seed's run three hours ago, which it would clash with.
      const startedAt = new Date(Date.now() - 8 * 3600_000).toISOString();
      const run = ok(
        await runnerMcp.call('log_manual_run', { activity_type: 'run', started_at: startedAt, distance_m: 5000, duration_s: 1500 }),
        'log_manual_run',
      );
      loggedRunId = run.run_id;
      assert(loggedRunId, 'log_manual_run returns the run id');
      refused(
        await runnerMcp.call('log_manual_run', { activity_type: 'run', started_at: startedAt, distance_m: 5000, duration_s: 1500 }),
        'log_manual_run for a run already in the history',
      );
      refused(
        await runnerMcp.call('log_manual_run', { activity_type: 'run', started_at: startedAt, distance_m: 5_000_000, duration_s: 1500 }),
        'log_manual_run past the distance cap',
      );
      const wrong = ok(
        await runnerMcp.call('log_manual_run', {
          activity_type: 'run',
          started_at: new Date(Date.now() - 12 * 3600_000).toISOString(),
          distance_m: 3000,
          duration_s: 1100,
        }),
        'log_manual_run for a run to take back',
      );
      const canUndo = async (id: string) => ok(await runnerMcp.call('get_run', { run_id: id }), 'get_run').run.can_undo;
      assertEquals(await canUndo(wrong.run_id), true, 'the app is told it can take back the run it logged');
      assertEquals(ok(await runnerMcp.call('undo_manual_run', { run_id: wrong.run_id }), 'undo_manual_run').repeated, false);
      assertEquals(ok(await runnerMcp.call('undo_manual_run', { run_id: wrong.run_id }), 'undo_manual_run again').repeated, true);
      refused(await alexMcp.call('undo_manual_run', { run_id: loggedRunId }), 'undo_manual_run for another runner\'s run');
      const athleteRun = ok(
        await alexMcp.call('log_manual_run', {
          activity_type: 'run',
          started_at: new Date(Date.now() - 2 * 3600_000).toISOString(),
          distance_m: 4000,
          duration_s: 1400,
        }),
        'log_manual_run as the athlete',
      );
      athleteRunId = athleteRun.run_id;

      ok(
        await runnerMcp.call('log_food', {
          request_id: crypto.randomUUID(),
          entries: [{ item_name: loggedItem, meal_slot: 'breakfast', calories: 300, protein_g: 10, carbs_g: 50, fat_g: 5, is_estimate: true }],
        }),
        'log_food',
      );
      refused(
        await runnerMcp.call('log_food', { request_id: crypto.randomUUID(), entries: [{ item_name: 'Too much', meal_slot: 'breakfast', calories: 1_000_000, is_estimate: false }] }),
        'log_food past the calorie cap',
      );
      const slip = ok(await runnerMcp.call('log_food', { request_id: crypto.randomUUID(), entries: [{ item_name: 'E2E slip', calories: 90, is_estimate: true }] }), 'log_food to correct');
      const entry_id = slip.logged[0].entry_id;
      const changed = ok(await runnerMcp.call('update_food_entry', { entry_id, calories: 95, is_estimate: false }), 'update_food_entry');
      assertEquals([changed.entry.calories, changed.undo.calories], [95, 90], 'the change and its undo');
      refused(await alexMcp.call('delete_food_entry', { entry_id }), "delete_food_entry on another user's entry");
      const removed = ok(await runnerMcp.call('delete_food_entry', { entry_id }), 'delete_food_entry');
      assertEquals(typeof removed.restorable_until, 'string', 'a deleted meal can be restored, as seed.sql has Recently deleted on');
      const back = ok(await runnerMcp.call('log_food', removed.undo), 'its undo logs it again');
      const twice = ok(await runnerMcp.call('log_food', removed.undo), 'the undo sent twice');
      assertEquals([back.repeated, twice.repeated], [false, true], 'a retried undo logs the entry once');
      const removedAgain = ok(await runnerMcp.call('delete_food_entry', { entry_id }), 'delete_food_entry sent twice');
      assertEquals([removed.repeated, removedAgain.repeated], [false, true], 'a retried delete says it was already done');
      refused(await runnerMcp.call('delete_food_entry', { entry_id: crypto.randomUUID() }), 'delete_food_entry on an unknown entry');
    });

    await t.step('a plan change is drafted, saved on a yes and undone', async () => {
      const workouts = async () =>
        // deno-lint-ignore no-explicit-any
        ok(await runnerMcp.call('get_training_plan', { days: 28 }), 'get_training_plan').workouts as any[];
      const before = await workouts();
      const w = before.find((x) => x.status === 'upcoming' && x.kind !== 'race');
      assert(w, 'the seed gives the runner an upcoming workout in the next four weeks');
      const skip = { operations: [{ op: 'skip', workout_id: w.workout_id }] };
      const draft = ok(await runnerMcp.call('draft_plan_change', skip), 'draft_plan_change');
      assert(draft.draft_id, JSON.stringify(draft.warnings));
      assertEquals((await workouts()).find((x) => x.workout_id === w.workout_id)?.status, 'upcoming', 'a draft changes nothing');
      refused(await alexMcp.call('save_plan_change', { draft_id: draft.draft_id }), "save_plan_change on another runner's draft");
      refused(await alexMcp.call('draft_plan_change', skip), "draft_plan_change on another runner's workout");
      const saved = ok(await runnerMcp.call('save_plan_change', { draft_id: draft.draft_id, confirmed: true }), 'save_plan_change');
      assertEquals(saved.outcome, 'saved');
      assertEquals((await workouts()).find((x) => x.workout_id === w.workout_id)?.status, 'skipped');
      ok(await runnerMcp.call('undo_plan_change', { change_id: saved.change_id }), 'undo_plan_change');
      assertEquals(await workouts(), before, 'the undo puts the plan back');
    });

    await t.step('a workout is ticked, and a plan paused, resumed, renamed and ended', async () => {
      // A plan of the athlete's own, long past, so no seeded plan is touched;
      // read back through the app's session, which spends no tool call.
      // deno-lint-ignore no-explicit-any
      const app = async (path: string, row?: Record<string, unknown>): Promise<any> => {
        const res = await rest(alex.token, `/rest/v1/${path}`, row && {
          method: 'POST',
          headers: { 'content-type': 'application/json', prefer: 'return=representation' },
          body: JSON.stringify(row),
        });
        assertEquals(res.status, row ? 201 : 200, path);
        return (await res.json())[0];
      };
      const { id: plan_id } = await app('training_plans', {
        user_id: alex.userId,
        name: 'Connector e2e',
        goal_event: 'distance_5k',
        goal_distance_m: 5000,
        start_date: '2019-01-07',
        end_date: '2019-02-17',
      });
      try {
        const week = await app('plan_weeks', { plan_id, week_index: 0 });
        const { id: workout_id } = await app('plan_workouts', {
          week_id: week.id,
          scheduled_date: '2019-01-08',
          kind: 'easy',
          target_distance_m: 5000,
        });
        const mark = { workout_id, done: true };
        refused(await runnerMcp.call('mark_planned_workout', mark), "mark_planned_workout by the athlete's coach");
        const done = ok(await alexMcp.call('mark_planned_workout', mark), 'mark_planned_workout');
        const again = ok(await alexMcp.call('mark_planned_workout', mark), 'mark_planned_workout repeated');
        assertEquals([done.changed, again.changed], [true, false], 'a repeat changes nothing');
        const row = await app(`plan_workouts?select=manually_completed,completed_run_id&id=eq.${workout_id}`);
        assertEquals(row, { manually_completed: true, completed_run_id: null }, 'the app reads the tick');

        assertEquals(ok(await alexMcp.call('pause_training_plan', { plan_id }), 'pause_training_plan').status, 'paused');
        const resumed = ok(await alexMcp.call('resume_training_plan', { plan_id }), 'resume_training_plan');
        assertEquals([resumed.status, resumed.weeks_moved], ['active', 0], 'resumed the same day, no dates move');
        const rename = { plan_id, current_name: 'Connector e2e', new_name: 'Connector e2e renamed' };
        assertEquals(ok(await alexMcp.call('rename_training_plan', rename), 'rename_training_plan').previous_name, 'Connector e2e');
        const end = { request_id: crypto.randomUUID(), plan_id, end_as: 'completed' };
        refused(await alexMcp.call('request_plan_end', end), 'request_plan_end by an app that may only add');
        await setLevel(alex.token, clientId, 'edit');
        const asked = ok(await alexMcp.call('request_plan_end', end), 'request_plan_end');
        assertEquals([asked.status, asked.action, asked.plan_id, asked.end_as, asked.repeated], ['waiting', 'end', plan_id, 'completed', false]);
        const waiting = await app(`training_plans?select=status&id=eq.${plan_id}`);
        assertEquals(waiting.status, 'active', 'asking ended nothing');
        const yes = { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ p_id: asked.change_id, p_approve: true }) };
        const byApp = await rest(alexMcp.token, '/rest/v1/rpc/answer_change_request', yes);
        await byApp.body?.cancel();
        assert(byApp.status === 401 || byApp.status === 403, `a connector token cannot approve (got ${byApp.status})`);
        assertEquals(await (await rest(alex.token, '/rest/v1/rpc/answer_change_request', yes)).json(), 'applied', 'the runner approves');
        refused(
          await alexMcp.call('request_plan_end', { request_id: crypto.randomUUID(), plan_id, end_as: 'abandoned' }),
          'request_plan_end on an ended plan',
        );
        const plan = await app(`training_plans?select=name,status&id=eq.${plan_id}`);
        assertEquals(plan, { name: 'Connector e2e renamed', status: 'completed' }, 'the app reads the new name and the end');
      } finally {
        await setLevel(alex.token, clientId, 'add');
        const gone = await rest(alex.token, `/rest/v1/training_plans?id=eq.${plan_id}`, { method: 'DELETE' });
        await gone.body?.cancel();
      }
    });

    await t.step('every read tool answers, and a coach reads only their own data', async () => {
      // runner@test.com coaches alex@test.com (seed.sql coach roster): RLS
      // alone lets the coach read the athlete's runs, so the connector's
      // own-user filter is what keeps them out.
      const alexRuns = await ownRunIds(alex);
      assert(alexRuns.size > 0, 'the athlete has runs');
      const coachSeesAthlete = await rest(runner.token, `/rest/v1/runs?select=id&user_id=eq.${alex.userId}&limit=1`);
      assertEquals(coachSeesAthlete.status, 200);
      assertEquals((await coachSeesAthlete.json()).length, 1, "the coach's own session reads the athlete's runs");
      const runnerRuns = await ownRunIds(runner);

      const recent = ok(await runnerMcp.call('list_recent_runs', { days: 90, limit: 50 }), 'list_recent_runs');
      assert(recent.runs.length > 0, 'the runner has recent runs');
      // deno-lint-ignore no-explicit-any
      const ids: string[] = recent.runs.map((r: any) => r.run_id);
      assert(ids.includes(loggedRunId), 'the run logged through the connector is listed');
      assert(!ids.includes(athleteRunId), "the athlete's freshly logged run is not in the coach's list");
      for (const id of ids) {
        assert(runnerRuns.has(id), 'every listed run is the runner\'s own');
        assert(!alexRuns.has(id), 'no athlete run reaches the coach\'s connector');
      }
      for (const r of recent.runs) {
        assert(!('track_url' in r) && !('metadata' in r) && !('notes' in r), 'no track, metadata or notes in a run');
      }

      const logged = recent.runs.find((r: { run_id: string }) => r.run_id === loggedRunId);
      assertEquals(logged.entry, 'by_hand', 'a run logged by hand says so');
      assert(typeof recent.hidden_activity_count === 'number', 'the list counts what it left out');
      const one = ok(await runnerMcp.call('get_run', { run_id: loggedRunId }), 'get_run');
      assertEquals([one.run.entry, one.run.laps], ['by_hand', []]);
      refused(await runnerMcp.call('get_run', { run_id: athleteRunId }), "get_run on the athlete's run");

      const weekly = ok(await runnerMcp.call('get_weekly_totals', { weeks: 8 }), 'get_weekly_totals');
      assert(Array.isArray(weekly.weeks) && weekly.weeks.length > 0, 'weekly totals carry weeks');
      assertEquals(weekly.complete, weekly.hidden_activity_count === 0, 'totals are complete only with nothing hidden');

      ok(await runnerMcp.call('list_upcoming_races', {}), 'list_upcoming_races');
      const prs = ok(await runnerMcp.call('list_personal_records', {}), 'list_personal_records');
      assert(Array.isArray(prs.records), 'personal records are a list');

      const today = new Date();
      const from = new Date(today);
      from.setUTCDate(from.getUTCDate() - 89);
      const sessions = ok(
        await runnerMcp.call('list_workout_sessions', { from: isoDay(from), to: isoDay(today) }),
        'list_workout_sessions',
      );
      assert(Array.isArray(sessions.sessions), 'sessions are a list');
      if (sessions.sessions.length > 0) {
        const detail = ok(
          await runnerMcp.call('get_workout_session', { workout_id: sessions.sessions[0].workout_id }),
          'get_workout_session',
        );
        assert(Array.isArray(detail.session.steps), 'a session carries its steps');
      } else {
        refused(
          await runnerMcp.call('get_workout_session', { workout_id: crypto.randomUUID() }),
          'get_workout_session on an unknown id',
        );
      }

      const plans = ok(await runnerMcp.call('list_session_plans', {}), 'list_session_plans');
      // deno-lint-ignore no-explicit-any
      assert(plans.plans.some((p: any) => p.plan_id === SEED_CLUB_PLAN_ID), "the runner's seeded plan is listed");
      const plan = ok(await runnerMcp.call('get_session_plan', { plan_id: SEED_CLUB_PLAN_ID }), 'get_session_plan');
      assert(plan.plan.blocks.length > 0, 'a plan carries its blocks');
      refused(
        await alexMcp.call('get_session_plan', { plan_id: SEED_CLUB_PLAN_ID }),
        "get_session_plan on another user's plan",
      );

      const food = ok(await runnerMcp.call('list_food_log', {}), 'list_food_log');
      assert(JSON.stringify(food).includes(loggedItem), 'the food logged through the connector is listed');
      const targets = ok(await runnerMcp.call('get_nutrition_targets', {}), 'get_nutrition_targets');
      assert(targets.targets === null ? targets.notes.length > 0 : targets.targets.calories.target > 0, 'targets, or why there are none');
    });

    await t.step('session plan writes: create, update, stale update, invalid, delete, and club plans', async () => {
      const body = {
        title: 'E2E circuit',
        wait_between_steps: true,
        blocks: [{
          name: 'Main',
          rounds: 2,
          rest_between_s: 15,
          items: [
            { movement_name: 'Squat', kind: 'reps', reps: 10 },
            { movement_name: 'Side plank', kind: 'hold', duration_s: 20, per_side: true, repeats: 3, rest_s: 10, side_order: 'halfway' },
          ],
        }],
      };
      // deno-lint-ignore no-explicit-any
      const plank = (r: any) => {
        const { repeats, rest_s, side_order } = r.plan.blocks[0].items[1];
        return { repeats, rest_s, side_order };
      };
      const requestId = crypto.randomUUID();
      const created = ok(await alexMcp.call('create_session_plan', { ...body, request_id: requestId }), 'create_session_plan');
      const again = ok(await alexMcp.call('create_session_plan', { ...body, request_id: requestId }), 'a repeated create');
      assertEquals([again.plan_id, again.repeated], [created.plan_id, true], 'a repeat returns the first plan');
      refused(
        await alexMcp.call('create_session_plan', { ...body, title: 'Other', request_id: requestId }),
        'create_session_plan reusing a request_id for another plan',
      );
      const planId = created.plan_id;
      assert(planId, 'create returns the plan id');
      const read = ok(await alexMcp.call('get_session_plan', { plan_id: planId }), 'get_session_plan');
      assertEquals(plank(read), { repeats: 3, rest_s: 10, side_order: 'halfway' }, 'the plan reads back its repeats, rest and side order');
      ok(await alexMcp.call('update_session_plan', read.plan), 'update_session_plan with the plan as read');
      const reread = ok(await alexMcp.call('get_session_plan', { plan_id: planId }), 'get_session_plan after a round trip');
      const updatedAt = reread.plan.updated_at;
      assertEquals(reread, { ...read, plan: { ...read.plan, updated_at: updatedAt } }, 'the round trip changed nothing');
      ok(
        await alexMcp.call('update_session_plan', { plan_id: planId, updated_at: updatedAt, title: 'E2E circuit v2' }),
        'update_session_plan',
      );
      const renamed = ok(await alexMcp.call('get_session_plan', { plan_id: planId }), 'get_session_plan after a rename');
      assertEquals(plank(renamed), plank(read), 'a rename leaves the repeats, rest and side order');
      const edited = structuredClone(renamed.plan);
      Object.assign(edited.blocks[0].items[1], { repeats: 2, rest_s: null, side_order: 'alternate' });
      ok(await alexMcp.call('update_session_plan', edited), 'update_session_plan with new repeats, rest and side order');
      const after = ok(await alexMcp.call('get_session_plan', { plan_id: planId }), 'get_session_plan after the item changed');
      assertEquals(plank(after), { repeats: 2, rest_s: null, side_order: 'alternate' }, 'the item reads back as changed');
      refused(
        await alexMcp.call('update_session_plan', { plan_id: planId, updated_at: updatedAt, ...body, title: 'Stale' }),
        'update_session_plan with a stale updated_at',
      );
      refused(
        await alexMcp.call('create_session_plan', { title: 'Bad', request_id: crypto.randomUUID(), blocks: [{ items: [{ movement_name: 'R', kind: 'rest' }] }] }),
        'create_session_plan with an invalid plan',
      );
      refused(
        await alexMcp.call('create_session_plan', { title: 'Bad rest', request_id: crypto.randomUUID(), blocks: [{ items: [{ movement_name: 'R', kind: 'rest', duration_s: 30, repeats: 3 }] }] }),
        'create_session_plan with a rest that repeats',
      );
      refused(
        await alexMcp.call('create_session_plan', { title: 'Run', request_id: crypto.randomUUID(), blocks: [{ items: [{ movement_name: 'Treadmill run', kind: 'flow', duration_s: 1800 }] }] }),
        'create_session_plan for a run',
      );
      const removedPlan = ok(await alexMcp.call('delete_session_plan', { plan_id: planId }), 'delete_session_plan');
      assertEquals(typeof removedPlan.restorable_until, 'string', 'a deleted session plan can be restored, as seed.sql has Recently deleted on');
      refused(await alexMcp.call('get_session_plan', { plan_id: planId }), 'get_session_plan after delete');
      refused(
        await alexMcp.call('delete_session_plan', { plan_id: SEED_CLUB_PLAN_ID }),
        "delete_session_plan on another user's club plan",
      );
      refused(
        await runnerMcp.call('delete_session_plan', { plan_id: SEED_CLUB_PLAN_ID }),
        'delete_session_plan on a club plan, by its author',
      );
    });

    await t.step('goals are read, set on a yes, refused when stale and undone', async () => {
      assertEquals((await morganMcp.initialize()).status, 200, 'initialize as the third user');
      const read = async () => ok(await morganMcp.call('get_goals', {}), 'get_goals').weekly_goal_m;
      const before = await read();
      const change = { request_id: crypto.randomUUID(), runner_agreed: true, weekly_goal_m: 42_000, expected_weekly_goal_m: before };
      const set = ok(await morganMcp.call('set_goals', change), 'set_goals');
      assertEquals([set.weekly_goal_m, await read()], [42_000, 42_000], 'the new goal is stored');
      assertEquals(ok(await morganMcp.call('set_goals', change), 'set_goals repeated').repeated, true, 'a retry saves nothing twice');
      refused(
        await morganMcp.call('set_goals', { ...change, request_id: crypto.randomUUID(), weekly_goal_m: 50_000 }),
        'set_goals over a goal that changed since it was read',
      );
      ok(await morganMcp.call('set_goals', { ...set.undo, request_id: crypto.randomUUID(), runner_agreed: true }), 'set_goals undo');
      assertEquals(await read(), before, 'the undo puts the goal back');
    });

    await t.step('training load, badges, streaks and challenges answer as the app has them, or say why not', async () => {
      const app = async (path: string, body?: Record<string, unknown>) => {
        const res = await rest(morgan.token, path, body && {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify(body),
        });
        assertEquals(res.status, 200, `first-party ${path.split('?')[0]}`);
        return await res.json();
      };
      const [profile] = await app('/rest/v1/rpc/get_my_profile', {});
      const load = await morganMcp.call('get_training_load', {});
      if (profile.health_data_consent_at === null) refused(load, 'get_training_load without health data consent');
      else {
        const body = ok(load, 'get_training_load');
        assertEquals(body.readiness === null, body.training_load === null, 'a readiness score only with a load behind it');
      }
      for (const word of ['bpm', 'resting', 'stress']) {
        assert(!JSON.stringify(load).toLowerCase().includes(word), `the training load reply holds no ${word}`);
      }

      const badges = ok(await morganMcp.call('list_badges_and_streaks', {}), 'list_badges_and_streaks');
      const earned = await app(`/rest/v1/achievements?select=id&user_id=eq.${morgan.userId}`);
      assertEquals(badges.badges.length + badges.withheld_badges, earned.length, 'every badge is shown or counted');
      const [streak] = await app('/rest/v1/rpc/run_streaks_for_user', { p_tz: badges.time_zone });
      if (badges.figures_may_differ) assert(badges.best_streak_days <= streak.best_streak, 'leaving days out never lengthens a streak');
      else assertEquals([badges.current_streak_days, badges.best_streak_days], [streak.current_streak, streak.best_streak], "the app's streaks");

      const { challenges } = ok(await morganMcp.call('list_challenges', {}), 'list_challenges');
      // deno-lint-ignore no-explicit-any
      const mine: any[] = await app('/rest/v1/rpc/my_active_challenges', {});
      // deno-lint-ignore no-explicit-any
      const started = challenges.filter((c: any) => c.status !== 'not_started');
      assertEquals(started.length, mine.length, 'the challenges the app shows as active');
      for (const c of started) {
        if ('figures_note' in c) continue;
        const theirs = mine.find((m) => m.id === c.challenge_id);
        assertEquals([c.your_value, c.your_place], [Number(theirs.my_value ?? 0), theirs.my_rank], "the app's progress and place");
      }
    });

    await t.step('a shoe is added once, a tagged run moves its distance, and it is retired and brought back', async () => {
      const item = { request_id: crypto.randomUUID(), runner_agreed: true, kind: 'shoe', name: 'Connector e2e pair' };
      const added = ok(await morganMcp.call('add_gear', item), 'add_gear');
      const gearId: string = added.gear.gear_id;
      assertEquals([added.gear.total_distance_m, added.gear.run_count], [0, 0], 'a new item has no runs');
      const again = ok(await morganMcp.call('add_gear', item), 'add_gear repeated');
      assertEquals([again.repeated, again.gear.gear_id], [true, gearId], 'a retry adds nothing twice');

      const startedAt = new Date(Date.now() - 12 * 86_400_000).toISOString();
      const run = ok(
        await morganMcp.call('log_manual_run', { activity_type: 'run', started_at: startedAt, distance_m: 6400, duration_s: 2100 }),
        'log_manual_run for the shoe',
      );
      const tag = { runner_agreed: true, run_id: run.run_id, gear_id: gearId };
      refused(await morganMcp.call('tag_run_gear', tag), 'tag_run_gear without the edit level');
      await setLevel(morgan.token, clientId, 'edit');
      const tagged = ok(await morganMcp.call('tag_run_gear', tag), 'tag_run_gear');
      assertEquals([tagged.changed, tagged.gear.total_distance_m, tagged.gear.run_count], [true, 6400, 1], 'the distance is the tagged run\'s');
      const app = await rest(morgan.token, `/rest/v1/gear_with_distance?select=total_distance_m,run_count&id=eq.${gearId}`);
      assertEquals(await app.json(), [{ total_distance_m: 6400, run_count: 1 }], 'the app shows the same figure');

      refused(await alexMcp.call('tag_run_gear', tag), "tag_run_gear on another runner's run and item");

      const retired = ok(await morganMcp.call('retire_gear', { runner_agreed: true, gear_id: gearId }), 'retire_gear');
      assertEquals([retired.gear.retired, retired.gear.total_distance_m], [true, 6400], 'retiring keeps the distance');
      ok(await morganMcp.call('retire_gear', { ...retired.undo, runner_agreed: true }), 'retire_gear undo');
      const untagged = ok(await morganMcp.call('tag_run_gear', { ...tagged.undo, runner_agreed: true }), 'tag_run_gear undo');
      assertEquals([untagged.gear.total_distance_m, untagged.gear.run_count], [0, 0], 'the distance follows the tag off again');
      await setLevel(morgan.token, clientId, 'add');
      // deno-lint-ignore no-explicit-any
      const listed = ok(await morganMcp.call('list_gear', {}), 'list_gear').gear.find((g: any) => g.gear_id === gearId);
      assertEquals([listed.retired, listed.total_distance_m], [false, 0]);
    });

    await t.step('a whole plan is drafted once, starts nothing, and only the runner may discard it', async () => {
      const plans = async (): Promise<number> => {
        const res = await rest(morgan.token, `/rest/v1/training_plans?select=id&user_id=eq.${morgan.userId}`);
        assertEquals(res.status, 200, 'first-party plans read');
        return (await res.json()).length;
      };
      const before = await plans();
      const args = {
        request_id: crypto.randomUUID(),
        generate: { goal_event: 'distance_5k', race_date: isoDay(new Date(Date.now() + 90 * 86_400_000)), days_per_week: 3, beginner_walk_run: true },
        overlap: 'replace',
      };
      const draft = ok(await morganMcp.call('draft_training_plan', args), 'draft_training_plan');
      assert(draft.draft_id, `a beginner plan is drafted: ${JSON.stringify(draft.warnings)}`);
      const again = ok(await morganMcp.call('draft_training_plan', args), 'draft_training_plan repeated');
      assertEquals([again.draft_id, again.repeated], [draft.draft_id, true], 'a repeat answers the first draft');
      assertEquals(await plans(), before, 'a draft starts no plan');
      refused(await alexMcp.call('discard_training_plan_draft', { draft_id: draft.draft_id }), "discard_training_plan_draft on another runner's draft");
      for (const fn of ['start_drafted_plan', 'create_training_plan']) {
        const res = await rest(morganMcp.token, `/rest/v1/rpc/${fn}`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify(fn === 'start_drafted_plan' ? { p_draft_id: draft.draft_id, p_confirmed: true } : { p_plan: {}, p_weeks: [] }),
        });
        await res.body?.cancel();
        assert(res.status === 401 || res.status === 403, `a connector token cannot call ${fn} (got ${res.status})`);
      }
      ok(await morganMcp.call('discard_training_plan_draft', { draft_id: draft.draft_id }), 'discard_training_plan_draft');
    });

    await t.step('a gym routine is created once, read back with its loads and deleted', async () => {
      const args = {
        request_id: crypto.randomUUID(),
        title: `E2E strength ${digits()}`,
        unit: 'kg',
        exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 60 }] }],
      };
      const made = ok(await morganMcp.call('create_gym_routine', args), 'create_gym_routine');
      const again = ok(await morganMcp.call('create_gym_routine', args), 'create_gym_routine repeated');
      assertEquals([again.routine_id, again.repeated], [made.routine_id, true], 'a repeat answers the first routine');
      const list = async () => ok(await morganMcp.call('list_gym_routines', {}), 'list_gym_routines').routines;
      // deno-lint-ignore no-explicit-any
      const mine = (await list()).find((r: any) => r.routine_id === made.routine_id);
      assertEquals([mine?.made_by_connected_app, mine?.exercises[0].sets[0].weight_kg], [true, 60]);
      refused(await alexMcp.call('delete_gym_routine', { routine_id: made.routine_id }), "delete_gym_routine on another user's routine");
      const removedRoutine = ok(await morganMcp.call('delete_gym_routine', { routine_id: made.routine_id }), 'delete_gym_routine');
      assertEquals(typeof removedRoutine.restorable_until, 'string', 'a deleted routine can be restored, as seed.sql has Recently deleted on');
      // deno-lint-ignore no-explicit-any
      assert(!(await list()).some((r: any) => r.routine_id === made.routine_id), 'the routine is gone');
      ok(await morganMcp.call('list_gym_workouts', {}), 'list_gym_workouts');
    });

    await t.step('a gym workout is logged once in pounds, read back in kg, refused on overlap and undone', async () => {
      // An hour nothing else in the suite or the seed logs a workout at.
      const start = new Date(Date.UTC(2019, 0, 1 + Math.floor(Math.random() * 2000), 3));
      const args = {
        request_id: crypto.randomUUID(),
        started_at: start.toISOString(),
        duration_s: 2400,
        unit: 'lb',
        exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 135, rpe: 8 }, { reps: 5, load: 135 }] }],
      };
      const logged = ok(await morganMcp.call('log_gym_workout', args), 'log_gym_workout');
      assertEquals(logged.set_count, 2);
      const again = ok(await morganMcp.call('log_gym_workout', args), 'log_gym_workout repeated');
      assertEquals([again.workout_id, again.repeated], [logged.workout_id, true], 'a repeat answers the first workout');
      refused(await morganMcp.call('log_gym_workout', { ...args, request_id: crypto.randomUUID() }), 'log_gym_workout over a logged workout');
      const day = isoDay(start);
      const list = async () => {
        const from = isoDay(new Date(start.getTime() - 86_400_000));
        return ok(await morganMcp.call('list_gym_workouts', { from, to: day }), 'list_gym_workouts').workouts;
      };
      // deno-lint-ignore no-explicit-any
      const mine = (await list()).find((w: any) => w.workout_id === logged.workout_id);
      assertEquals(mine?.sets[0].weight_kg, 61.23, 'the load is stored in kg');
      assertEquals(mine?.can_undo, true, 'and the app that logged it can take it back');
      const row = await rest(morgan.token, `/rest/v1/gym_workouts?select=is_public&id=eq.${logged.workout_id}`);
      assertEquals(await row.json(), [{ is_public: false }], 'the app reads it, private');
      refused(await alexMcp.call('undo_gym_workout', { workout_id: logged.workout_id }), "undo_gym_workout on another runner's workout");
      const undone = ok(await morganMcp.call('undo_gym_workout', { workout_id: logged.workout_id }), 'undo_gym_workout');
      assertEquals(typeof undone.restorable_until, 'string', 'an undone workout can be restored, as seed.sql has Recently deleted on');
      // deno-lint-ignore no-explicit-any
      assert(!(await list()).some((w: any) => w.workout_id === logged.workout_id), 'the workout is gone');
    });

    await t.step('a follow-along session is logged once with the app\'s adherence, undone, and its plan goes to the trash', async () => {
      const made = ok(
        await morganMcp.call('create_session_plan', {
          title: 'E2E session log',
          request_id: crypto.randomUUID(),
          blocks: [{
            rounds: 2,
            items: [
              { movement_name: 'Squat', kind: 'reps', reps: 10 },
              { movement_name: 'Side plank', kind: 'hold', duration_s: 20, per_side: true, repeats: 3 },
            ],
          }],
        }),
        'create_session_plan',
      );
      const read = ok(await morganMcp.call('get_session_plan', { plan_id: made.plan_id }), 'get_session_plan');
      const [squat, plank] = read.plan.blocks[0].items;
      // An hour nothing else in the suite or the seed logs a workout at.
      const start = new Date(Date.UTC(2018, 0, 1 + Math.floor(Math.random() * 300), 5));
      const args = {
        request_id: crypto.randomUUID(),
        plan_id: made.plan_id,
        started_at: start.toISOString(),
        duration_s: 900,
        steps: [{ item_id: squat.item_id, completed: 2 }, { item_id: plank.item_id, completed: 10, skipped: 2 }],
      };
      refused(await alexMcp.call('log_session', { ...args, request_id: crypto.randomUUID() }), "log_session on another runner's plan");
      const logged = ok(await morganMcp.call('log_session', args), 'log_session');
      assertEquals(
        [logged.completed_steps, logged.total_steps, logged.adherence, logged.set_count],
        [12, 14, 'completed', 12],
        'two rounds, three repeats and both sides are counted, as the app counts them',
      );
      const again = ok(await morganMcp.call('log_session', args), 'log_session repeated');
      assertEquals([again.workout_id, again.repeated], [logged.workout_id, true], 'a repeat answers the first session');
      refused(await morganMcp.call('log_session', { ...args, request_id: crypto.randomUUID() }), 'log_session over a logged session');
      const session = ok(await morganMcp.call('get_workout_session', { workout_id: logged.workout_id }), 'get_workout_session');
      assert(JSON.stringify(session).includes(made.plan_id), 'the session reads back with its plan');
      assertEquals(session.session.can_undo, true, 'and the app that logged it can take it back');
      const row = await rest(morgan.token, `/rest/v1/gym_workouts?select=is_public,metadata->>session_adherence&id=eq.${logged.workout_id}`);
      assertEquals(await row.json(), [{ is_public: false, session_adherence: 'completed' }], 'the app reads it, private');
      const change = { request_id: crypto.randomUUID(), workout_id: logged.workout_id };
      refused(await morganMcp.call('request_session_edit', { ...change, title: 'Renamed' }), 'request_session_edit without the edit level');
      refused(await morganMcp.call('request_session_delete', change), 'request_session_delete without the edit level');
      const undone = ok(await morganMcp.call('undo_gym_workout', { workout_id: logged.workout_id }), 'undo_gym_workout on a session');
      assertEquals(typeof undone.restorable_until, 'string', 'an undone session can be restored');
      const deleted = ok(await morganMcp.call('delete_session_plan', { plan_id: made.plan_id }), 'delete_session_plan');
      assertEquals(typeof deleted.restorable_until, 'string', 'a deleted plan goes to Recently deleted');
    });

    await t.step('a change to a workout the runner typed in waits for them, and only their own session can approve it', async () => {
      const json = { 'Content-Type': 'application/json' };
      const rpcAs = (token: string, fn: string, body: unknown) =>
        rest(token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) });
      const start = new Date(Date.UTC(2019, 0, 1 + Math.floor(Math.random() * 2000), 8));
      const made = await rest(morgan.token, '/rest/v1/gym_workouts?select=id', {
        method: 'POST',
        headers: { ...json, Prefer: 'return=representation' },
        body: JSON.stringify({ user_id: morgan.userId, title: 'Typed in the app', started_at: start.toISOString(), duration_s: 1800 }),
      });
      assertEquals(made.status, 201, 'the runner types a workout in');
      const [{ id: workout_id }] = await made.json();
      const titles = async () => await (await rest(morgan.token, `/rest/v1/gym_workouts?select=title&id=eq.${workout_id}`)).json();
      const args = { request_id: crypto.randomUUID(), workout_id, title: 'Corrected' };
      refused(await morganMcp.call('request_gym_workout_edit', args), 'request_gym_workout_edit without the edit level');

      const level = (to: string) => setLevel(morgan.token, clientId, to);
      await level('edit');
      const asked = ok(await morganMcp.call('request_gym_workout_edit', args), 'request_gym_workout_edit');
      assertEquals([asked.status, asked.fields], ['waiting', ['title']]);
      assertEquals(await titles(), [{ title: 'Typed in the app' }], 'asking changed nothing');
      const waiting = ok(await morganMcp.call('list_waiting_changes', {}), 'list_waiting_changes').waiting;
      // deno-lint-ignore no-explicit-any
      assert(waiting.some((w: any) => w.change_id === asked.change_id), 'the app sees it waiting');

      const yes = { p_id: asked.change_id, p_approve: true };
      const byApp = await rpcAs(morganMcp.token, 'answer_change_request', yes);
      await byApp.body?.cancel();
      assert(byApp.status === 401 || byApp.status === 403, `a connector token cannot approve (got ${byApp.status})`);
      assertEquals(await (await rpcAs(alex.token, 'answer_change_request', yes)).json(), 'not_found', 'nor can another runner');
      assertEquals(await titles(), [{ title: 'Typed in the app' }], 'still unchanged');
      assertEquals(await (await rpcAs(morgan.token, 'answer_change_request', yes)).json(), 'applied', 'the runner approves');
      assertEquals(await titles(), [{ title: 'Corrected' }]);
      assertEquals(await (await rpcAs(morgan.token, 'undo_change_request', { p_id: asked.change_id })).json(), 'undone');
      assertEquals(await titles(), [{ title: 'Typed in the app' }], 'the undo puts it back');

      const gone = ok(
        await morganMcp.call('request_gym_workout_delete', { request_id: crypto.randomUUID(), workout_id }),
        'request_gym_workout_delete',
      );
      assertEquals((await titles()).length, 1, 'asking deleted nothing');
      assertEquals(await (await rpcAs(morgan.token, 'answer_change_request', { ...yes, p_id: gone.change_id })).json(), 'applied');
      assertEquals(await titles(), [], 'approved, the workout is gone');
      await level('add');
    });

    await t.step('a change to a routine the runner made waits for them, and a shared one is refused', async () => {
      const json = { 'Content-Type': 'application/json' };
      const post = async (path: string, body: unknown) => {
        const res = await rest(morgan.token, `/rest/v1/${path}`, {
          method: 'POST',
          headers: { ...json, Prefer: 'return=representation' },
          body: JSON.stringify(body),
        });
        assert(res.ok, `the runner's own ${path} (got ${res.status})`);
        return await res.json();
      };
      const answer = async (fn: string, body: unknown) => await post(`rpc/${fn}`, body);
      const [{ id: routine_id }] = await post('gym_routines?select=id', { author_id: morgan.userId, title: 'E2E typed routine', exercise_count: 1 });
      const [{ id: exercise_id }] = await post('gym_routine_exercises?select=id', { routine_id, exercise_name: 'Back squat', position: 0 });
      await post('gym_routine_sets?select=id', { routine_exercise_id: exercise_id, set_index: 0, target_reps_min: 5, target_reps_max: 5, target_weight_kg: 80 });
      const stored = async () =>
        await (await rest(
          morgan.token,
          `/rest/v1/gym_routines?select=title,exercises:gym_routine_exercises(exercise_name,sets:gym_routine_sets(target_weight_kg))&exercises.order=position&id=eq.${routine_id}`,
        )).json();
      const before = [{ title: 'E2E typed routine', exercises: [{ exercise_name: 'Back squat', sets: [{ target_weight_kg: 80 }] }] }];
      const args = {
        request_id: crypto.randomUUID(),
        routine_id,
        title: 'E2E corrected routine',
        unit: 'kg',
        exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 85 }] }, { name: 'Plank', modality: 'time', sets: [{ duration_s: 60 }] }],
      };
      refused(await morganMcp.call('request_gym_routine_edit', args), 'request_gym_routine_edit without the edit level');
      await setLevel(morgan.token, clientId, 'edit');
      try {
        const asked = ok(await morganMcp.call('request_gym_routine_edit', args), 'request_gym_routine_edit');
        assertEquals([asked.kind, asked.routine_id, asked.status, asked.fields], ['gym_routine', routine_id, 'waiting', ['exercises', 'title']]);
        assertEquals(await stored(), before, 'asking changed nothing');
        assertEquals(await answer('answer_change_request', { p_id: asked.change_id, p_approve: true }), 'applied', 'the runner approves');
        assertEquals(await stored(), [{
          title: 'E2E corrected routine',
          exercises: [{ exercise_name: 'Back squat', sets: [{ target_weight_kg: 85 }] }, { exercise_name: 'Plank', sets: [{ target_weight_kg: null }] }],
        }]);
        assertEquals(await answer('undo_change_request', { p_id: asked.change_id }), 'undone');
        assertEquals(await stored(), before, 'the undo puts every exercise and set back');

        const share = async (on: boolean) => {
          const res = await rest(morgan.token, `/rest/v1/gym_routines?id=eq.${routine_id}`, {
            method: 'PATCH',
            headers: json,
            body: JSON.stringify({ is_public_template: on }),
          });
          await res.body?.cancel();
          assert(res.ok, `the runner ${on ? 'shares' : 'unshares'} the routine (got ${res.status})`);
        };
        await share(true);
        refused(
          await morganMcp.call('request_gym_routine_edit', { request_id: crypto.randomUUID(), routine_id, title: 'Shared, renamed' }),
          'request_gym_routine_edit of a shared routine',
        );
        refused(
          await morganMcp.call('request_gym_routine_delete', { request_id: crypto.randomUUID(), routine_id }),
          'request_gym_routine_delete of a shared routine',
        );
        await share(false);

        const gone = ok(
          await morganMcp.call('request_gym_routine_delete', { request_id: crypto.randomUUID(), routine_id }),
          'request_gym_routine_delete',
        );
        assertEquals((await stored()).length, 1, 'asking deleted nothing');
        assertEquals(await answer('answer_change_request', { p_id: gone.change_id, p_approve: true }), 'applied');
        assertEquals(await stored(), [], 'approved, the routine is in Recently deleted');
      } finally {
        await setLevel(morgan.token, clientId, 'add');
      }
    });

    await t.step('a change to a run or a saved meal waits for the runner, and needs the edit level', async () => {
      const json = { 'Content-Type': 'application/json' };
      const add = async (table: string, row: Record<string, unknown>) => {
        const res = await rest(runner.token, `/rest/v1/${table}`, {
          method: 'POST',
          headers: { ...json, Prefer: 'return=representation' },
          body: JSON.stringify(row),
        });
        assertEquals(res.status, 201, `first-party ${table}`);
        return (await res.json())[0];
      };
      const answer = async (fn: string, body: unknown) =>
        await (await rest(runner.token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) })).json();
      const run = await add('runs', {
        user_id: runner.userId,
        started_at: '2019-03-01T08:00:00Z',
        duration_s: 1800,
        distance_m: 5000,
        source: 'app',
        activity_type: 'run',
        metadata: { title: 'Typed in the app' },
      });
      const meal = await add('meal_templates', { user_id: runner.userId, name: 'E2E porridge', meal_slot: 'breakfast', item_count: 1 });
      const read = async (path: string) => await (await rest(runner.token, `/rest/v1/${path}`)).json();
      try {
        await add('meal_template_items', { template_id: meal.id, position: 0, item_name: 'E2E porridge', calories: 300 });
        const asks = [
          {
            tool: 'request_run_edit',
            args: { request_id: crypto.randomUUID(), run_id: run.id, title: 'Corrected', activity_type: 'walk' },
            fields: ['activity_type', 'title'],
            now: async () => (await read(`runs?select=activity_type,metadata&id=eq.${run.id}`))[0],
            before: { activity_type: 'run', metadata: { title: 'Typed in the app' } },
            after: { activity_type: 'walk', metadata: { title: 'Corrected' } },
          },
          {
            tool: 'request_saved_meal_edit',
            args: { request_id: crypto.randomUUID(), saved_meal_id: meal.id, name: 'E2E porridge, corrected' },
            fields: ['name'],
            now: async () => (await read(`meal_templates?select=name&id=eq.${meal.id}`))[0],
            before: { name: 'E2E porridge' },
            after: { name: 'E2E porridge, corrected' },
          },
        ];
        for (const { tool, args } of asks) refused(await runnerMcp.call(tool, args), `${tool} without the edit level`);
        await setLevel(runner.token, clientId, 'edit');
        for (const { tool, args, fields, now, before, after } of asks) {
          const asked = ok(await runnerMcp.call(tool, args), tool);
          assertEquals([asked.status, [...asked.fields].sort(), asked.repeated], ['waiting', fields, false], tool);
          const again = ok(await runnerMcp.call(tool, args), `${tool} sent twice`);
          assertEquals([again.change_id, again.repeated], [asked.change_id, true], `${tool}: a retry asks nothing new`);
          assertEquals(await now(), before, `${tool}: asking changed nothing`);
          const waiting = ok(await runnerMcp.call('list_waiting_changes', {}), 'list_waiting_changes').waiting;
          // deno-lint-ignore no-explicit-any
          assert(waiting.some((w: any) => w.change_id === asked.change_id), `${tool}: the app sees it waiting`);
          assertEquals(await answer('answer_change_request', { p_id: asked.change_id, p_approve: true }), 'applied', `${tool}: the runner approves`);
          assertEquals(await now(), after, `${tool}: approved, it applies`);
          assertEquals(await answer('undo_change_request', { p_id: asked.change_id }), 'undone', `${tool}: the runner undoes it`);
          assertEquals(await now(), before, `${tool}: the undo puts it back`);
        }
        const onPhone = async (metadata: Record<string, unknown>) => {
          const res = await rest(runner.token, `/rest/v1/runs?id=eq.${run.id}`, {
            method: 'PATCH',
            headers: { ...json, Prefer: 'return=representation' },
            body: JSON.stringify({ metadata }),
          });
          assertEquals([res.status, (await res.json()).length], [200, 1], 'the runner changes the run on the phone');
        };
        const [{ now: runNow }] = asks;
        const late = { request_id: crypto.randomUUID(), run_id: run.id, title: 'From the app', activity_type: 'walk' };
        const overtaken = ok(await runnerMcp.call('request_run_edit', late), 'request_run_edit before a change on the phone');
        await onPhone({ title: 'Typed in the app', notes: 'Written on the phone' });
        const kept = { activity_type: 'run', metadata: { title: 'Typed in the app', notes: 'Written on the phone' } };
        assertEquals(await answer('answer_change_request', { p_id: overtaken.change_id, p_approve: true }), 'stale', 'a run changed on the phone meanwhile is not changed over it');
        assertEquals(await runNow(), kept, 'and stays as the phone has it');
        const stands = ok(await runnerMcp.call('request_run_edit', late), 'request_run_edit asking how a stale request stands');
        assertEquals([stands.change_id, stands.status, stands.repeated], [overtaken.change_id, 'stale', true], 'the app is told it was stale');

        const applied = ok(
          await runnerMcp.call('request_run_edit', { request_id: crypto.randomUUID(), run_id: run.id, activity_type: 'walk' }),
          'request_run_edit before an undo',
        );
        assertEquals(await answer('answer_change_request', { p_id: applied.change_id, p_approve: true }), 'applied', 'the runner approves it');
        await onPhone({ title: 'Renamed on the phone', notes: 'Written on the phone' });
        assertEquals(await answer('undo_change_request', { p_id: applied.change_id }), 'stale', 'an edit is not undone over a later change on the phone');
        assertEquals(
          await runNow(),
          { activity_type: 'walk', metadata: { title: 'Renamed on the phone', notes: 'Written on the phone' } },
          'which stands beside the approved change',
        );
        const typed = await add('runs', {
          user_id: runner.userId,
          started_at: '2019-03-02T08:00:00Z',
          duration_s: 1800,
          distance_m: 5000,
          source: 'app',
          activity_type: 'run',
          metadata: { manual_entry: true },
        });
        try {
          const figures = async () => {
            const [r] = await read(`runs?select=distance_m,duration_s,started_at&id=eq.${typed.id}`);
            return [r.distance_m, r.duration_s, Date.parse(r.started_at)];
          };
          const fix = (run_id: string, change: Record<string, unknown>) =>
            runnerMcp.call('request_run_edit', { request_id: crypto.randomUUID(), run_id, ...change });
          refused(await fix(run.id, { distance_m: 5100 }), "request_run_edit: a recorded run's distance");
          refused(await fix(typed.id, { duration_s: 600 }), 'request_run_edit: a time no one runs');
          refused(await fix(typed.id, { started_at: '2019-03-01T08:05:00Z' }), 'request_run_edit: a start on top of another run');
          const asked = ok(
            await fix(typed.id, { distance_m: 5100, duration_s: 1750, started_at: '2019-03-02T09:00:00Z' }),
            'request_run_edit: a typed run corrected',
          );
          assertEquals([asked.status, [...asked.fields].sort()], ['waiting', ['distance_m', 'duration_s', 'started_at']]);
          assertEquals(await figures(), [5000, 1800, Date.parse('2019-03-02T08:00:00Z')], 'asking for a correction changed nothing');
          assertEquals(await answer('answer_change_request', { p_id: asked.change_id, p_approve: true }), 'applied', 'the runner approves the correction');
          assertEquals(await figures(), [5100, 1750, Date.parse('2019-03-02T09:00:00Z')], 'approved, the figures are corrected');
          assertEquals(await answer('undo_change_request', { p_id: asked.change_id }), 'undone', 'the runner undoes the correction');
          assertEquals(await figures(), [5000, 1800, Date.parse('2019-03-02T08:00:00Z')], 'and the figures are back');
        } finally {
          await (await rest(runner.token, `/rest/v1/runs?id=eq.${typed.id}`, { method: 'DELETE' })).body?.cancel();
        }
      } finally {
        await setLevel(runner.token, clientId, 'add');
        for (const path of [`runs?id=eq.${run.id}`, `meal_templates?id=eq.${meal.id}`]) {
          await (await rest(runner.token, `/rest/v1/${path}`, { method: 'DELETE' })).body?.cancel();
        }
      }
    });

    await t.step('display settings are read, one is changed only by the runner\'s answer, and every other setting is refused', async () => {
      const json = { 'Content-Type': 'application/json' };
      const rpcAs = (token: string, fn: string, body: unknown) =>
        rest(token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) });
      const prefs = async () =>
        (await (await rest(morgan.token, `/rest/v1/user_settings?select=prefs&user_id=eq.${morgan.userId}`)).json())[0]?.prefs ?? {};
      const before = await prefs();
      const listed = ok(await morganMcp.call('list_settings', {}), 'list_settings').settings;
      assertEquals(
        // deno-lint-ignore no-explicit-any
        listed.map((s: any) => s.setting),
        ['default_activity_type', 'preferred_unit', 'units_pace_format', 'week_start_day', 'weight_unit'],
        'the five settings and no other',
      );
      // deno-lint-ignore no-explicit-any
      const held = listed.find((s: any) => s.setting === 'week_start_day').value;
      const value = held === 'sunday' ? 'monday' : 'sunday';
      const ask = (setting: string, to: string | null) =>
        morganMcp.call('request_setting_change', { request_id: crypto.randomUUID(), setting, value: to });

      for (const setting of ['privacy_default', 'privacy_zones', 'body_weight_kg', 'hr_zones', 'push_notifications', 'safety_overdue_minutes', 'map_style', 'not_a_setting']) {
        refused(await ask(setting, 'private'), `request_setting_change for ${setting}`);
      }
      refused(await ask('week_start_day', 'saturday'), 'request_setting_change with a value off the list');
      refused(await ask('week_start_day', value), 'request_setting_change without the edit level');
      const direct = await rpcAs(morganMcp.token, 'mcp_request_setting_change', {
        payload: { request_id: crypto.randomUUID(), setting: 'privacy_default', value: 'public' },
      });
      await direct.body?.cancel();
      assert(direct.status >= 400, `the database refuses another setting to the app's own token (got ${direct.status})`);

      const level = (to: string) => setLevel(morgan.token, clientId, to);
      await level('edit');
      refused(await ask('privacy_default', 'public'), 'request_setting_change for privacy_default at the edit level');
      const asked = ok(await ask('week_start_day', value), 'request_setting_change');
      assertEquals([asked.status, asked.setting], ['waiting', 'week_start_day']);
      assertEquals(await prefs(), before, 'asking changed nothing');
      const yes = { p_id: asked.change_id, p_approve: true };
      const byApp = await rpcAs(morganMcp.token, 'answer_change_request', yes);
      await byApp.body?.cancel();
      assert(byApp.status === 401 || byApp.status === 403, `a connector token cannot approve (got ${byApp.status})`);
      assertEquals(await (await rpcAs(morgan.token, 'answer_change_request', yes)).json(), 'applied', 'the runner approves');
      assertEquals(await prefs(), { ...before, week_start_day: value }, 'that setting changed and no other');
      assertEquals(await (await rpcAs(morgan.token, 'undo_change_request', { p_id: asked.change_id })).json(), 'undone');
      assertEquals(await prefs(), before, 'the undo puts it back');
      await level('add');
    });

    await t.step('run titles and notes reach an app only after the runner allows that app, and heart rate is held back', async () => {
      const json = { 'Content-Type': 'application/json' };
      const rpcAs = (token: string, fn: string, body: unknown) =>
        rest(token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) });
      const WORDS = /Canal out and back|Shins sore|Threshold blocks|Sat at 158/;
      const made = await rest(morgan.token, '/rest/v1/runs', {
        method: 'POST',
        headers: { ...json, Prefer: 'return=representation' },
        body: JSON.stringify(
          [
            { started_at: '2019-04-02T08:00:00Z', metadata: { title: 'Canal out and back', notes: 'Shins sore on the cobbles' } },
            { started_at: '2019-04-03T08:00:00Z', metadata: { title: 'Threshold blocks', notes: 'Sat at 158 bpm for the last one' } },
          ].map((r) => ({ ...r, user_id: morgan.userId, duration_s: 1800, distance_m: 5000, source: 'app', activity_type: 'run' })),
        ),
      });
      assertEquals(made.status, 201, 'the runner saves two runs with a title and a note');
      const ids: string[] = (await made.json()).map((r: { id: string }) => r.id);
      const choose = async (p_allowed: boolean) => {
        const res = await rpcAs(morgan.token, 'set_connector_run_notes', { p_client_id: clientId, p_allowed });
        await res.body?.cancel();
        assert(res.status < 300, `the runner sets the choice to ${p_allowed} (got ${res.status})`);
      };
      const chosen = async () =>
        (await (await rpcAs(morgan.token, 'list_connector_run_notes', {})).json()).find(
          (a: { client_id: string }) => a.client_id === clientId,
        )?.run_notes_allowed;
      try {
        assertEquals(await chosen(), false, 'off until the runner turns it on');
        const off = await morganMcp.call('list_run_notes', {});
        refused(off, 'list_run_notes before the runner allows it');
        assert(!WORDS.test(JSON.stringify(off)), 'the refusal carries nothing of a title or note');
        const direct = await rpcAs(morganMcp.token, 'mcp_list_run_notes', {});
        const directText = await direct.text();
        assert(direct.status >= 400 && !WORDS.test(directText), `the database refuses the app's own token too (got ${direct.status})`);
        const self = await rpcAs(morganMcp.token, 'set_connector_run_notes', { p_client_id: clientId, p_allowed: true });
        await self.body?.cancel();
        assert(self.status >= 400, `the app cannot allow itself (got ${self.status})`);
        assertEquals(await chosen(), false);

        await choose(true);
        const body = ok(await morganMcp.call('list_run_notes', { before: '2019-04-04T00:00:00Z', limit: 2 }), 'list_run_notes');
        assertEquals(
          // deno-lint-ignore no-explicit-any
          body.runs.map((r: any) => [r.run_id, r.title, r.notes, r.notes_held_back]),
          [
            [ids[1], 'Threshold blocks', null, true],
            [ids[0], 'Canal out and back', 'Shins sore on the cobbles', false],
          ],
          'both runs, the note that mentions heart rate held back',
        );
        assertEquals(body.held_back, 1);
        assert(!JSON.stringify(body).includes('158'), 'the held-back note is nowhere in the reply');

        await choose(false);
        const again = await morganMcp.call('list_run_notes', {});
        refused(again, 'list_run_notes after the runner turns it off');
        assert(!WORDS.test(JSON.stringify(again)), 'and that refusal carries nothing either');
      } finally {
        await choose(false);
        for (const id of ids) await (await rest(morgan.token, `/rest/v1/runs?id=eq.${id}`, { method: 'DELETE' })).body?.cancel();
      }
    });

    await t.step('a run an app asks to delete leaves public reads when the runner approves, and comes back on undo', async () => {
      const json = { 'Content-Type': 'application/json' };
      const made = await rest(runner.token, '/rest/v1/runs', {
        method: 'POST',
        headers: { ...json, Prefer: 'return=representation' },
        body: JSON.stringify({
          user_id: runner.userId,
          started_at: '2019-03-02T08:00:00Z',
          duration_s: 1800,
          distance_m: 5000,
          source: 'app',
          activity_type: 'run',
          is_public: true,
          metadata: { title: 'Typed in the app, public' },
        }),
      });
      assertEquals(made.status, 201, 'the runner adds a public run');
      const [{ id: run_id }] = await made.json();
      const answer = async (fn: string, body: unknown) =>
        await (await rest(runner.token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) })).json();
      const count = async (token: string, table: string) => (await (await rest(token, `/rest/v1/${table}?select=id&id=eq.${run_id}`)).json()).length;
      const seen = async () => [await count(runner.token, 'runs'), await count(alex.token, 'public_runs')];
      const args = { request_id: crypto.randomUUID(), run_id };
      try {
        refused(await runnerMcp.call('request_run_delete', args), 'request_run_delete without the edit level');
        await setLevel(runner.token, clientId, 'edit');
        const asked = ok(await runnerMcp.call('request_run_delete', args), 'request_run_delete');
        assertEquals([asked.status, asked.action, asked.fields, asked.run_id, asked.repeated], ['waiting', 'delete', null, run_id, false]);
        const again = ok(await runnerMcp.call('request_run_delete', args), 'request_run_delete sent twice');
        assertEquals([again.change_id, again.repeated], [asked.change_id, true], 'a retry asks nothing new');
        assertEquals(await seen(), [1, 1], 'asking deleted nothing');
        const yes = { p_id: asked.change_id, p_approve: true };
        const byApp = await rest(runnerMcp.token, '/rest/v1/rpc/answer_change_request', { method: 'POST', headers: json, body: JSON.stringify(yes) });
        await byApp.body?.cancel();
        assert(byApp.status === 401 || byApp.status === 403, `a connector token cannot approve (got ${byApp.status})`);
        assertEquals(await answer('answer_change_request', yes), 'applied', 'the runner approves');
        assertEquals(await seen(), [0, 0], 'approved, the run is gone for its owner and from public reads at once');
        refused(
          await runnerMcp.call('request_run_edit', { request_id: crypto.randomUUID(), run_id, activity_type: 'walk' }),
          'request_run_edit on a run in Recently deleted',
        );
        assertEquals(await answer('undo_change_request', { p_id: asked.change_id }), 'undone', 'the runner restores it');
        assertEquals(await seen(), [1, 1], 'restored, it is public again');
      } finally {
        await setLevel(runner.token, clientId, 'add');
        await (await rest(runner.token, `/rest/v1/runs?id=eq.${run_id}`, { method: 'DELETE' })).body?.cancel();
      }
    });

    await t.step('a correction to a meal the runner logged waits for them, and the day follows their answer', async () => {
      const json = { 'Content-Type': 'application/json' };
      const answer = async (fn: string, body: unknown) =>
        await (await rest(runner.token, `/rest/v1/rpc/${fn}`, { method: 'POST', headers: json, body: JSON.stringify(body) })).json();
      const added = await rest(runner.token, '/rest/v1/food_log', {
        method: 'POST',
        headers: { ...json, Prefer: 'return=representation' },
        body: JSON.stringify({ user_id: runner.userId, item_name: 'E2E typed in the app', meal_slot: 'lunch', calories: 300 }),
      });
      assertEquals(added.status, 201, 'first-party food_log');
      const entry_id: string = (await added.json())[0].id;
      const kcal = async () => (await (await rest(runner.token, `/rest/v1/food_log?select=calories&id=eq.${entry_id}`)).json())[0]?.calories;
      try {
        const args = { request_id: crypto.randomUUID(), entry_id, calories: 450 };
        refused(await runnerMcp.call('update_food_entry', { entry_id, calories: 450 }), 'update_food_entry on an entry the runner logged');
        refused(await runnerMcp.call('request_food_entry_edit', args), 'request_food_entry_edit without the edit level');
        await setLevel(runner.token, clientId, 'edit');
        const asked = ok(await runnerMcp.call('request_food_entry_edit', args), 'request_food_entry_edit');
        assertEquals([asked.kind, asked.status, asked.fields, asked.repeated], ['food', 'waiting', ['calories'], false]);
        const again = ok(await runnerMcp.call('request_food_entry_edit', args), 'request_food_entry_edit sent twice');
        assertEquals([again.change_id, again.repeated], [asked.change_id, true], 'a retry asks nothing new');
        assertEquals(await kcal(), 300, 'asking changed nothing');
        refused(await alexMcp.call('request_food_entry_edit', { ...args, request_id: crypto.randomUUID() }), "request_food_entry_edit on another runner's entry");
        assertEquals(await answer('answer_change_request', { p_id: asked.change_id, p_approve: true }), 'applied', 'the runner approves');
        assertEquals(await kcal(), 450, 'approved, it applies');
        assertEquals(await answer('undo_change_request', { p_id: asked.change_id }), 'undone', 'the runner undoes it');
        assertEquals(await kcal(), 300, 'the undo puts it back');
      } finally {
        await setLevel(runner.token, clientId, 'add');
        await (await rest(runner.token, `/rest/v1/food_log?id=eq.${entry_id}`, { method: 'DELETE' })).body?.cancel();
      }
    });

    await t.step('saved routes are listed without where they are, and no app may change one yet', async () => {
      const app = async (path: string) => {
        const res = await rest(alex.token, path);
        assertEquals(res.status, 200, `first-party ${path.split('?')[0]}`);
        return await res.json();
      };
      const mine = await app(`/rest/v1/routes?select=id,name,distance_m&user_id=eq.${alex.userId}&order=created_at.desc,id`);
      assert(mine.length > 0, 'alex has seeded routes');
      const listed = ok(await alexMcp.call('list_saved_routes', {}), 'list_saved_routes');
      assertEquals(
        // deno-lint-ignore no-explicit-any
        listed.routes.map((r: any) => [r.route_id, r.name, r.distance_m]).sort(),
        // deno-lint-ignore no-explicit-any
        mine.map((r: any) => [r.id, r.name, Math.round(r.distance_m)]).sort(),
        'their own routes as the app has them',
      );
      for (const word of ['waypoint', 'geom', 'start_point', '"lat', '"lng', 'description', 'slug']) {
        assert(!JSON.stringify(listed).includes(word), `the saved routes reply holds no ${word}`);
      }
      const change = { runner_agreed: true, route_id: mine[0].id };
      refused(await alexMcp.call('rename_route', { ...change, name: 'E2E renamed' }), 'rename_route without the edit level');
      const [run] = await app(`/rest/v1/runs?select=id,route_id&user_id=eq.${alex.userId}&limit=1`);
      refused(await alexMcp.call('link_run_to_route', { ...change, run_id: run.id }), 'link_run_to_route without the edit level');
      const [after] = await app(`/rest/v1/routes?select=name&id=eq.${mine[0].id}`);
      assertEquals(after.name, mine[0].name, 'the name is as it was');
      const raw = await rest(alexMcp.token, '/rest/v1/routes?select=waypoints&limit=1');
      await raw.body?.cancel();
      assert(raw.status === 401 || raw.status === 403, `a connector token cannot read routes itself (got ${raw.status})`);
    });

    await t.step('a saved meal is listed and logged once, and its tables stay out of reach', async () => {
      const add = async (table: string, row: Record<string, unknown>) => {
        const res = await rest(runner.token, `/rest/v1/${table}`, {
          method: 'POST',
          headers: { 'content-type': 'application/json', prefer: 'return=representation' },
          body: JSON.stringify(row),
        });
        assertEquals(res.status, 201, `first-party ${table}`);
        return (await res.json())[0];
      };
      const name = `E2E oats ${digits()}`;
      const meal = await add('meal_templates', { user_id: runner.userId, name, meal_slot: 'breakfast', item_count: 1 });
      try {
        await add('meal_template_items', { template_id: meal.id, position: 0, item_name: name, calories: 303.5, protein_g: 10.6, external_id: 'off:5000000000001' });
        const listed = ok(await runnerMcp.call('list_saved_meals', {}), 'list_saved_meals');
        // deno-lint-ignore no-explicit-any
        const mine = listed.saved_meals.find((m: any) => m.saved_meal_id === meal.id);
        assertEquals([mine?.name, mine?.per_serving], [name, { calories: 303.5, protein_g: 10.6, carbs_g: null, fat_g: null }]);
        const { food_list } = ok(await runnerMcp.call('get_saved_meal', { saved_meal_id: meal.id }), 'get_saved_meal');
        assert(food_list.length > 0 && food_list.every((f: { food_id?: string }) => f.food_id), 'its foods come with their ids');
        refused(await alexMcp.call('get_saved_meal', { saved_meal_id: meal.id }), "get_saved_meal on another runner's meal");
        const args = { saved_meal_id: meal.id, servings: 0.5, request_id: crypto.randomUUID() };
        const first = ok(await runnerMcp.call('log_saved_meal', args), 'log_saved_meal');
        const again = ok(await runnerMcp.call('log_saved_meal', args), 'log_saved_meal sent twice');
        assertEquals([again.repeated, again.logged], [true, first.logged], 'a retry answers the first entries');
        const rows = await rest(runner.token, `/rest/v1/food_log?select=meal_slot,calories,protein_g,carbs_g,product_ref&item_name=eq.${encodeURIComponent(name)}`);
        assertEquals(await rows.json(), [{ meal_slot: 'breakfast', calories: 151.8, protein_g: 5.3, carbs_g: null, product_ref: 'off:5000000000001' }]);
        refused(await alexMcp.call('log_saved_meal', { ...args, request_id: crypto.randomUUID() }), "log_saved_meal on another runner's meal");
        ok(await runnerMcp.call('delete_food_entry', { entry_id: first.logged[0].entry_id }), 'delete_food_entry takes it out');
        for (const table of ['meal_templates', 'meal_template_items', 'recipes', 'recipe_ingredients']) {
          const raw = await rest(runnerToken, `/rest/v1/${table}?select=id&limit=1`);
          await raw.body?.cancel();
          assert(raw.status === 401 || raw.status === 403, `a connector token cannot read ${table} itself (got ${raw.status})`);
        }
      } finally {
        await (await rest(runner.token, `/rest/v1/meal_templates?id=eq.${meal.id}`, { method: 'DELETE' })).body?.cancel();
      }
    });

    await t.step('water is added once, shown as the app has it, and taken back', async () => {
      // Yesterday in UTC has begun in every zone; today has not, west of it.
      const drink = { request_id: crypto.randomUUID(), date: isoDay(new Date(Date.now() - 86_400_000)), amount: 500, unit: 'ml' };
      const added = ok(await alexMcp.call('add_water', drink), 'add_water');
      const inApp = async () => {
        const res = await rest(alex.token, `/rest/v1/water_intake?select=ml&user_id=eq.${alex.userId}&day=eq.${added.date}`);
        assertEquals(res.status, 200, 'first-party water_intake');
        return (await res.json())[0].ml;
      };
      assertEquals(added.day_total_ml, await inApp(), 'the reply is the total the app shows');
      assertEquals(ok(await alexMcp.call('add_water', drink), 'add_water again').day_total_ml, added.day_total_ml, 'a retry adds nothing');
      const total = { request_id: crypto.randomUUID(), date: added.date, amount: 1, unit: 'ml' };
      refused(await alexMcp.call('request_water_total', total), 'request_water_total without the edit level');
      const back = ok(await alexMcp.call('correct_added_water', { addition_id: added.addition_id, amount: 0, unit: 'ml' }), 'correct_added_water');
      assertEquals(back.day_total_ml, added.day_total_ml - 500, 'what it added is gone');
      assertEquals(await inApp(), back.day_total_ml, 'in the app too');
      const raw = await rest(alexMcp.token, '/rest/v1/water_app_additions?select=ml&limit=1');
      await raw.body?.cancel();
      assert(raw.status === 401 || raw.status === 403, `a connector token cannot read the additions (got ${raw.status})`);
    });

    await t.step('a nutrition plan is set and read back as the app has it, and a weight is saved and never comes back', async () => {
      const title = `Connector plan ${crypto.randomUUID().slice(0, 8)}`;
      const plan = { title, target_calories: 2500, target_protein_g: 130 };
      const set = ok(await alexMcp.call('set_nutrition_plan', plan), 'set_nutrition_plan');
      assertEquals(set.created, true, 'with no plan followed, one is made');
      const inApp = await rest(alex.token, `/rest/v1/nutrition_plans?select=id,target_calories&author_id=eq.${alex.userId}&title=eq.${encodeURIComponent(title)}`);
      assertEquals(inApp.status, 200, 'first-party nutrition_plans');
      const plans = await inApp.json();
      assertEquals(plans.map((p: { target_calories: number }) => p.target_calories), [2500], 'the app holds the plan');
      const read = ok(await alexMcp.call('get_nutrition_plan', {}), 'get_nutrition_plan');
      assertEquals([read.following, read.plan.title, read.written_by_runner], [true, title, true], 'and the runner follows it');
      refused(await alexMcp.call('set_nutrition_plan', { ...plan, target_calories: 2700 }), 'set_nutrition_plan over a plan the runner follows');
      assertEquals(ok(await alexMcp.call('set_nutrition_plan', plan), 'set_nutrition_plan again').created, false, 'the same plan again saves nothing twice');

      const entry = { request_id: crypto.randomUUID(), amount: 187.3, unit: 'lb' };
      const first = await alexMcp.call('log_body_weight', entry);
      assertEquals(Object.keys(ok(first, 'log_body_weight')).sort(), ['date', 'repeated', 'saved']);
      const again = await alexMcp.call('log_body_weight', entry);
      assertEquals(ok(again, 'log_body_weight again').repeated, true, 'a retry saves nothing twice');
      const bad = await alexMcp.call('log_body_weight', { ...entry, request_id: crypto.randomUUID(), amount: 9393.9 });
      refused(bad, 'log_body_weight out of range');
      assert(!/187\.3|84\.9|9393/.test(JSON.stringify([first, again, bad])), 'no weight is in a reply or a refusal');
      const held = await rest(alex.token, `/rest/v1/body_metrics?select=id,weight_kg&user_id=eq.${alex.userId}&order=recorded_at.desc`);
      assertEquals(held.status, 200, 'first-party body_metrics');
      const weights = await held.json();
      assertEquals(weights.filter((w: { weight_kg: number }) => w.weight_kg === 84.96).length, 1, 'the app holds the one entry, in kg');
      assertEquals(weights[0].weight_kg, 84.96, 'as the newest, which the targets read');
      const raw = await rest(alexMcp.token, '/rest/v1/body_metrics?select=weight_kg&limit=1');
      await raw.body?.cancel();
      assert(raw.status === 401 || raw.status === 403, `a connector token cannot read a weight (got ${raw.status})`);
      await (await rest(alex.token, `/rest/v1/body_metrics?id=eq.${weights[0].id}`, { method: 'DELETE' })).body?.cancel();
      await (await rest(alex.token, `/rest/v1/nutrition_plans?id=eq.${plans[0].id}`, { method: 'DELETE' })).body?.cancel();
    });

    await t.step('PostgREST: own ids read, track, metadata and writes refused', async () => {
      const own = await rest(runnerToken, '/rest/v1/runs?select=id&limit=1');
      assertEquals(own.status, 200, 'the connector role reads run ids (positive control)');
      await own.body?.cancel();
      for (const path of [
        '/rest/v1/runs?select=id,track_url&limit=1',
        '/rest/v1/runs?select=metadata&limit=1',
        '/rest/v1/gym_workouts?select=metadata&limit=1',
      ]) {
        const res = await rest(runnerToken, path);
        await res.body?.cancel();
        assert(res.status !== 200, `${path} refused (got ${res.status})`);
      }
      const insert = await rest(runnerToken, '/rest/v1/food_log', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ item_name: 'direct', started_at: new Date().toISOString() }),
      });
      await insert.body?.cancel();
      assert(insert.status >= 400, `a direct food_log insert is refused (got ${insert.status})`);
      const del = await rest(runnerToken, '/rest/v1/runs?id=not.is.null', { method: 'DELETE' });
      await del.body?.cancel();
      assert(del.status >= 400, `a direct runs delete is refused (got ${del.status})`);
      assert((await ownRunIds(runner)).has(loggedRunId), 'the runner\'s runs are all still there');
    });

    await t.step('Storage: the runs bucket lists nothing', async () => {
      const res = await rest(runnerToken, '/storage/v1/object/list/runs', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ prefix: `${runner.userId}/`, limit: 10 }),
      });
      const text = await res.text();
      let items = -1;
      try {
        const j = JSON.parse(text);
        items = Array.isArray(j) ? j.length : -1;
      } catch { /* not a list */ }
      assert(res.status >= 400 || items === 0, `the runs bucket is closed (HTTP ${res.status}, ${items} items)`);
    });

    await t.step('export-data refuses a connector token', async () => {
      const res = await rest(runnerToken, '/functions/v1/export-data', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: '{}',
      });
      // The platform's verify_jwt gate may refuse the token first (401);
      // past it, refuseConnectorTokens answers 403 before any read.
      const error = await errorOf(res);
      assert(res.status === 401 || res.status === 403, `export-data answered ${res.status}`);
      if (res.status === 403) assertEquals(error, 'connector_token_not_allowed');
    });

    await t.step('a revoked grant is refused at once', async () => {
      // Its own client, so revoking it leaves the grant the steps above use.
      const revokedName = 'Claude (connector e2e, revoked)';
      const revokedClient = await registerClient(as, revokedName);
      const token = await connect(as, revokedClient, revokedName, alex);
      const conn = new Connector(token);
      assertEquals((await conn.initialize()).status, 200, 'the grant works before it is revoked');
      const revoke = await fetch(`${BASE}/auth/v1/user/oauth/grants?client_id=${revokedClient}`, {
        method: 'DELETE',
        headers: { apikey: ANON_KEY, authorization: `Bearer ${alex.token}` },
      });
      await revoke.body?.cancel();
      assert(revoke.ok, `revoking the grant answered ${revoke.status}`);
      assertEquals((await conn.initialize()).status, 401, 'the mcp function refuses the revoked token');
      const direct = await rest(token, '/rest/v1/runs?select=id');
      const rows = direct.status === 200 ? (await direct.json()).length : (await direct.body?.cancel(), 0);
      assertEquals(rows, 0, 'PostgREST reads nothing with the revoked token');
      assertEquals((await alexMcp.initialize()).status, 200, 'the other grant still works');
    });

    for (const { app, redirectUris } of APP_REDIRECTS) {
      await t.step(`${app}: signs in at its own redirect address and calls a tool; any other address is refused`, async () => {
        const name = `${app} (connector e2e, redirect)`;
        for (const uri of redirectUris) {
          const id = await registerClient(as, name, redirectUris);
          const wrong = await startAuthorize(as, id, `${uri}/other`, randomB64url(32), randomB64url(16));
          assertEquals(wrong.status, 400, `an address beside ${uri} is refused`);
          assertEquals(wrong.headers.get('location'), null, 'a refused address is never redirected to');

          const conn = new Connector(await connect(as, id, name, morgan, uri));
          assertEquals((await conn.initialize()).status, 200, `initialize after ${uri}`);
          ok(await conn.call('get_goals', {}), `get_goals after ${uri}`);
        }
      });
    }

    await t.step('Auth answers a client it has approved before with the finished redirect and no client name', async () => {
      // What the consent page's own confirmation rests on (web
      // lib/oauth/consent.ts, loadConsentRequest): a change here changes it.
      const [first, second] = ['https://one.example/callback', 'https://two.example/callback'];
      const name = 'Connector e2e, approved before';
      const id = await registerClient(as, name, [first, second]);
      await connect(as, id, name, morgan, first);
      const authorize = await startAuthorize(as, id, second, randomB64url(32), randomB64url(16));
      const authorizationId = new URL(authorize.headers.get('location') ?? '', BASE).searchParams.get('authorization_id');
      assert(authorizationId, 'the consent redirect carries an authorization_id');
      const headers = { apikey: ANON_KEY, authorization: `Bearer ${morgan.token}` };
      const details = await fetch(`${BASE}/auth/v1/oauth/authorizations/${authorizationId}`, { headers });
      assertEquals(details.status, 200, 'the lookup of an approved client');
      const d = await details.json();
      assertEquals(Object.keys(d), ['redirect_url'], 'the answer is the redirect alone');
      assertEquals(new URL(d.redirect_url).host, 'two.example', 'at the address this request asked for');
      const grants = await fetch(`${BASE}/auth/v1/user/oauth/grants`, { headers });
      assertEquals(grants.status, 200, 'the grant list');
      const listed: Array<{ client: { id: string } }> = await grants.json();
      assert(listed.some((g) => g.client.id === id), 'the approved client is on the grant list the page reads');
      const appName = await fetch(`${BASE}/rest/v1/rpc/connector_request_app_name`, {
        method: 'POST',
        headers: { ...headers, 'content-type': 'application/json' },
        body: JSON.stringify({ p_authorization_id: authorizationId }),
      });
      assertEquals([appName.status, await appName.json()], [200, name], 'the database names the app the answer left out');
      // Allowing it again records the page through the request Auth approved by itself.
      await recordConsentPage(morgan, authorizationId, 3);
    });

    await t.step('an app with no consent page on record gets what the oldest one listed, with its token too', async () => {
      const name = 'Connector e2e, no page on record';
      const id = await registerClient(as, name);
      const token = await connect(as, id, name, morgan, CLAUDE_CALLBACK, null);
      const headers = { apikey: ANON_KEY, authorization: `Bearer ${token}`, 'content-type': 'application/json' };
      const rpc = (fn: string, body: unknown) =>
        fetch(`${BASE}/rest/v1/rpc/${fn}`, { method: 'POST', headers, body: JSON.stringify(body) });
      const page = await rpc('mcp_consent_page', {});
      assertEquals([page.status, await page.json()], [200, 1], 'the version the database holds it to');
      const goals = await rpc('mcp_get_goals', {});
      assertEquals(await errorOf(goals), 'MCPF1', 'goals, which that page did not list, are refused');
      const own = await rpc('record_connector_consent', { p_authorization_id: 'x', p_page_version: 3 });
      assert(!own.ok, 'the app cannot record a page for itself');
      await own.body?.cancel();
    });

    // Last: it spends the runner's minute.
    await t.step('the per-minute ceiling refuses tool calls past it', async () => {
      let refusal = '';
      for (let i = 0; i < 40 && !refusal; i++) {
        const r = await runnerMcp.callAtOnce('list_session_plans', {});
        if (r.isError) refusal = textOf(r);
      }
      assert(refusal.includes("Threkir's limit"), `the ceiling refused a call (got "${refusal.slice(0, 120)}")`);
    });
  },
});
