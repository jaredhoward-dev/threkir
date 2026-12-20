import { assert, assertEquals, assertMatch, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps, type SessionCheck } from './handler.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import type { RunRow } from './lib.ts';
import type { PersonalRecordRow, PlanRow, PlanWorkoutRow, TrainingPrefs } from './training.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const PRM = `${RESOURCE}/.well-known/oauth-protected-resource`;
const NOW = Date.parse('2026-12-18T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const CONNECTOR_TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });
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
  reads: Array<{ dep: string; token: string; userId: string; opts?: unknown }>;
}

const PREFS: TrainingPrefs = { week_start_day: 'monday', time_zone: 'UTC' };

const PLAN: PlanRow = {
  id: 'plan-1',
  name: 'Spring half',
  goal_event: 'distance_half',
  goal_distance_m: 21097,
  goal_time_seconds: 6300,
  start_date: '2026-11-02',
  end_date: '2027-01-31',
  days_per_week: 4,
  trimmed_at: null,
};

const WORKOUT: PlanWorkoutRow = {
  id: 'w-1',
  plan_id: 'plan-1',
  week_index: 6,
  phase: 'build',
  scheduled_date: '2026-12-19',
  kind: 'long',
  target_distance_m: 16000,
  target_duration_seconds: null,
  target_pace_sec_per_km: 345,
  pace_zone: 'easy',
  race_name: null,
  race_priority: null,
  completed_at: null,
  skipped_at: null,
};

const RECORD: PersonalRecordRow = { distance: '5k', best_time_s: 1500, achieved_at: '2026-10-03T08:00:00Z' };

interface Data {
  rows?: RunRow[];
  prefs?: TrainingPrefs | null;
  plans?: PlanRow[];
  workouts?: PlanWorkoutRow[];
  records?: PersonalRecordRow[];
}

