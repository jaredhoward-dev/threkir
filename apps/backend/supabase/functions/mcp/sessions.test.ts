import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { dayContext, TIME_ZONE_UNKNOWN_NOTE } from './training.ts';
import {
  isUuid,
  parseCheckin,
  parseStepResults,
  PLAN_MAX_ITEMS,
  type SessionPlanDetailRow,
  sessionPlanDetail,
  type SessionPlanItemRow,
  type SessionPlanListRow,
  sessionWindow,
  type SessionWorkoutRow,
  summarizeSessionPlan,
  summarizeWorkoutSession,
} from './sessions.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const NOW = Date.parse('2026-12-18T12:00:00Z');

const PLAN_A = '11111111-1111-4111-8111-111111111111';
const PLAN_B = '22222222-2222-4222-8222-222222222222';
const WORKOUT_A = '33333333-3333-4333-8333-333333333333';
const WORKOUT_B = '44444444-4444-4444-8444-444444444444';

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const STEPS = [
  { item_id: 'i1', movement_name: 'Cat-cow', kind: 'flow', target_duration_s: 60, actual_duration_s: 60, status: 'completed' },
  { item_id: 'i2', movement_name: 'Pigeon', kind: 'hold', side: 'left', target_duration_s: 90, actual_duration_s: 40, status: 'completed' },
  { item_id: 'i2', movement_name: 'Pigeon', kind: 'hold', side: 'right', target_duration_s: 90, actual_duration_s: null, status: 'skipped' },
];

const WORKOUT: SessionWorkoutRow = {
  id: WORKOUT_A,
  started_at: '2026-12-17T07:00:00Z',
  title: 'Morning mobility',
  duration_s: 900,
  plan_id: PLAN_A,
  adherence: 'partial',
  step_results: STEPS,
  checkin: null,
};

const PLAN: SessionPlanListRow & { wait_between_steps: boolean } = {
  id: PLAN_A,
  title: 'Hip opener',
  discipline: 'Yoga',
  equipment: 'mat',
  est_duration_min: 15,
  is_public: false,
  club_id: null,
  from_club_template: false,
  wait_between_steps: true,
  created_at: '2026-11-02T03:00:00Z',
  updated_at: '2026-12-10T10:00:00Z',
  last_followed_at: '2026-12-17T03:30:00Z',
  times_followed: 4,
};

const ITEM: SessionPlanItemRow = {
  id: 'i1',
  block_id: 'b1',
  position: 0,
  movement_name: 'Cat-cow',
  kind: 'flow',
  duration_s: 60,
  reps: null,
  per_side: false,
  tempo: null,
  cue: 'Breathe with the spine',
};

/// User A owns PLAN_A and WORKOUT_A; PLAN_B and WORKOUT_B are user B's. The
/// stubs act like the explicit user filter index.ts applies.
function setup(prefs: { week_start_day: unknown; time_zone: unknown } | null = null) {
  const calls: Array<{ dep: string; token: string; userId: string; args: unknown }> = [];
  const log = (dep: string, token: string, userId: string, args: unknown) => calls.push({ dep, token, userId, args });
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    listRecentRuns: () => Promise.resolve([]),
    hiddenRunCounts: () => Promise.resolve([]),
    markedDoneWorkouts: () => Promise.resolve([]),
    handEnteredRuns: () => Promise.resolve(new Set<string>()),
    getRun: () => Promise.resolve(null),
    getRunLaps: () => Promise.resolve([]),
    readTrainingPrefs: () => Promise.resolve(prefs),
    listPlans: () => Promise.resolve([]),
    listPlanWorkouts: () => Promise.resolve([]),
    listPersonalRecords: () => Promise.resolve([]),
    listWorkoutSessions: (token, userId, opts) => {
      log('listWorkoutSessions', token, userId, opts);
      return Promise.resolve(userId === 'user-a' ? [WORKOUT] : []);
    },
    getWorkoutSession: (token, userId, id) => {
      log('getWorkoutSession', token, userId, id);
      return Promise.resolve(userId === 'user-a' && id === WORKOUT_A ? WORKOUT : null);
    },
    ownSessionPlanTitles: (token, userId, ids) => {
      log('ownSessionPlanTitles', token, userId, ids);
      return Promise.resolve(new Map(userId === 'user-a' && ids.includes(PLAN_A) ? [[PLAN_A, { title: 'Hip opener', written_by: 'you' as const }]] : []));
    },
    listSessionPlans: (token, userId, opts) => {
      log('listSessionPlans', token, userId, opts);
      return Promise.resolve(userId === 'user-a' ? [PLAN] : []);
    },
    getSessionPlan: (token, userId, id, opts) => {
      log('getSessionPlan', token, userId, { id, ...opts });
      return Promise.resolve(
        userId === 'user-a' && id === PLAN_A ? { ...PLAN, blocks: [{ id: 'b1', position: 0, name: 'Warm-up', rounds: 1, rest_between_s: null, rest_between_rounds_s: null }], items: [ITEM] } : null,
      );
    },
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    readToolFlags: () => Promise.resolve(NO_TOOL_FLAGS),
    now: () => NOW,
  };
  return { handler: makeMcpHandler(deps), calls };
}

