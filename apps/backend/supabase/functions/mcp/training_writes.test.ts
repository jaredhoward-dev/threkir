import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type TrainingWriteDeps } from './handler.ts';
import {
  isTimestampWithOffset,
  manualRunPayload,
  manualRunText,
  manualRunUndoText,
  runVisibility,
  TrainingWriteError,
  trainingWriteErrorText,
  trainingWriteFailure,
} from './training_writes.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const RUN_ID = '3e000000-0000-4000-8000-0000000000f1';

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
  page?: number;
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
    undoManualRun: (token, runId) =>
      result('undo', token, [runId], {
        run_id: runId,
        started_at: '2026-12-17T12:30:00+00:00',
        repeated: o.repeated ?? false,
        restorable_until: null,
      }),
    undoableRuns: () => Promise.resolve(new Set<string>()),
  };
  const deps = testDeps({
    readToolFlags: () =>
      o.enabled === 'throws'
        ? Promise.reject(new Error('rpc failed'))
        : Promise.resolve({ ...NO_TOOL_FLAGS, training_write: o.enabled ?? true }),
    ...(o.writes === 'absent' ? {} : { trainingWrites }),
    ...(o.page === undefined ? {} : { readConsentPage: () => Promise.resolve(o.page!) }),
  });
  return { handler: makeMcpHandler(deps), calls };
}