function setup(over: Partial<McpDeps> = {}, rows: RunRow[] = [ROW], data: Data = {}) {
  const calls: Calls = { session: [], runs: [], reads: [] };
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
    readTrainingPrefs: (token, userId) => {
      calls.reads.push({ dep: 'prefs', token, userId });
      return Promise.resolve(data.prefs === undefined ? PREFS : data.prefs);
    },
    listActivePlans: (token, userId) => {
      calls.reads.push({ dep: 'plans', token, userId });
      return Promise.resolve(data.plans ?? [PLAN]);
    },
    listPlanWorkouts: (token, userId, opts) => {
      calls.reads.push({ dep: 'workouts', token, userId, opts });
      return Promise.resolve(data.workouts ?? [WORKOUT]);
    },
    listPersonalRecords: (token, userId) => {
      calls.reads.push({ dep: 'records', token, userId });
      return Promise.resolve(data.records ?? [RECORD]);
    },
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    readToolFlags: () => Promise.resolve(NO_TOOL_FLAGS),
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
    'get_weekly_totals',
    'get_training_plan',
    'list_upcoming_races',
    'list_personal_records',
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
    assertEquals(tool.annotations.idempotentHint, true, tool.name);
    assertEquals(tool.annotations.openWorldHint, false, tool.name);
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

const SOURCES = ['index.ts', 'handler.ts', 'lib.ts', 'training.ts', 'plan_current.ts', 'plan_races.ts'];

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

Deno.test('every run-reading tool tells Claude which sources it leaves out', async () => {
  const handler = await Deno.readTextFile(new URL('handler.ts', import.meta.url));
  for (const tool of ['list_recent_runs', 'get_weekly_totals', 'list_personal_records']) {
    const start = handler.indexOf(`'${tool}'`);
    assert(start >= 0, tool);
    const desc = handler.slice(start, handler.indexOf('inputSchema', start));
    assert(/Apple Health, Health Connect, Strava (and|or) Garmin/.test(desc), `${tool} does not name the excluded sources`);
  }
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

async function call(handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown> = {}) {
  const res = await handler(
    rpc({ jsonrpc: '2.0', id: 9, method: 'tools/call', params: { name, arguments: args } }, bearer(CONNECTOR_TOKEN)),
  );
  return (await message(res)).result;
}

const TRAINING_TOOLS: Array<[string, Array<Record<string, unknown>>]> = [
  ['get_weekly_totals', [{ weeks: 0 }, { weeks: 27 }, { weeks: 2.5 }]],
  ['get_training_plan', [{ days: 0 }, { days: 29 }]],
  ['list_upcoming_races', [{ days: 0 }, { days: 731 }]],
  ['list_personal_records', [{ days: 7 }]],
];

Deno.test('training tools: every read runs as the token\'s user, with the token', async () => {
  const { handler, calls } = setup();
  for (const [name] of TRAINING_TOOLS) {
    const result = await call(handler, name);
    assertEquals(result.isError, undefined, name);
  }
  assert(calls.reads.length > 0);
  for (const r of calls.reads) {
    assertEquals(r.userId, 'user-a', r.dep);
    assertEquals(r.token, CONNECTOR_TOKEN, r.dep);
  }
  for (const r of calls.runs) assertEquals(r.userId, 'user-a');
});

Deno.test('training tools refuse a user id argument and out-of-range input without reading', async () => {
  const { handler, calls } = setup();
  for (const [name, bad] of TRAINING_TOOLS) {
    for (const args of [{ user_id: 'user-b' }, ...bad]) {
      const result = await call(handler, name, args);
      assertEquals(result.isError, true, `${name} ${JSON.stringify(args)}`);
    }
  }
  assertEquals(calls.reads.length, 0);
  assertEquals(calls.runs.length, 0);
});

Deno.test('get_weekly_totals buckets on the runner\'s week start and zone, newest week first', async () => {
  // NOW is Friday 2026-12-18 12:00 UTC. In Los Angeles a run at 2026-12-14
  // 05:00 UTC is Sunday the 13th, so a Sunday-start week holds it.
  const run = { ...ROW, started_at: '2026-12-14T05:00:00Z' };
  const { handler, calls } = setup({}, [run], { prefs: { week_start_day: 'sunday', time_zone: 'America/Los_Angeles' } });
  const result = await call(handler, 'get_weekly_totals', { weeks: 2 });
  assertEquals(calls.runs[0].limit, 1000);
  assertEquals(calls.runs[0].sinceIso, '2026-12-05T00:00:00.000Z');
  const body = result.structuredContent;
  assertEquals(body.week_start_day, 'sunday');
  assertEquals(body.time_zone, 'America/Los_Angeles');
  assertEquals(body.complete, true);
  assertEquals(body.weeks.map((w: { week_start: string }) => w.week_start), ['2026-12-13', '2026-12-06']);
  assertEquals(body.weeks[0].in_progress, true);
  assertEquals(body.weeks[0].activity_count, 1);
  assertEquals(body.weeks[0].distance_km, 8);
  assertEquals(body.weeks[0].by_activity_type, { run: { count: 1, distance_km: 8 } });
});

Deno.test('get_weekly_totals falls back to Monday and UTC with no settings, and says when empty', async () => {
  const { handler } = setup({}, [], { prefs: null });
  const result = await call(handler, 'get_weekly_totals');
  assertEquals(result.structuredContent.week_start_day, 'monday');
  assertEquals(result.structuredContent.time_zone, 'UTC');
  assertEquals(result.structuredContent.weeks.length, 4);
  assertEquals(result.structuredContent.weeks[0].week_start, '2026-12-14');
  assertEquals(result.content[0].text, 'No activities in the last 4 weeks.');
});

Deno.test('get_weekly_totals says when the window held more runs than one read returns', async () => {
  const rows = Array.from({ length: 1000 }, () => ROW);
  const { handler } = setup({}, rows);
  const result = await call(handler, 'get_weekly_totals', { weeks: 1 });
  assertEquals(result.structuredContent.complete, false);
});

Deno.test('get_training_plan returns the current plan and the next days of workouts, without notes or HR', async () => {
  const { handler, calls } = setup();
  const result = await call(handler, 'get_training_plan', { days: 3 });
  const workoutsRead = calls.reads.find((r) => r.dep === 'workouts');
  assertEquals(workoutsRead?.opts, { planIds: ['plan-1'], fromIso: '2026-12-18', toIso: '2026-12-20', raceOnly: false });
  const body = result.structuredContent;
  assertEquals(body.plan.name, 'Spring half');
  assertEquals(body.plan.goal_distance_km, 21.1);
  assertEquals(body.plan.plan_id, 'plan-1');
  assertEquals(body.workouts, [{
    workout_id: WORKOUT.id,
    plan_id: 'plan-1',
    plan_name: 'Spring half',
    date: '2026-12-19',
    kind: 'long',
    week: 7,
    phase: 'build',
    target_distance_km: 16,
    target_duration_s: null,
    target_pace_s_per_km: 345,
    pace_zone: 'easy',
    race_name: null,
    status: 'upcoming',
  }]);
  assert(!/notes|hr_|structure/.test(JSON.stringify(body)));
});

Deno.test('get_training_plan names the plan each workout belongs to when several plans are active', async () => {
  const other: PlanRow = { ...PLAN, id: 'plan-2', name: 'Winter 10K', start_date: '2026-12-01', end_date: '2027-02-28' };
  const { handler } = setup({}, [ROW], {
    plans: [PLAN, other],
    workouts: [WORKOUT, { ...WORKOUT, id: 'w-2', plan_id: 'plan-2', scheduled_date: '2026-12-18', kind: 'easy' }],
  });
  const body = (await call(handler, 'get_training_plan', { days: 3 })).structuredContent;
  assertEquals(body.workouts.map((w: { plan_id: string; plan_name: string }) => [w.plan_id, w.plan_name]), [
    ['plan-2', 'Winter 10K'],
    ['plan-1', 'Spring half'],
  ]);
  const listed = [body.plan, body.next_plan].filter(Boolean).map((p: { plan_id: string }) => p.plan_id);
  assert(listed.includes(body.plan.plan_id));
});

Deno.test('get_training_plan with no active plan says so and reads no workouts', async () => {
  const { handler, calls } = setup({}, [ROW], { plans: [] });
  const result = await call(handler, 'get_training_plan');
  assertEquals(result.content[0].text, 'You have no active training plan.');
  assertEquals(result.structuredContent.plan, null);
  assert(!calls.reads.some((r) => r.dep === 'workouts'));
});

Deno.test('list_upcoming_races lists plan races and the goal race, soonest first', async () => {
  const bRace: PlanWorkoutRow = {
    ...WORKOUT,
    id: 'w-race',
    kind: 'race',
    scheduled_date: '2027-01-10',
    race_name: 'Winter 10K',
    race_priority: 'B',
    target_distance_m: 10000,
    target_duration_seconds: 2700,
  };
  const { handler, calls } = setup({}, [ROW], { workouts: [bRace] });
  const result = await call(handler, 'list_upcoming_races');
  const read = calls.reads.find((r) => r.dep === 'workouts');
  assertEquals(read?.opts, { planIds: ['plan-1'], fromIso: '2026-12-11', toIso: '2027-12-18', raceOnly: true });
  assertEquals(result.structuredContent.races, [
    { date: '2027-01-10', days_until: 23, name: 'Winter 10K', plan_name: 'Spring half', priority: 'B', distance_km: 10, goal_time_s: 2700 },
    { date: '2027-01-31', days_until: 44, name: null, plan_name: 'Spring half', priority: 'A', distance_km: 21.1, goal_time_s: 6300 },
  ]);
});

Deno.test('list_upcoming_races with no plan ahead says so and reads no workouts', async () => {
  const { handler, calls } = setup({}, [ROW], { plans: [{ ...PLAN, end_date: '2026-12-01' }] });
  const result = await call(handler, 'list_upcoming_races');
  assertEquals(result.content[0].text, 'No races in your active plans in the next 365 days.');
  assert(!calls.reads.some((r) => r.dep === 'workouts'));
});

Deno.test('list_personal_records returns each bracket and its time, and says when there are none', async () => {
  const { handler } = setup();
  const result = await call(handler, 'list_personal_records');
  assertEquals(result.structuredContent.records, [
    { distance: '5k', distance_km: 5, best_time_s: 1500, achieved_at: '2026-10-03T08:00:00Z' },
  ]);
  const empty = await call(setup({}, [ROW], { records: [] }).handler, 'list_personal_records');
  assertEquals(empty.content[0].text, 'No personal records yet.');
});

Deno.test('the training reads filter on the token\'s user and keep health-platform records out', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  for (const table of ['training_plans', 'personal_records']) {
    const block = index.slice(index.indexOf(`.from('${table}')`));
    assertStringIncludes(block.slice(0, block.indexOf('if (error)')), ".eq('user_id', userId)", table);
  }
  assertStringIncludes(index, ".eq('plan_weeks.training_plans.user_id', userId)");
  assertStringIncludes(index, ".rpc('mcp_training_prefs')");
  assert(!index.includes(".from('user_settings')"), 'the mcp_connector role holds no grant on user_settings');
  assertStringIncludes(index, "runs!inner(source)");
  assertStringIncludes(index, ".not('runs.source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`)");
  assert(!/\bnotes\b|target_hr_|structure|\bprefs\b(?!->>)/.test(index), 'index.ts selects a column the connector must not return');
});

// ── Rate limit (decisions § 3043) ──

const callRuns = (id = 50) =>
  rpc(
    { jsonrpc: '2.0', id, method: 'tools/call', params: { name: 'list_recent_runs', arguments: {} } },
    bearer(CONNECTOR_TOKEN),
  );

/// A stand-in for public.mcp_spend_tool_call(): `max` calls, then refused.
function counter(max: number, retryAfterSeconds = 42) {
  const spent: string[] = [];
  const spendToolCall = (token: string) => {
    spent.push(token);
    return Promise.resolve(
      spent.length <= max ? { allowed: true as const } : { allowed: false as const, retryAfterSeconds },
    );
  };
  return { spent, spendToolCall };
}

Deno.test('rate limit: every call under and at the ceiling runs, spent as the token', async () => {
  const limit = counter(3);
  const { handler, calls } = setup({ spendToolCall: limit.spendToolCall });
  for (let i = 0; i < 3; i++) {
    const { result } = await message(await handler(callRuns(50 + i)));
    assertEquals(result.isError, undefined);
  }
  assertEquals(limit.spent, [CONNECTOR_TOKEN, CONNECTOR_TOKEN, CONNECTOR_TOKEN]);
  assertEquals(calls.runs.length, 3);
});

Deno.test('rate limit: over the ceiling the tool reads nothing and says when to retry', async () => {
  const limit = counter(0, 42);
  const { handler, calls } = setup({ spendToolCall: limit.spendToolCall });
  const res = await handler(callRuns());
  assertEquals(res.status, 200);
  const { result, error } = await message(res);
  assertEquals(error, undefined);
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, 'Try again in 42 seconds.');
  assertEquals(calls.runs, []);
  assertEquals(calls.reads, []);
});

Deno.test('rate limit: a day-long wait is said in hours', async () => {
  const { handler } = setup({ spendToolCall: counter(0, 5 * 3600 - 10).spendToolCall });
  const { result } = await message(await handler(callRuns()));
  assertStringIncludes(result.content[0].text, 'Try again in 5 hours.');
});

Deno.test('rate limit: a limiter that cannot be asked refuses the call (fails closed)', async () => {
  const { handler, calls } = setup({ spendToolCall: () => Promise.reject(new Error('PGRST301')) });
  const { result } = await message(await handler(callRuns()));
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, 'could not check its limit');
  assertEquals(calls.runs, []);
});

