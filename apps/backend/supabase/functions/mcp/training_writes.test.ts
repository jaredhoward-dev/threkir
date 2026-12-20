import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps, type TrainingWriteDeps } from './handler.ts';
import {
  isIsoDate,
  isTimestampWithOffset,
  manualRunPayload,
  manualRunText,
  moveText,
  runVisibility,
  TrainingWriteError,
  trainingWriteErrorText,
  trainingWriteFailure,
} from './training_writes.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { EXCLUDED_RUN_SOURCES } from './lib.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const RUN_ID = '3e000000-0000-4000-8000-0000000000f1';
const WORKOUT_ID = '3e000000-0000-4000-8000-000000000022';
const SWAPPED_ID = '3e000000-0000-4000-8000-000000000024';

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const RUN = { started_at: '2026-12-17T07:30:00-05:00', distance_m: 8000, duration_s: 2700 };

interface Opts {
  enabled?: boolean | 'throws';
  writes?: 'absent';
  fail?: Error;
  repeated?: boolean;
}

function setup(o: Opts = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown[] }> = [];
  const result = <T>(dep: string, token: string, args: unknown[], value: T): Promise<T> => {
    calls.push({ dep, token, args });
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(value);
  };
  const trainingWrites: TrainingWriteDeps = {
    logManualRun: (token, payload) =>
      result('log', token, [payload], {
        run_id: RUN_ID,
        started_at: '2026-12-17T12:30:00+00:00',
        visibility: 'private' as const,
        repeated: o.repeated ?? false,
      }),
    movePlannedWorkout: (token, id, date) =>
      result('move', token, [id, date], { workout_id: id, from_date: '2031-03-04', to_date: date, swapped_workout_id: SWAPPED_ID }),
  };
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    readToolFlags: () =>
      o.enabled === 'throws'
        ? Promise.reject(new Error('rpc failed'))
        : Promise.resolve({ ...NO_TOOL_FLAGS, training_write: o.enabled ?? true }),
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    listRecentRuns: () => Promise.resolve([]),
    readTrainingPrefs: () => Promise.resolve(null),
    listActivePlans: () => Promise.resolve([]),
    listPlanWorkouts: () => Promise.resolve([]),
    listPersonalRecords: () => Promise.resolve([]),
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    ...(o.writes === 'absent' ? {} : { trainingWrites }),
  };
  return { handler: makeMcpHandler(deps), calls };
}

async function rpc(handler: (r: Request) => Promise<Response>, body: Record<string, unknown>) {
  const res = await handler(
    new Request(RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, ...body }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}

async function tools(o: Opts = {}): Promise<Array<{ name: string; annotations?: Record<string, boolean> }>> {
  const { handler } = setup(o);
  return (await rpc(handler, { method: 'tools/list' })).result.tools;
}

const call = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) =>
  rpc(handler, { method: 'tools/call', params: { name, arguments: args } });

const WRITE_TOOLS = ['log_manual_run', 'move_planned_workout'];

Deno.test('the training write tools exist only while mcp_training_write is on', async () => {
  const names = (o: Opts) => tools(o).then((t) => t.map((x) => x.name).filter((n) => WRITE_TOOLS.includes(n)).sort());
  assertEquals(await names({}), WRITE_TOOLS);
  assertEquals(await names({ enabled: false }), []);
  assertEquals(await names({ enabled: 'throws' }), []);
  assertEquals(await names({ writes: 'absent' }), []);
});

Deno.test('annotations: both write without destroying; a move is idempotent, a log is not', async () => {
  const byName = new Map((await tools()).map((t) => [t.name, t.annotations ?? {}]));
  for (const name of WRITE_TOOLS) {
    assertEquals(byName.get(name)?.readOnlyHint, false, name);
    assertEquals(byName.get(name)?.destructiveHint, false, name);
  }
  assertEquals(byName.get('log_manual_run')?.idempotentHint, false);
  assertEquals(byName.get('move_planned_workout')?.idempotentHint, true);
});

Deno.test('the descriptions send Claude to the reads first', async () => {
  const { handler } = setup();
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  const byName = new Map(list.map((t) => [t.name, t.description]));
  assertStringIncludes(byName.get('move_planned_workout') ?? '', 'Call get_training_plan first');
  assertStringIncludes(byName.get('log_manual_run') ?? '', 'call list_recent_runs first');
  assertStringIncludes(byName.get('get_training_plan') ?? '', 'workout_id');
});