async function rpc(handler: (r: Request) => Promise<Response>, body: Record<string, unknown>) {
  const res = await handler(
    new Request(TEST_RESOURCE, {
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

const WRITE_TOOLS = ['log_manual_run', 'undo_manual_run'];

Deno.test('the training write tools exist only while mcp_training_write is on', async () => {
  const names = (o: Opts) => tools(o).then((t) => t.map((x) => x.name).filter((n) => WRITE_TOOLS.includes(n)).sort());
  assertEquals(await names({}), WRITE_TOOLS);
  assertEquals(await names({ enabled: false }), []);
  assertEquals(await names({ enabled: 'throws' }), []);
  assertEquals(await names({ writes: 'absent' }), []);
});

Deno.test('annotations: a log only adds, an undo takes away, and a repeat of either changes nothing more', async () => {
  const byName = new Map((await tools()).map((t) => [t.name, t.annotations ?? {}]));
  for (const name of WRITE_TOOLS) {
    assertEquals(byName.get(name)?.readOnlyHint, false, name);
    assertEquals(byName.get(name)?.destructiveHint, name === 'undo_manual_run', name);
    assertEquals(byName.get(name)?.idempotentHint, true, name);
  }
});

Deno.test('the descriptions send Claude to the reads first', async () => {
  const { handler } = setup();
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  const byName = new Map(list.map((t) => [t.name, t.description]));
  assertStringIncludes(byName.get('log_manual_run') ?? '', 'call list_recent_runs first');
  assertStringIncludes(byName.get('log_manual_run') ?? '', 'log it only after they say yes');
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

Deno.test('the log description asks for a request_id per write', async () => {
  const { handler } = setup();
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string; inputSchema: { properties: Record<string, Record<string, unknown>> } }>;
  const log = list.find((t) => t.name === 'log_manual_run');
  assertStringIncludes(log?.description ?? '', 'Send a fresh request_id with every run');
  assertEquals(log?.inputSchema.properties.duration_s.exclusiveMaximum, 864_000);
  assertEquals(log?.inputSchema.properties.request_id.type, 'string');
});

Deno.test('a refusal the function raised comes back as a tool error naming the problem', async () => {
  const cases: Array<[string, string, string, string]> = [
    ['log_manual_run', 'MCPV1', 'started_at is in the future; only a run already done can be logged.', 'The run was not logged: started_at is in the future'],
    ['log_manual_run', 'MCPL1', 'Connected apps can log at most 30 runs a day; try again in 3 hour(s).', 'at most 30 runs a day'],
    ['log_manual_run', 'MCPF1', 'Changing your training from a connected app is not switched on.', 'not switched on'],
    ['undo_manual_run', 'MCPN1', 'This app logged no run with that id.', 'This app logged no run with that id.'],
    ['undo_manual_run', 'MCPP1', 'This run was changed since this app logged it.', 'This run was changed since this app logged it.'],
    ['undo_manual_run', 'MCPL1', 'Connected apps can take back at most 30 runs a day; try again in 3 hour(s).', 'at most 30 runs a day'],
  ];
  for (const [tool, code, message, expected] of cases) {
    const { handler } = setup({ fail: new TrainingWriteError(code, message) });
    const res = await call(handler, tool, tool === 'undo_manual_run' ? { run_id: RUN_ID } : RUN);
    assert(res.result.isError, `${tool} ${code}`);
    assertStringIncludes(res.result.content[0].text, expected);
  }
});

Deno.test('trainingWriteFailure keeps a database message only for the refusal codes', () => {
  const refusal = trainingWriteFailure({ code: 'MCPV1', message: 'distance_m must be more than 0.' }, 'x');
  assert(refusal instanceof TrainingWriteError);
  assertEquals(trainingWriteErrorText(refusal), 'The run was not logged: distance_m must be more than 0.');
  const infra = trainingWriteFailure({ code: '42501', message: 'consent required: confirm age and terms' }, 'x');
  assert(!(infra instanceof TrainingWriteError));
  assertEquals(infra.message, '42501');
  assertEquals(trainingWriteErrorText(infra), null);
  assertEquals(trainingWriteFailure({ message: 'fetch failed' }, 'manual_run_create_failed').message, 'manual_run_create_failed');
});

Deno.test('the helpers: offsets, payload, visibility and texts', () => {
  assert(isTimestampWithOffset('2026-12-17T07:30:00Z'));
  assert(isTimestampWithOffset('2026-12-17T07:30-05:00'));
  assert(!isTimestampWithOffset('2026-12-17T07:30:00'));
  assert(!isTimestampWithOffset('2026-12-17'));
  assertEquals(manualRunPayload({ ...RUN, elevation_gain_m: null }), { activity_type: 'run', ...RUN });
  assertEquals(manualRunPayload({ ...RUN, activity_type: 'hike', elevation_gain_m: 300 }), { activity_type: 'hike', ...RUN, elevation_gain_m: 300 });
  assertEquals([runVisibility(true, false), runVisibility(false, true), runVisibility(false, false)], ['public', 'followers', 'private']);
  assertStringIncludes(manualRunText({ run_id: RUN_ID, started_at: 'x', visibility: 'public', repeated: false }), 'It is public');
  assertEquals(manualRunPayload({ ...RUN, request_id: 'abcdefgh' }), { activity_type: 'run', ...RUN, request_id: 'abcdefgh' });
});

Deno.test('the write goes through its definer function, never a table write', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, "rpc('mcp_log_manual_run'");
  assertStringIncludes(index, "rpc('mcp_undo_manual_run'");
  for (const table of ['runs', 'plan_workouts']) {
    assert(!new RegExp(`from\\('${table}'\\)\\s*\\.(insert|update|upsert|delete)`).test(index), `${table} written directly`);
  }
});

Deno.test('a run already in the history reaches Claude as a refusal, in the database\'s words', () => {
  const clash = new TrainingWriteError('MCPV1', 'An activity is already in the history at that time, from a source connected apps cannot see.');
  assertEquals(
    trainingWriteErrorText(clash),
    'The run was not logged: An activity is already in the history at that time, from a source connected apps cannot see.',
  );
});

Deno.test('undo_manual_run sends the token and the run id, and says what it removed', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'undo_manual_run', { run_id: RUN_ID });
  assertEquals(calls, [{ dep: 'undo', token: TOKEN, args: [RUN_ID] }]);
  assertEquals(res.result.structuredContent, {
    run_id: RUN_ID,
    started_at: '2026-12-17T12:30:00+00:00',
    repeated: false,
    restorable_until: null,
  });
  assertStringIncludes(res.result.content[0].text, `Removed run ${RUN_ID}`);
  assertStringIncludes(
    manualRunUndoText({ run_id: RUN_ID, started_at: 'x', repeated: true, restorable_until: null }),
    'An earlier call already removed run',
  );
});

Deno.test('undo_manual_run refuses what is not a run id, or another argument, before calling', async () => {
  const { handler, calls } = setup();
  assert((await call(handler, 'undo_manual_run', { run_id: 'latest' })).result.isError);
  assert((await call(handler, 'undo_manual_run', { run_id: RUN_ID, confirmed: true })).result.isError);
  assertEquals(calls, []);
});

Deno.test('undo_manual_run needs the consent page that listed it, while log_manual_run does not', async () => {
  const { handler, calls } = setup({ page: 3 });
  const undo = await call(handler, 'undo_manual_run', { run_id: RUN_ID });
  assert(undo.result.isError);
  assertStringIncludes(undo.result.content[0].text, 'did not list this');
  assert(!(await call(handler, 'log_manual_run', RUN)).result.isError);
  assertEquals(calls.map((c) => c.dep), ['log']);
});