Deno.test('rate limit: initialize, tools/list and discovery spend nothing', async () => {
  const limit = counter(100);
  const { handler } = setup({ spendToolCall: limit.spendToolCall });
  await handler(new Request(PRM));
  await handler(rpc({
    jsonrpc: '2.0',
    id: 1,
    method: 'initialize',
    params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } },
  }, bearer(CONNECTOR_TOKEN)));
  await handler(rpc({ jsonrpc: '2.0', id: 2, method: 'tools/list' }, bearer(CONNECTOR_TOKEN)));
  assertEquals(limit.spent, []);
});

Deno.test('rate limit: every registered tool spends a call before it reads', async () => {
  const { handler } = setup();
  const { result } = await message(await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN))));
  for (const tool of result.tools as Array<{ name: string; inputSchema: { required?: string[] } }>) {
    const limit = counter(0);
    const { handler: h, calls } = setup({ spendToolCall: limit.spendToolCall });
    const args = Object.fromEntries((tool.inputSchema.required ?? []).map((k) => [k, '3c000000-0000-4000-8000-000000000001']));
    const { result: r } = await message(
      await h(rpc({ jsonrpc: '2.0', id: 9, method: 'tools/call', params: { name: tool.name, arguments: args } }, bearer(CONNECTOR_TOKEN))),
    );
    assertEquals(limit.spent.length, 1, tool.name);
    assertEquals(r.isError, true, tool.name);
    assertEquals(calls.runs.length + calls.reads.length, 0, tool.name);
  }
});

