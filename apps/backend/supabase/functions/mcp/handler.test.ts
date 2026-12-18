import { assert, assertEquals, assertMatch, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps, type SessionCheck } from './handler.ts';
import type { RunRow } from './lib.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const PRM = `${RESOURCE}/.well-known/oauth-protected-resource`;
const NOW = Date.parse('2026-12-18T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const CONNECTOR_TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'authenticated' });
const APP_SESSION_TOKEN = jwt({ sub: 'user-a', exp: 4_000_000_000, role: 'authenticated' });

const ROW: RunRow = {
  id: 'run-1',
  started_at: '2026-12-17T06:30:00Z',
  activity_type: 'run',
  distance_m: 8000,
  duration_s: 2400,
  elevation_gain_m: 40,
  is_dnf: false,
  source: 'app',
};

interface Calls {
  session: string[];
  runs: Array<{ token: string; userId: string; sinceIso: string; limit: number }>;
}

function setup(over: Partial<McpDeps> = {}, rows: RunRow[] = [ROW]) {
  const calls: Calls = { session: [], runs: [] };
  const handler = makeMcpHandler({
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: ['https://claude.ai'],
    checkSession: (token): Promise<SessionCheck> => {
      calls.session.push(token);
      return Promise.resolve('live');
    },
    listRecentRuns: (token, userId, opts) => {
      calls.runs.push({ token, userId, ...opts });
      return Promise.resolve(rows);
    },
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    now: () => NOW,
    ...over,
  });
  return { handler, calls };
}

function rpc(body: unknown, headers: Record<string, string> = {}): Request {
  return new Request(RESOURCE, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      'MCP-Protocol-Version': '2025-06-18',
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });

/// The SDK answers a POST as one SSE event; pull the JSON-RPC message out.
async function message(res: Response): Promise<Record<string, any>> {
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}

Deno.test('switched off, every path is a 404, discovery included, and nothing is checked', async () => {
  const { handler, calls } = setup({ enabled: false });
  for (const req of [new Request(PRM), rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN))]) {
    const res = await handler(req);
    assertEquals(res.status, 404);
    assertEquals(res.headers.get('WWW-Authenticate'), null);
  }
  assertEquals(calls.session.length, 0);
  assertEquals(calls.runs.length, 0);
});

Deno.test('only MCP_CONNECTOR_ENABLED=true switches it on', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, "enabled: Deno.env.get('MCP_CONNECTOR_ENABLED') === 'true'");
});

Deno.test('protected resource metadata is public and names Supabase Auth', async () => {
  const { handler, calls } = setup();
  const res = await handler(new Request(PRM));
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.resource, RESOURCE);
  assertEquals(body.authorization_servers, ['https://ref.supabase.co/auth/v1']);
  assertEquals(calls.session.length, 0);
});

Deno.test('no token: 401 with the resource_metadata challenge that starts Claude\'s sign-in', async () => {
  const { handler } = setup();
  const res = await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }));
  assertEquals(res.status, 401);
  const challenge = res.headers.get('WWW-Authenticate') ?? '';
  assertMatch(challenge, /^Bearer /);
  assertStringIncludes(challenge, `resource_metadata="${PRM}"`);
});

Deno.test('a first-party app session token is refused without asking Auth', async () => {
  const { handler, calls } = setup();
  const res = await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(APP_SESSION_TOKEN)));
  assertEquals(res.status, 401);
  assertStringIncludes(res.headers.get('WWW-Authenticate') ?? '', 'invalid_token');
  assertEquals(calls.session.length, 0);
});

Deno.test('a revoked grant is refused at once, not when the access token expires', async () => {
  const { handler, calls } = setup({ checkSession: () => Promise.resolve('invalid') });
  const res = await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN)));
  assertEquals(res.status, 401);
  assertEquals(calls.runs.length, 0);
});

Deno.test('an Auth outage is a 500, never a 401 that would send Claude back to sign-in', async () => {
  const { handler } = setup({ checkSession: () => Promise.reject(new Error('auth_user_check_failed:502')) });
  const res = await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN)));
  assertEquals(res.status, 500);
});

Deno.test('a browser Origin not on the allowlist is refused before the token is read', async () => {
  const { handler, calls } = setup();
  const res = await handler(
    rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, { ...bearer(CONNECTOR_TOKEN), Origin: 'https://evil.example' }),
  );
  assertEquals(res.status, 403);
  assertEquals(calls.session.length, 0);
});