Deno.test('log_manual_run sends the token and only the fields the function reads, defaulting to a run', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'log_manual_run', RUN);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls.length, 1);
  assertEquals(calls[0].token, TOKEN);
  assertEquals(calls[0].args[0], { activity_type: 'run', ...RUN });
  assertEquals(res.result.structuredContent, { run_id: RUN_ID, started_at: '2026-12-17T12:30:00+00:00', visibility: 'private', repeated: false });
  assertStringIncludes(res.result.content[0].text, 'Only you can see it.');
});

Deno.test('log_manual_run refuses a start without an offset, or fields the app does not set, before calling', async () => {
  const { handler, calls } = setup();
  const bare = await call(handler, 'log_manual_run', { ...RUN, started_at: '2026-12-17T07:30:00' });
  assert(bare.result.isError);
  assertStringIncludes(bare.result.content[0].text, 'with its offset');
  const hr = await call(handler, 'log_manual_run', { ...RUN, avg_bpm: 150 });
  assert(hr.result?.isError || hr.error, JSON.stringify(hr));
  const swim = await call(handler, 'log_manual_run', { ...RUN, activity_type: 'swim' });
  assert(swim.result?.isError || swim.error, JSON.stringify(swim));
  const bareDate = await call(handler, 'log_manual_run', { ...RUN, started_at: '2026-12-17' });
  assert(bareDate.result.isError);
  assertStringIncludes(bareDate.result.content[0].text, 'with its offset');
  const placeholder = await call(handler, 'log_manual_run', { ...RUN, duration_s: 864_000 });
  assert(placeholder.result?.isError || placeholder.error, JSON.stringify(placeholder));
  const badRequest = await call(handler, 'log_manual_run', { ...RUN, request_id: 'x' });
  assert(badRequest.result?.isError || badRequest.error, JSON.stringify(badRequest));
  assertEquals(calls.length, 0);
});

Deno.test('log_manual_run takes 863999 s, the longest duration under the repair placeholder', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'log_manual_run', { ...RUN, distance_m: 300_000, duration_s: 863_999 });
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls.length, 1);
});

Deno.test('log_manual_run passes a request_id, and says so when the run was already logged', async () => {
  const { handler, calls } = setup({ repeated: true });
  const requestId = '0b6f2f5e-7c1d-4a8e-9f00-1234567890ab';
  const res = await call(handler, 'log_manual_run', { ...RUN, request_id: requestId });
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls[0].args[0], { activity_type: 'run', ...RUN, request_id: requestId });
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'already logged by an earlier call with this request_id; nothing new was added');
});

Deno.test('the log description asks for a request_id per write, and the move description lets a skipped workout move', async () => {
  const { handler } = setup();
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string; inputSchema: { properties: Record<string, Record<string, unknown>> } }>;
  const log = list.find((t) => t.name === 'log_manual_run');
  assertStringIncludes(log?.description ?? '', 'Send a fresh request_id with every run');
  assertEquals(log?.inputSchema.properties.duration_s.exclusiveMaximum, 864_000);
  assertEquals(log?.inputSchema.properties.request_id.type, 'string');
  assertStringIncludes(list.find((t) => t.name === 'move_planned_workout')?.description ?? '', 'A skipped workout can move');
});

Deno.test('move_planned_workout passes the workout and date, and names the swapped workout', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'move_planned_workout', { workout_id: WORKOUT_ID, new_date: '2031-03-06' });
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls[0].args, [WORKOUT_ID, '2031-03-06']);
  assertStringIncludes(res.result.content[0].text, 'Moved the workout from 2031-03-04 to 2031-03-06.');
  assertStringIncludes(res.result.content[0].text, `(${SWAPPED_ID}) moved to 2031-03-04`);
});

Deno.test('move_planned_workout refuses a bad id or an impossible date before calling', async () => {
  const { handler, calls } = setup();
  const badId = await call(handler, 'move_planned_workout', { workout_id: 'w-1', new_date: '2031-03-06' });
  assert(badId.result?.isError || badId.error, JSON.stringify(badId));
  const badDate = await call(handler, 'move_planned_workout', { workout_id: WORKOUT_ID, new_date: '2031-02-30' });
  assert(badDate.result?.isError, JSON.stringify(badDate));
  assertEquals(calls.length, 0);
});