// ── Audit (decisions § 3051) ──

type Recorded = { token: string; tool: string; argKeys: string[]; outcome: string };

function recorder(fail = false) {
  const rows: Recorded[] = [];
  const recordToolCall: McpDeps['recordToolCall'] = (token, call) => {
    if (fail) return Promise.reject(new Error('PGRST301'));
    rows.push({ token, ...call });
    return Promise.resolve();
  };
  return { rows, recordToolCall };
}

const callTool = (name: string, args: Record<string, unknown>, id = 70) =>
  rpc({ jsonrpc: '2.0', id, method: 'tools/call', params: { name, arguments: args } }, bearer(CONNECTOR_TOKEN));

Deno.test('audit: a call that runs is recorded once as ok, with argument names and no values', async () => {
  const audit = recorder();
  const { handler } = setup({ recordToolCall: audit.recordToolCall });
  const { result } = await message(await handler(callTool('list_recent_runs', { limit: 5, days: 7 })));
  assertEquals(result.isError, undefined);
  assertEquals(audit.rows, [{ token: CONNECTOR_TOKEN, tool: 'list_recent_runs', argKeys: ['days', 'limit'], outcome: 'ok' }]);
  assert(!JSON.stringify(audit.rows).includes('"7"') && !JSON.stringify(audit.rows).includes(':7'));
});