Deno.test('tools/list: every tool is titled, read-only and non-destructive', async () => {
  const { handler } = setup();
  const res = await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN)));
  assertEquals(res.status, 200);
  const { result } = await message(res);
  const names = result.tools.map((t: { name: string }) => t.name);
  assertEquals(names, [
    'list_recent_runs',
    'list_workout_sessions',
    'get_workout_session',
    'list_session_plans',
    'get_session_plan',
  ]);
  for (const tool of result.tools) {
    assert(tool.name.length <= 64, tool.name);
    assert(typeof tool.title === 'string' && tool.title.length > 0, `${tool.name} has no title`);
    assertEquals(tool.annotations.readOnlyHint, true, tool.name);
    assertEquals(tool.annotations.destructiveHint, false, tool.name);
    assertEquals(tool.inputSchema.additionalProperties, false, tool.name);
    assert(!('user_id' in (tool.inputSchema.properties ?? {})), `${tool.name} takes a user id`);
  }
});

Deno.test('list_recent_runs reads as the token\'s user, with the window and limit asked for', async () => {
  const { handler, calls } = setup();
  const res = await handler(
    rpc(
      { jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'list_recent_runs', arguments: { days: 7, limit: 5 } } },
      bearer(CONNECTOR_TOKEN),
    ),
  );
  const { result } = await message(res);
  assertEquals(result.isError, undefined);
  assertEquals(calls.runs, [{
    token: CONNECTOR_TOKEN,
    userId: 'user-a',
    sinceIso: '2026-12-11T12:00:00.000Z',
    limit: 5,
  }]);
  assertEquals(result.structuredContent.runs, [{
    run_id: 'run-1',
    started_at: '2026-12-17T06:30:00Z',
    activity_type: 'run',
    distance_km: 8,
    duration_s: 2400,
    pace_s_per_km: 300,
    elevation_gain_m: 40,
    did_not_finish: false,
    source: 'app',
  }]);
});

Deno.test('list_recent_runs defaults to 14 days and 20 runs', async () => {
  const { handler, calls } = setup();
  await handler(rpc({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'list_recent_runs', arguments: {} } }, bearer(CONNECTOR_TOKEN)));
  assertEquals(calls.runs[0].sinceIso, '2026-12-04T12:00:00.000Z');
  assertEquals(calls.runs[0].limit, 20);
});

Deno.test('list_recent_runs refuses a user id argument and an out-of-range window', async () => {
  const { handler, calls } = setup();
  for (const args of [{ user_id: 'user-b' }, { days: 91 }, { limit: 51 }, { days: 0 }]) {
    const res = await handler(
      rpc({ jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'list_recent_runs', arguments: args } }, bearer(CONNECTOR_TOKEN)),
    );
    const { result } = await message(res);
    assertEquals(result.isError, true, JSON.stringify(args));
  }
  assertEquals(calls.runs.length, 0);
});

Deno.test('list_recent_runs says plainly when there is nothing in the window', async () => {
  const { handler } = setup({}, []);
  const res = await handler(
    rpc({ jsonrpc: '2.0', id: 4, method: 'tools/call', params: { name: 'list_recent_runs', arguments: { days: 7 } } }, bearer(CONNECTOR_TOKEN)),
  );
  const { result } = await message(res);
  assertEquals(result.content[0].text, 'No runs in the last 7 days.');
});

const SOURCES = ['index.ts', 'handler.ts', 'lib.ts'];

Deno.test('the connector never holds the secret key: it reads as the user, under RLS', async () => {
  for (const f of SOURCES) {
    const src = await Deno.readTextFile(new URL(f, import.meta.url));
    for (const banned of ['secretKey', 'secretKeyHeaders', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS']) {
      assert(!src.includes(banned), `mcp/${f} references ${banned}`);
    }
  }
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, 'publishableKey()');
});

Deno.test('the runs read filters on the token\'s user and drops health-platform runs', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  const start = index.indexOf('listRecentRuns:');
  const runsRead = index.slice(start, index.indexOf('\n  },', start));
  assertStringIncludes(runsRead, ".from('runs')");
  assertStringIncludes(runsRead, ".eq('user_id', userId)");
  assertStringIncludes(runsRead, ".not('source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`)");
  assert(!/track_url|hr_series_url|external_id|metadata/.test(runsRead), 'the runs read selects a column the connector must not return');
});

Deno.test('the root package.json pins the same MCP SDK version handler.ts imports', async () => {
  const handlerSrc = await Deno.readTextFile(new URL('handler.ts', import.meta.url));
  const spec = handlerSrc.match(/npm:@modelcontextprotocol\/server@([0-9.]+)/)?.[1];
  const pkg = JSON.parse(await Deno.readTextFile(new URL('../../../../../package.json', import.meta.url)));
  assert(spec, 'handler.ts does not import the MCP SDK by exact version');
  assertEquals(pkg.devDependencies['@modelcontextprotocol/server'], spec);
});