Deno.test('a refusal the function raised comes back as a tool error naming the problem', async () => {
  const cases: Array<[string, string, string, string]> = [
    ['log_manual_run', 'MCPV1', 'started_at is in the future; only a run already done can be logged.', 'The run was not logged: started_at is in the future'],
    ['log_manual_run', 'MCPL1', 'Claude can log at most 30 runs a day; try again in 3 hour(s).', 'at most 30 runs a day'],
    ['log_manual_run', 'MCPF1', 'Changing your training from Claude is not switched on.', 'not switched on'],
    ['move_planned_workout', 'MCPV1', 'That workout is done, so it keeps its day.', 'The workout was not moved: That workout is done'],
    ['move_planned_workout', 'MCPN1', 'No planned workout of yours has that id.', 'Call get_training_plan'],
  ];
  for (const [tool, code, message, expected] of cases) {
    const { handler } = setup({ fail: new TrainingWriteError(code, message) });
    const args = tool === 'log_manual_run' ? RUN : { workout_id: WORKOUT_ID, new_date: '2031-03-06' };
    const res = await call(handler, tool, args);
    assert(res.result.isError, `${tool} ${code}`);
    assertStringIncludes(res.result.content[0].text, expected);
  }
});

Deno.test('trainingWriteFailure keeps a database message only for the refusal codes', () => {
  const refusal = trainingWriteFailure({ code: 'MCPV1', message: 'distance_m must be more than 0.' }, 'x');
  assert(refusal instanceof TrainingWriteError);
  assertEquals(trainingWriteErrorText(refusal, 'log_manual_run'), 'The run was not logged: distance_m must be more than 0.');
  const infra = trainingWriteFailure({ code: '42501', message: 'consent required: confirm age and terms' }, 'x');
  assert(!(infra instanceof TrainingWriteError));
  assertEquals(infra.message, '42501');
  assertEquals(trainingWriteErrorText(infra, 'log_manual_run'), null);
  assertEquals(trainingWriteFailure({ message: 'fetch failed' }, 'manual_run_create_failed').message, 'manual_run_create_failed');
});

Deno.test('the helpers: offsets, calendar dates, payload, visibility and texts', () => {
  assert(isTimestampWithOffset('2026-12-17T07:30:00Z'));
  assert(isTimestampWithOffset('2026-12-17T07:30-05:00'));
  assert(!isTimestampWithOffset('2026-12-17T07:30:00'));
  assert(!isTimestampWithOffset('2026-12-17'));
  assert(isIsoDate('2028-02-29'));
  assert(!isIsoDate('2027-02-29'));
  assert(!isIsoDate('2031-3-6'));
  assertEquals(manualRunPayload({ ...RUN, elevation_gain_m: null }), { activity_type: 'run', ...RUN });
  assertEquals(manualRunPayload({ ...RUN, activity_type: 'hike', elevation_gain_m: 300 }), { activity_type: 'hike', ...RUN, elevation_gain_m: 300 });
  assertEquals([runVisibility(true, false), runVisibility(false, true), runVisibility(false, false)], ['public', 'followers', 'private']);
  assertStringIncludes(manualRunText({ run_id: RUN_ID, started_at: 'x', visibility: 'public', repeated: false }), 'It is public');
  assertEquals(manualRunPayload({ ...RUN, request_id: 'abcdefgh' }), { activity_type: 'run', ...RUN, request_id: 'abcdefgh' });
  assertEquals(
    moveText({ workout_id: WORKOUT_ID, from_date: '2031-03-06', to_date: '2031-03-06', swapped_workout_id: null }),
    'That workout is already on 2031-03-06; nothing changed.',
  );
  assertEquals(
    moveText({ workout_id: WORKOUT_ID, from_date: '2031-03-04', to_date: '2031-03-05', swapped_workout_id: null }),
    'Moved the workout from 2031-03-04 to 2031-03-05.',
  );
});

Deno.test('the writes go through the definer functions, never a table write', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  for (const fn of ['mcp_log_manual_run', 'mcp_move_planned_workout']) {
    assertStringIncludes(index, `rpc('${fn}'`);
  }
  for (const table of ['runs', 'plan_workouts']) {
    assert(!new RegExp(`from\\('${table}'\\)\\s*\\.(insert|update|upsert|delete)`).test(index), `${table} written directly`);
  }
});

Deno.test('the sources the overlap refusal calls hidden are the ones the reads leave out', async () => {
  const sql = await Deno.readTextFile(new URL('../../migrations/20280310110000_manual_run_checks.sql', import.meta.url));
  const body = sql.slice(sql.indexOf('function private.mcp_hidden_run_source'));
  const list = body.match(/p_source in \(([^)]*)\)/)?.[1] ?? '';
  assertEquals([...list.matchAll(/'([a-z]+)'/g)].map((m) => m[1]).sort(), [...EXCLUDED_RUN_SOURCES].sort());
});

Deno.test('a run already in the history reaches Claude as a refusal, in the database\'s words', () => {
  const clash = new TrainingWriteError('MCPV1', 'An activity is already in the history at that time, from a source Claude cannot see.');
  assertEquals(
    trainingWriteErrorText(clash, 'log_manual_run'),
    'The run was not logged: An activity is already in the history at that time, from a source Claude cannot see.',
  );
});