Deno.test('audit: a call the limiter refuses is recorded as rate_limited and the tool reads nothing', async () => {
  const audit = recorder();
  const { handler, calls } = setup({ recordToolCall: audit.recordToolCall, spendToolCall: counter(0).spendToolCall });
  await message(await handler(callTool('list_recent_runs', { days: 3 })));
  assertEquals(audit.rows.map((r) => [r.tool, r.outcome, r.argKeys]), [['list_recent_runs', 'rate_limited', ['days']]]);
  assertEquals(calls.runs, []);
});

Deno.test('audit: a limiter that cannot be asked is recorded as limit_unavailable', async () => {
  const audit = recorder();
  const { handler } = setup({
    recordToolCall: audit.recordToolCall,
    spendToolCall: () => Promise.reject(new Error('PGRST301')),
  });
  await message(await handler(callTool('list_recent_runs', {})));
  assertEquals(audit.rows.map((r) => r.outcome), ['limit_unavailable']);
});

Deno.test('audit: a tool error result is recorded as refused', async () => {
  const audit = recorder();
  const { handler } = setup({ recordToolCall: audit.recordToolCall });
  const { result } = await message(
    await handler(callTool('get_workout_session', { workout_id: '3c000000-0000-4000-8000-000000000001' })),
  );
  assertEquals(result.isError, true);
  assertEquals(audit.rows.map((r) => [r.tool, r.outcome, r.argKeys]), [['get_workout_session', 'refused', ['workout_id']]]);
});