async function call(handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) {
  const res = await handler(
    new Request(RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  // deno-lint-ignore no-explicit-any
  return JSON.parse(data ? data.slice(6) : text).result as Record<string, any>;
}

async function listTools() {
  const { handler } = setup();
  const res = await handler(
    new Request(RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '))!;
  // deno-lint-ignore no-explicit-any
  return JSON.parse(data.slice(6)).result.tools as Array<Record<string, any>>;
}

const SESSION_TOOLS = ['list_workout_sessions', 'get_workout_session', 'list_session_plans', 'get_session_plan'];

Deno.test('session tools are titled, read-only, idempotent, closed-world and take no user id', async () => {
  const tools = await listTools();
  for (const name of SESSION_TOOLS) {
    const tool = tools.find((t) => t.name === name);
    assert(tool, `${name} is not registered`);
    assert(name.length <= 64);
    assert(typeof tool.title === 'string' && tool.title.length > 0, `${name} has no title`);
    assertEquals(tool.annotations, { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false });
    assertEquals(tool.inputSchema.additionalProperties, false, name);
    assert(!('user_id' in (tool.inputSchema.properties ?? {})), `${name} takes a user id`);
  }
});

Deno.test('list_workout_sessions reads as the token\'s user over the whole days asked for, UTC with no time zone set', async () => {
  const { handler, calls } = setup();
  const result = await call(handler, 'list_workout_sessions', { from: '2026-12-01', to: '2026-12-17', plan_id: PLAN_A, limit: 5 });
  assertEquals(result.isError, undefined);
  assertEquals(calls[0], {
    dep: 'listWorkoutSessions',
    token: TOKEN,
    userId: 'user-a',
    args: { fromIso: '2026-12-01T00:00:00.000Z', toExclusiveIso: '2026-12-18T00:00:00.000Z', planId: PLAN_A, limit: 6 },
  });
  assertEquals(calls[1], { dep: 'ownSessionPlanTitles', token: TOKEN, userId: 'user-a', args: [PLAN_A] });
  assertEquals(result.structuredContent, {
    from: '2026-12-01',
    to: '2026-12-17',
    time_zone: 'UTC',
    time_zone_known: false,
    time_zone_note: TIME_ZONE_UNKNOWN_NOTE,
    truncated: false,
    sessions: [{
      workout_id: WORKOUT_A,
      started_at: '2026-12-17T07:00:00Z',
      local_date: '2026-12-17',
      local_time: '07:00',
      plan_id: PLAN_A,
      plan_title: 'Hip opener',
      written_by: 'you',
      duration_s: 900,
      adherence: 'partial',
      checkin: null,
      steps_total: 3,
      steps_completed: 2,
      steps_skipped: 1,
      skipped_steps: [{ movement_name: 'Pigeon', side: 'right', round: 1 }],
    }],
  });
});

Deno.test('list_workout_sessions reads the days in the runner\'s time zone, today included', async () => {
  const { handler, calls } = setup({ week_start_day: 'monday', time_zone: 'Pacific/Auckland' });
  await call(handler, 'list_workout_sessions', { from: '2026-12-01', to: '2026-12-17' });
  assertEquals((calls[0].args as { fromIso: string; toExclusiveIso: string }).fromIso, '2026-11-30T11:00:00.000Z');
  assertEquals((calls[0].args as { fromIso: string; toExclusiveIso: string }).toExclusiveIso, '2026-12-17T11:00:00.000Z');
  // 12:00Z on the 18th is already the 19th in Auckland.
  const { handler: h2, calls: c2 } = setup({ week_start_day: 'monday', time_zone: 'Pacific/Auckland' });
  const r = await call(h2, 'list_workout_sessions', {});
  assertEquals([r.structuredContent.from, r.structuredContent.to], ['2026-11-20', '2026-12-19']);
  assertEquals((c2[0].args as { toExclusiveIso: string }).toExclusiveIso, '2026-12-19T11:00:00.000Z');
});

Deno.test('a session carries its date and time in the runner\'s zone beside the UTC instant', async () => {
  const { handler } = setup({ week_start_day: 'monday', time_zone: 'America/Los_Angeles' });
  // 07:00Z on the 17th is still the evening of the 16th in Los Angeles.
  const listed = (await call(handler, 'list_workout_sessions', {})).structuredContent;
  assertEquals(listed.time_zone, 'America/Los_Angeles');
  const one = (await call(handler, 'get_workout_session', { workout_id: WORKOUT_A })).structuredContent.session;
  for (const s of [listed.sessions[0], one]) {
    assertEquals([s.started_at, s.local_date, s.local_time], ['2026-12-17T07:00:00Z', '2026-12-16', '23:00']);
  }
  assertEquals(one.time_zone, 'America/Los_Angeles');
});

Deno.test('list_workout_sessions defaults to the 30 days ending today and 30 sessions', async () => {
  const { handler, calls } = setup();
  await call(handler, 'list_workout_sessions', {});
  assertEquals(calls[0].args, {
    fromIso: '2026-11-19T00:00:00.000Z',
    toExclusiveIso: '2026-12-19T00:00:00.000Z',
    planId: null,
    limit: 31,
  });
});

Deno.test('list_workout_sessions refuses a user id, a range over 90 days, a backwards range and bad values', async () => {
  const { handler, calls } = setup();
  const cases: Array<Record<string, unknown>> = [
    { user_id: 'user-b' },
    { from: '2026-09-01', to: '2026-12-17' },
    { from: '2026-12-10', to: '2026-12-01' },
    { from: '2026-02-30' },
    { to: 'yesterday' },
    { plan_id: 'not-a-uuid' },
    { limit: 101 },
    { limit: 0 },
  ];
  for (const args of cases) {
    const result = await call(handler, 'list_workout_sessions', args);
    assertEquals(result.isError, true, JSON.stringify(args));
  }
  assertEquals(calls.length, 0);
  const span = await call(handler, 'list_workout_sessions', { from: '2026-09-01', to: '2026-12-17' });
  assertStringIncludes(span.content[0].text, 'at most 90 days');
});

Deno.test('list_workout_sessions: exactly 90 days is allowed', async () => {
  const { handler } = setup();
  const result = await call(handler, 'list_workout_sessions', { from: '2026-09-19', to: '2026-12-17' });
  assertEquals(result.isError, undefined);
});

Deno.test('empty states say so plainly, and no plan titles are asked for no sessions', async () => {
  let titleReads = 0;
  const handler = makeMcpHandler({
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    listRecentRuns: () => Promise.resolve([]),
    hiddenRunCounts: () => Promise.resolve([]),
    markedDoneWorkouts: () => Promise.resolve([]),
    handEnteredRuns: () => Promise.resolve(new Set<string>()),
    getRun: () => Promise.resolve(null),
    getRunLaps: () => Promise.resolve([]),
    readTrainingPrefs: () => Promise.resolve(null),
    listPlans: () => Promise.resolve([]),
    listPlanWorkouts: () => Promise.resolve([]),
    listPersonalRecords: () => Promise.resolve([]),
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => {
      titleReads++;
      return Promise.resolve(new Map());
    },
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    readToolFlags: () => Promise.resolve(NO_TOOL_FLAGS),
    now: () => NOW,
  });
  const none = await call(handler, 'list_workout_sessions', { from: '2026-12-01', to: '2026-12-02' });
  assertEquals(none.content[0].text, 'No follow-along sessions from 2026-12-01 to 2026-12-02.');
  assertEquals(none.structuredContent.sessions, []);
  assertEquals(titleReads, 0);
  const plans = await call(handler, 'list_session_plans', {});
  assertEquals(plans.content[0].text, 'You have no session plans yet.');
  assertEquals(plans.structuredContent.plans, []);
});

Deno.test('get_workout_session returns every step planned against actual, as the token\'s user', async () => {
  const { handler, calls } = setup();
  const result = await call(handler, 'get_workout_session', { workout_id: WORKOUT_A });
  assertEquals(result.isError, undefined);
  assertEquals(calls[0], { dep: 'getWorkoutSession', token: TOKEN, userId: 'user-a', args: WORKOUT_A });
  const s = result.structuredContent.session;
  assertEquals(s.plan_title, 'Hip opener');
  assertEquals(s.steps.length, 3);
  assertEquals(s.steps[2], {
    item_id: 'i2',
    movement_name: 'Pigeon',
    kind: 'hold',
    side: 'right',
    target_duration_s: 90,
    actual_duration_s: null,
    status: 'skipped',
    round: 1,
  });
});

Deno.test('get_workout_session: another user\'s session is a specific not-found, and a bad id never reaches the read', async () => {
  const { handler, calls } = setup();
  const other = await call(handler, 'get_workout_session', { workout_id: WORKOUT_B });
  assertEquals(other.isError, true);
  assertEquals(other.content[0].text, `No follow-along session of yours has workout_id ${WORKOUT_B}.`);
  const before = calls.length;
  for (const args of [{ workout_id: 'run-1' }, {}, { workout_id: WORKOUT_A, user_id: 'user-b' }]) {
    const r = await call(handler, 'get_workout_session', args);
    assertEquals(r.isError, true, JSON.stringify(args));
  }
  assertEquals(calls.length, before);
});

Deno.test('list_session_plans reads the token\'s user\'s own plans with the limit asked for', async () => {
  const { handler, calls } = setup();
  const result = await call(handler, 'list_session_plans', { limit: 10 });
  assertEquals(calls, [{ dep: 'listSessionPlans', token: TOKEN, userId: 'user-a', args: { limit: 11 } }]);
  assertEquals(result.structuredContent.plans, [{
    plan_id: PLAN_A,
    title: 'Hip opener',
    discipline: 'Yoga',
    equipment: 'mat',
    est_duration_min: 15,
    is_public: false,
    club_owned: false,
    written_by: 'you',
    updated_at: '2026-12-10T10:00:00Z',
    created_on: '2026-11-02',
    last_followed_on: '2026-12-17',
    times_followed: 4,
  }]);
  for (const args of [{ limit: 0 }, { limit: 101 }, { user_id: 'user-b' }]) {
    assertEquals((await call(handler, 'list_session_plans', args)).isError, true, JSON.stringify(args));
  }
});

Deno.test('get_session_plan returns blocks and items, and another user\'s plan is a specific not-found', async () => {
  const { handler, calls } = setup();
  const result = await call(handler, 'get_session_plan', { plan_id: PLAN_A });
  assertEquals(calls[0], { dep: 'getSessionPlan', token: TOKEN, userId: 'user-a', args: { id: PLAN_A, maxItems: PLAN_MAX_ITEMS + 1 } });
  assertEquals(result.structuredContent.plan.blocks, [{
    block_id: 'b1',
    name: 'Warm-up',
    rounds: 1,
    rest_between_s: null,
    rest_between_rounds_s: null,
    items: [{
      item_id: 'i1',
      movement_name: 'Cat-cow',
      kind: 'flow',
      duration_s: 60,
      reps: null,
      per_side: false,
      tempo: null,
      cue: 'Breathe with the spine',
    }],
  }]);
  const other = await call(handler, 'get_session_plan', { plan_id: PLAN_B });
  assertEquals(other.isError, true);
  assertStringIncludes(other.content[0].text, `You have no session plan with plan_id ${PLAN_B}`);
  const before = calls.length;
  assertEquals((await call(handler, 'get_session_plan', { plan_id: 'x' })).isError, true);
  assertEquals(calls.length, before);
});

Deno.test('the session reads filter on the token\'s user, read workouts through mcp_session_workouts, and use no secret key', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  const sessionsSrc = await Deno.readTextFile(new URL('sessions.ts', import.meta.url));
  for (const dep of ['listWorkoutSessions', 'getWorkoutSession']) {
    const start = index.indexOf(`  ${dep}: async`);
    assert(start >= 0, `index.ts does not implement ${dep}`);
    const body = index.slice(start, index.indexOf('\n  },', start));
    assertStringIncludes(body, "userClient(token)", dep);
    assertStringIncludes(body, ".rpc('mcp_session_workouts'", `${dep} must read through mcp_session_workouts()`);
  }
  assert(!index.includes(".from('gym_workouts')"), 'index.ts reads gym_workouts directly; the role holds no grant on its metadata');
  for (const dep of ['ownSessionPlanTitles', 'listSessionPlans', 'getSessionPlan']) {
    const start = index.indexOf(`  ${dep}: async`);
    assert(start >= 0, `index.ts does not implement ${dep}`);
    const body = index.slice(start, index.indexOf('\n  },', start));
    assertStringIncludes(body, 'userClient(token)', dep);
    assert(/\.eq\('(user_id|author_id)', userId\)/.test(body), `${dep} does not filter on the token's user`);
  }
  assert(!/select\([^)]*\bmetadata\b(?!->)/.test(index), 'index.ts selects the whole metadata bag');
  for (const src of [index, sessionsSrc]) {
    for (const banned of ['secretKey', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS']) {
      assert(!src.includes(banned), banned);
    }
  }
});

Deno.test('sessionWindow: whole days in the runner\'s zone, both ends included, real dates only', () => {
  const utc = dayContext(null, NOW);
  assertEquals(sessionWindow({ from: '2026-12-01', to: '2026-12-01' }, utc), {
    ok: true,
    window: { from: '2026-12-01', to: '2026-12-01', fromIso: '2026-12-01T00:00:00.000Z', toExclusiveIso: '2026-12-02T00:00:00.000Z' },
  });
  assertEquals(sessionWindow({ to: '2026-02-29' }, utc).ok, false);
  assertEquals(sessionWindow({ from: '2028-02-29', to: '2028-03-01' }, utc).ok, true);
  const ny = dayContext({ week_start_day: 'monday', time_zone: 'America/New_York' }, NOW);
  const w = sessionWindow({ from: '2026-03-08', to: '2026-03-08' }, ny);
  assert(w.ok);
  // The spring-forward day is 23 hours long.
  assertEquals([w.window.fromIso, w.window.toExclusiveIso], ['2026-03-08T05:00:00.000Z', '2026-03-09T04:00:00.000Z']);
  const unknown = dayContext({ week_start_day: 'monday', time_zone: 'Mars/Olympus' }, NOW);
  assertEquals(sessionWindow({ from: '2026-12-01', to: '2026-12-01' }, unknown), sessionWindow({ from: '2026-12-01', to: '2026-12-01' }, utc));
});

Deno.test('parseStepResults drops malformed entries instead of passing them through', () => {
  assertEquals(parseStepResults(null), []);
  assertEquals(parseStepResults({ not: 'an array' }), []);
  assertEquals(
    parseStepResults([
      null,
      'x',
      [],
      { movement_name: 'Plank', status: 'done' },
      { status: 'completed' },
      { movement_name: 'Plank', status: 'completed', side: 'middle', target_duration_s: '60', actual_duration_s: 59.6 },
    ]),
    [{
      item_id: null,
      movement_name: 'Plank',
      kind: 'hold',
      side: null,
      target_duration_s: null,
      actual_duration_s: 60,
      status: 'completed',
      round: 1,
    }],
  );
});

Deno.test('a session followed from someone else\'s plan keeps the title it was logged with', () => {
  const s = summarizeWorkoutSession({ ...WORKOUT, plan_id: PLAN_B, title: 'Club flow', adherence: 'bogus', step_results: [] }, new Map(), 'UTC');
  assertEquals(s.plan_title, 'Club flow');
  assertEquals(s.written_by, 'unknown');
  assertEquals(s.adherence, null);
  assertEquals(s.steps_total, 0);
});

Deno.test('a club-owned plan says so without naming the club', () => {
  const s = summarizeSessionPlan({ ...PLAN, club_id: 'club-1' }, 'UTC');
  assertEquals(s.club_owned, true);
  assertEquals(s.written_by, 'club');
  assert(!JSON.stringify(s).includes('club-1'));
});

Deno.test('a copy of a club template is written by the club, in the list and the detail', () => {
  const copy = { ...PLAN, from_club_template: true };
  assertEquals(summarizeSessionPlan(copy, 'UTC').written_by, 'club');
  assertEquals(summarizeSessionPlan(copy, 'UTC').club_owned, false);
  assertEquals(sessionPlanDetail({ ...copy, blocks: [], items: [] }).about.written_by, 'club');
});

Deno.test('a plan lists its days in the runner\'s zone, and one never followed says so', () => {
  const s = summarizeSessionPlan(PLAN, 'America/New_York');
  assertEquals([s.created_on, s.last_followed_on], ['2026-11-01', '2026-12-16']);
  const never = summarizeSessionPlan({ ...PLAN, last_followed_at: null, times_followed: 0 }, 'UTC');
  assertEquals([never.last_followed_on, never.times_followed], [null, 0]);
});

Deno.test('sessionPlanDetail orders blocks and items by position, blockless items last, drops an item whose block is gone, and flags a cut-short plan', () => {
  const row: SessionPlanDetailRow = {
    ...PLAN,
    blocks: [{ id: 'b2', position: 1, name: 'Floor', rounds: 1, rest_between_s: null, rest_between_rounds_s: null }, { id: 'b1', position: 0, name: 'Standing', rounds: 1, rest_between_s: null, rest_between_rounds_s: null }],
    items: [
      { ...ITEM, id: 'loose', block_id: null, position: 0 },
      { ...ITEM, id: 'b2-0', block_id: 'b2', position: 0 },
      { ...ITEM, id: 'b1-1', block_id: 'b1', position: 1 },
      { ...ITEM, id: 'b1-0', block_id: 'b1', position: 0 },
      { ...ITEM, id: 'orphan', block_id: 'gone', position: 2 },
    ],
  };
  const { plan: d, about } = sessionPlanDetail(row);
  assertEquals(d.blocks.map((b) => [b.name, b.items.map((i) => i.item_id)]), [
    ['Standing', ['b1-0', 'b1-1']],
    ['Floor', ['b2-0']],
    [null, ['loose']],
  ]);
  assert(!JSON.stringify(d).includes('orphan'));
  assertEquals(about.items_truncated, false);
  const many = Array.from({ length: PLAN_MAX_ITEMS + 1 }, (_, i) => ({ ...ITEM, id: `i${i}`, block_id: null, position: i }));
  const cut = sessionPlanDetail({ ...PLAN, blocks: [], items: many });
  assertEquals(cut.about.items_truncated, true);
  assertEquals(cut.plan.blocks[0].items.length, PLAN_MAX_ITEMS);
});

Deno.test('rests are listed in the detail but never counted, and each step keeps its round', () => {
  const step = (over: Record<string, unknown>) => ({
    item_id: 'i1', movement_name: 'Squat', kind: 'hold', target_duration_s: 45, actual_duration_s: 45, status: 'completed', ...over,
  });
  const row = {
    id: 'w1', started_at: '2026-12-10T07:00:00Z', plan_id: null, title: 'Circuit', duration_s: 600, adherence: 'partial', checkin: null,
    step_results: [
      step({ round: 1 }),
      step({ item_id: 'b1:rest', movement_name: '', kind: 'rest', target_duration_s: 15, status: 'skipped', round: 1 }),
      step({ round: 2 }),
      step({ movement_name: 'Plank', status: 'skipped', round: 3 }),
    ],
  } as unknown as Parameters<typeof summarizeWorkoutSession>[0];
  const s = summarizeWorkoutSession(row, new Map(), 'UTC');
  assertEquals([s.steps_total, s.steps_completed, s.steps_skipped], [3, 2, 1]);
  assert(!('rounds_done' in s));
  assertEquals(s.skipped_steps, [{ movement_name: 'Plank', side: null, round: 3 }]);
  const steps = parseStepResults(row.step_results);
  assertEquals(steps[1].movement_name, 'Rest');
  assertEquals(steps.map((x) => x.round), [1, 1, 2, 3]);
  assertEquals(parseStepResults([step({})])[0].round, 1);
});

Deno.test('sessionPlanDetail reports the rounds the runner plays: missing or invalid is 1, more than 10 is 10', () => {
  const block = (id: string, position: number, rounds: unknown) =>
    ({ id, position, name: id, rounds, rest_between_s: null, rest_between_rounds_s: null }) as unknown as SessionPlanDetailRow['blocks'][number];
  const { plan: d } = sessionPlanDetail({
    ...PLAN,
    blocks: [block('a', 0, 3), block('b', 1, 0), block('c', 2, null), block('d', 3, 25), block('e', 4, 2.7)],
    items: [],
  });
  assertEquals(d.blocks.map((b) => b.rounds), [3, 1, 1, 10, 2]);
});

Deno.test('rest between rounds is reported as stored, so sending the plan back does not pin the fallback', () => {
  const block = (id: string, position: number, between: number | null, rounds: number | null) =>
    ({ id, position, name: id, rounds: 3, rest_between_s: between, rest_between_rounds_s: rounds }) as SessionPlanDetailRow['blocks'][number];
  const { plan: d } = sessionPlanDetail({ ...PLAN, blocks: [block('a', 0, 30, null), block('b', 1, 30, 0), block('c', 2, null, null)], items: [] });
  assertEquals(d.blocks.map((b) => b.rest_between_rounds_s), [null, 0, null]);
});

Deno.test('isUuid accepts a uuid and nothing else', () => {
  assert(isUuid(PLAN_A));
  assert(!isUuid(`${PLAN_A}x`));
  assert(!isUuid("' or 1=1"));
});

Deno.test('a session carries the check-in the database returned', () => {
  const s = summarizeWorkoutSession(
    { ...WORKOUT, checkin: { label: 'How does your back feel?', score: 3 } },
    new Map(),
    'UTC',
  );
  assertEquals(s.checkin, { label: 'How does your back feel?', score: 3 });
});

Deno.test('a check-in withheld for want of consent reads as none', () => {
  assertEquals(summarizeWorkoutSession({ ...WORKOUT, checkin: null }, new Map(), 'UTC').checkin, null);
});

Deno.test('a malformed check-in is dropped rather than guessed', () => {
  for (const bad of [
    'seven',
    [],
    { label: 'Back', score: 11 },
    { label: 'Back', score: -1 },
    { label: 'Back', score: 2.5 },
    { label: 'Back', score: '3' },
    { label: '  ', score: 3 },
    { score: 3 },
  ]) {
    assertEquals(parseCheckin(bad), null, JSON.stringify(bad));
  }
  assertEquals(parseCheckin({ label: ' Back ', score: 0 }), { label: 'Back', score: 0 });
});

Deno.test('a session followed from a club-written plan of the runner\'s says so', () => {
  const own = new Map([[PLAN_A, { title: 'Hip opener', written_by: 'club' as const }]]);
  assertEquals(summarizeWorkoutSession(WORKOUT, own, 'UTC').written_by, 'club');
});

Deno.test('the session and plan lists read one past the limit and say when they were cut', async () => {
  const many = (n: number) => Array.from({ length: n }, (_, i) => ({ ...WORKOUT, id: `w${i}` }));
  const deps = (rows: number) => {
    let asked = 0;
    const handler = makeMcpHandler({
      enabled: true,
      resource: RESOURCE,
      allowedOrigins: [],
      checkSession: () => Promise.resolve('live'),
      listRecentRuns: () => Promise.resolve([]),
      readTrainingPrefs: () => Promise.resolve(null),
      listPlanWorkouts: () => Promise.resolve([]),
      listPersonalRecords: () => Promise.resolve([]),
      listWorkoutSessions: (_t: string, _u: string, opts: { limit: number }) => {
        asked = opts.limit;
        return Promise.resolve(many(Math.min(rows, opts.limit)));
      },
      getWorkoutSession: () => Promise.resolve(null),
      ownSessionPlanTitles: () => Promise.resolve(new Map()),
      listSessionPlans: (_t: string, _u: string, opts: { limit: number }) =>
        Promise.resolve(Array.from({ length: Math.min(rows, opts.limit) }, (_, i) => ({ ...PLAN, id: `p${i}` }))),
      getSessionPlan: () => Promise.resolve(null),
      spendToolCall: () => Promise.resolve({ allowed: true }),
      recordToolCall: () => Promise.resolve(),
      readToolFlags: () => Promise.resolve(NO_TOOL_FLAGS),
      now: () => NOW,
    } as unknown as McpDeps);
    return { handler, asked: () => asked };
  };
  for (const [rows, truncated] of [[3, false], [4, true]] as const) {
    const d = deps(rows);
    const s = (await call(d.handler, 'list_workout_sessions', { limit: 3 })).structuredContent;
    assertEquals([d.asked(), s.truncated, s.sessions.length], [4, truncated, 3]);
    const p = (await call(d.handler, 'list_session_plans', { limit: 3 })).structuredContent;
    assertEquals([p.truncated, p.plans.length], [truncated, 3]);
  }
});