Deno.test('audit: a tool that throws is recorded as error', async () => {
  const audit = recorder();
  const { handler } = setup({
    recordToolCall: audit.recordToolCall,
    listRecentRuns: () => Promise.reject(new Error('boom')),
  });
  await message(await handler(callTool('list_recent_runs', {})));
  assertEquals(audit.rows.map((r) => r.outcome), ['error']);
});

Deno.test('audit: a failing audit write does not fail the call', async () => {
  const audit = recorder(true);
  const { handler, calls } = setup({ recordToolCall: audit.recordToolCall });
  const res = await handler(callTool('list_recent_runs', { days: 7 }));
  assertEquals(res.status, 200);
  const { result, error } = await message(res);
  assertEquals(error, undefined);
  assertEquals(result.isError, undefined);
  assertEquals(calls.runs.length, 1);
});

Deno.test('audit: initialize and tools/list record nothing', async () => {
  const audit = recorder();
  const { handler } = setup({ recordToolCall: audit.recordToolCall });
  await handler(rpc({ jsonrpc: '2.0', id: 2, method: 'tools/list' }, bearer(CONNECTOR_TOKEN)));
  assertEquals(audit.rows, []);
});

Deno.test('audit: every registered tool records exactly one row per call', async () => {
  const { handler } = setup();
  const { result } = await message(await handler(rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, bearer(CONNECTOR_TOKEN))));
  for (const tool of result.tools as Array<{ name: string; inputSchema: { required?: string[] } }>) {
    const audit = recorder();
    const { handler: h } = setup({ recordToolCall: audit.recordToolCall, spendToolCall: counter(0).spendToolCall });
    const args = Object.fromEntries((tool.inputSchema.required ?? []).map((k) => [k, '3c000000-0000-4000-8000-000000000001']));
    await message(await h(callTool(tool.name, args, 9)));
    assertEquals(audit.rows.length, 1, tool.name);
    assertEquals(audit.rows[0].tool, tool.name);
  }
});

// ── Failures reach Sentry (decisions § 3114) ──

function reporter() {
  const sent: Array<{ where: string; message: string; stack: string }> = [];
  const reportFailure: McpDeps['reportFailure'] = (where, error) => {
    sent.push({ where, message: error.message, stack: error.stack ?? '' });
    return Promise.resolve();
  };
  return { sent, reportFailure };
}

Deno.test('failures: a tool that throws is reported once, with its name and code only', async () => {
  const r = reporter();
  const { handler } = setup({ reportFailure: r.reportFailure, listRecentRuns: () => Promise.reject(new Error('42P01')) });
  const res = await handler(callTool('list_recent_runs', { days: 7 }));
  assertEquals(res.status, 200);
  assertEquals((await message(res)).result.isError, true);
  assertEquals(r.sent.map((s) => [s.where, s.message]), [['list_recent_runs', 'list_recent_runs: 42P01']]);
});

Deno.test('failures: nothing the runner typed, no id and no token is in the report', async () => {
  const r = reporter();
  const secret = `error sending request for url (https://x/rest/v1/runs?user_id=eq.user-a) ${CONNECTOR_TOKEN} chicken wrap`;
  const { handler } = setup({ reportFailure: r.reportFailure, listRecentRuns: () => Promise.reject(new TypeError(secret)) });
  await message(await handler(callTool('list_recent_runs', {})));
  assertEquals(r.sent[0].message, 'list_recent_runs: TypeError');
  for (const leak of ['user-a', CONNECTOR_TOKEN, 'chicken', 'rest/v1']) {
    assert(!JSON.stringify(r.sent).includes(leak), leak);
  }
});

Deno.test('failures: a refusal and a spent limit are answers, not failures', async () => {
  const r = reporter();
  const refused = setup({ reportFailure: r.reportFailure });
  await message(await refused.handler(callTool('get_workout_session', { workout_id: '3c000000-0000-4000-8000-000000000001' })));
  const limited = setup({ reportFailure: r.reportFailure, spendToolCall: counter(0).spendToolCall });
  await message(await limited.handler(callTool('list_recent_runs', {})));
  assertEquals(r.sent, []);
});

Deno.test('failures: the limiter, audit, flag read and session check each report their own', async () => {
  const fail = () => Promise.reject(new Error('PGRST301'));
  const cases: Array<[string, Partial<McpDeps>]> = [
    ['rate limiter', { spendToolCall: fail }],
    ['audit write for list_recent_runs', { recordToolCall: fail }],
    ['tool flags', { readToolFlags: fail }],
    ['age state', { readAgeState: fail }],
    ['session check', { checkSession: fail }],
  ];
  for (const [where, over] of cases) {
    const r = reporter();
    const { handler } = setup({ reportFailure: r.reportFailure, ...over });
    const res = await handler(callTool('list_recent_runs', {}));
    await res.body?.cancel();
    assertEquals(r.sent.map((s) => s.where), [where]);
    assertEquals(r.sent[0].message, `${where}: PGRST301`);
  }
});

Deno.test('failures: a report that cannot be sent changes nothing for the runner', async () => {
  const { handler } = setup({ reportFailure: () => Promise.reject(new Error('x')), recordToolCall: () => Promise.reject(new Error('PGRST301')) });
  const { result } = await message(await handler(callTool('list_recent_runs', {})));
  assertEquals(result.isError, undefined);
});

// ── Adults only (decisions § 3114) ──

Deno.test('age: an under-18 or unconfirmed account is told why, and nothing is spent or read', async () => {
  for (const [state, says] of [['under_18', 'aged 18 and over'], ['age_unconfirmed', 'has not confirmed its age']] as const) {
    const limit = counter(5);
    const audit = recorder();
    const { handler, calls } = setup({
      readAgeState: () => Promise.resolve(state),
      spendToolCall: limit.spendToolCall,
      recordToolCall: audit.recordToolCall,
    });
    const { result } = await message(await handler(callTool('list_recent_runs', {})));
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, says);
    assertEquals([limit.spent.length, audit.rows.length, calls.runs.length], [0, 0, 0]);
  }
});

Deno.test('age: the state is read as the token, per request, so a corrected date works at once', async () => {
  let state: 'ok' | 'under_18' = 'under_18';
  const asked: string[] = [];
  const { handler } = setup({
    readAgeState: (token) => {
      asked.push(token);
      return Promise.resolve(state);
    },
  });
  assertEquals((await message(await handler(callTool('list_recent_runs', {})))).result.isError, true);
  state = 'ok';
  assertEquals((await message(await handler(callTool('list_recent_runs', {})))).result.isError, undefined);
  assertEquals(asked, [CONNECTOR_TOKEN, CONNECTOR_TOKEN]);
});

Deno.test('index.ts supplies the failure report and the age read', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, "reportFailure: (where, error) => reportSafeFailure('mcp', where, error)");
  assertStringIncludes(index, ".rpc('connector_age_state')");
});
