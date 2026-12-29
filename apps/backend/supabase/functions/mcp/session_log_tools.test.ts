import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  computeSessionAdherence,
  expandSessionSteps,
  MAX_SESSION_REPEATS,
  MAX_SESSION_ROUNDS,
  type SessionStepResult,
} from '../../../../web/src/lib/social/session_steps.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import type { AskedChange } from './own_data_tools.ts';
import { SESSION_LOG_MAX_ITEM_STEPS, type SessionLogDeps, sessionLogErrorText } from './session_log_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const MIGRATION = new URL('../../migrations/20280604100000_mcp_log_session.sql', import.meta.url);
const PGTAP = new URL('../../tests/mcp_log_session_test.sql', import.meta.url);
const WORKOUT_ID = '3d400000-0000-4000-8000-0000000000f1';
const PLAN_ID = '3d400000-0000-4000-8000-000000000301';
const ITEM_A = '3d400000-0000-4000-8000-00000000030a';
const ITEM_REST = '3d400000-0000-4000-8000-00000000030b';
const ITEM_C = '3d400000-0000-4000-8000-00000000030c';
const ITEM_D = '3d400000-0000-4000-8000-00000000030d';
const BLOCK = '3d400000-0000-4000-8000-000000000302';

const ARGS = {
  request_id: 'req-slog-0001',
  plan_id: PLAN_ID,
  started_at: '2026-12-18T07:30:00-05:00',
  duration_s: 900,
  steps: [{ item_id: ITEM_A, completed: 11, skipped: 1 }, { item_id: ITEM_C, completed: 2 }],
};

function setup(o: { flags?: Partial<ToolFlags>; repeated?: boolean; fail?: Error } = {}) {
  const calls: Array<{ token: string; args: unknown }> = [];
  const sessionLog: SessionLogDeps = {
    logSession: (token, payload) => {
      calls.push({ token, args: payload });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({
        workout_id: WORKOUT_ID,
        started_at: '2026-12-18T12:30:00+00:00',
        adherence: 'completed',
        completed_steps: 13,
        total_steps: o.repeated ? null : 15,
        set_count: 13,
        repeated: o.repeated ?? false,
      });
    },
  };
  const flags = { ...NO_TOOL_FLAGS, ...(o.flags ?? { gym_log_write: true }) };
  return { handler: makeMcpHandler(testDeps({ sessionLog, readToolFlags: () => Promise.resolve(flags) })), calls };
}

const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

async function rpc(handler: (r: Request) => Promise<Response>, method: string, params?: unknown) {
  const res = await handler(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, ...(params ? { params } : {}) }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}
const call = (handler: (r: Request) => Promise<Response>, args: Record<string, unknown>) =>
  rpc(handler, 'tools/call', { name: 'log_session', arguments: args });
const refusedText = (res: { error?: { message: string }; result?: { isError?: boolean; content: Array<{ text: string }> } }) => {
  assert(res.error || res.result?.isError, `expected a refusal, got ${JSON.stringify(res)}`);
  return res.error?.message ?? res.result!.content[0].text;
};

Deno.test('log_session is served only on the gym log flag, as an add', async () => {
  const tool = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.find((t: { name: string }) => t.name === 'log_session');
  assertEquals(await tool({ plan_write: true, gym_write: true, own_data_write: true }), undefined);
  const served = await tool({ gym_log_write: true });
  assertEquals(served.annotations, { readOnlyHint: false, idempotentHint: true, openWorldHint: false, destructiveHint: false });
});

Deno.test('log_session passes the counts on unchanged and says how Threkir read them', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, ARGS);
  assertEquals(res.result.structuredContent, {
    workout_id: WORKOUT_ID,
    started_at: '2026-12-18T12:30:00+00:00',
    adherence: 'completed',
    completed_steps: 13,
    total_steps: 15,
    set_count: 13,
    repeated: false,
  });
  assertEquals(calls, [{ token: TOKEN, args: ARGS }]);
  assertStringIncludes(res.result.content[0].text, '13 of 15 step(s) done, which Threkir reads as completed');
  assertStringIncludes(res.result.content[0].text, 'Only the runner can see it');
});

Deno.test('a repeat says nothing new was added', async () => {
  const res = await call(setup({ repeated: true }).handler, ARGS);
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'nothing new was added');
});

Deno.test('adherence, visibility, owner and any other unknown field never reach the database', async () => {
  const { handler, calls } = setup();
  for (const field of ['adherence', 'is_public', 'user_id', 'title', 'notes', 'metadata', 'session_adherence']) {
    assertStringIncludes(refusedText(await call(handler, { ...ARGS, [field]: 'completed' })), field);
  }
  const inStep = { ...ARGS, steps: [{ item_id: ITEM_A, completed: 1, status: 'completed' }] };
  assertStringIncludes(refusedText(await call(handler, inStep)), 'status');
  refusedText(await call(handler, { ...ARGS, steps: [] }));
  refusedText(await call(handler, { ...ARGS, steps: [{ item_id: ITEM_A, completed: SESSION_LOG_MAX_ITEM_STEPS + 1 }] }));
  refusedText(await call(handler, { ...ARGS, steps: [{ item_id: 'side-plank', completed: 1 }] }));
  refusedText(await call(handler, { ...ARGS, started_at: '2026-12-18T07:30:00' }));
  const { request_id: _r, ...noRequest } = ARGS;
  refusedText(await call(handler, noRequest));
  assertEquals(calls, []);
});

Deno.test('a refusal from the database reaches Claude in its own words; anything else is not a refusal', async () => {
  const refused = (code: string, message: string) => call(setup({ fail: new GymWriteError(code, message) }).handler, ARGS);
  assertEquals(refusedText(await refused('MCPV1', 'session: no step was done')), 'The session was not logged: session: no step was done');
  assertEquals(refusedText(await refused('MCPN1', 'The runner has no session plan')), 'The runner has no session plan');
  assertEquals(refusedText(await refused('MCPF1', 'Logging is not switched on.')), 'Logging is not switched on.');
  assertEquals(sessionLogErrorText(new Error('42501')), null);
});

/// The plan mcp_log_session_test.sql builds, and the figures it holds the
/// function to: both sides are held to the app's own calculation here.
const PLAN = {
  blocks: [{ id: BLOCK, position: 0, rounds: 2, rest_between_s: 10, rest_between_rounds_s: null }],
  items: [
    { id: ITEM_A, block_id: BLOCK, position: 0, movement_name: 'Side plank', kind: 'hold', duration_s: 30, reps: null, per_side: true, repeats: 3, rest_s: 5, side_order: 'alternate', tempo: null, cue: null },
    { id: ITEM_REST, block_id: BLOCK, position: 1, movement_name: '', kind: 'rest', duration_s: 20, reps: null, per_side: false, repeats: 1, rest_s: null, side_order: 'alternate', tempo: null, cue: null },
    { id: ITEM_C, block_id: BLOCK, position: 2, movement_name: 'Glute bridge', kind: 'reps', duration_s: null, reps: 10, per_side: false, repeats: 1, rest_s: null, side_order: 'alternate', tempo: null, cue: null },
    { id: ITEM_D, block_id: null, position: 3, movement_name: 'Cat cow', kind: 'flow', duration_s: 60, reps: null, per_side: false, repeats: 1, rest_s: null, side_order: 'alternate', tempo: null, cue: null },
  ],
};
const CASES: Array<{ name: string; done: Record<string, number>; expect: [number, number, string] }> = [
  { name: 'everything', done: { [ITEM_A]: 12, [ITEM_C]: 2, [ITEM_D]: 1 }, expect: [15, 15, 'completed'] },
  { name: 'exactly 80 %', done: { [ITEM_A]: 12 }, expect: [12, 15, 'completed'] },
  { name: 'one short of 80 %', done: { [ITEM_A]: 11 }, expect: [11, 15, 'partial'] },
];

Deno.test("adherence is the app's: the pgTAP figures come out of computeSessionAdherence", async () => {
  // deno-lint-ignore no-explicit-any
  const { steps } = expandSessionSteps(PLAN as any);
  const pgtap = await Deno.readTextFile(PGTAP);
  for (const c of CASES) {
    const left = { ...c.done };
    const results: SessionStepResult[] = steps.filter((s) => s.kind !== 'rest').map((s) => ({
      itemId: s.itemId,
      movementName: s.movementName,
      kind: s.kind,
      side: s.side,
      round: s.round,
      targetDurationS: s.durationS,
      actualDurationS: null,
      status: (left[s.itemId] = (left[s.itemId] ?? 0) - 1) >= 0 ? 'completed' : 'skipped',
    }));
    const a = computeSessionAdherence(steps, results);
    assertEquals([a.completedSteps, a.totalSteps, a.verdict], c.expect, c.name);
    assertStringIncludes(pgtap, `'(${c.expect.join(',')})'`, `mcp_log_session_test.sql holds "${c.name}" to the same figures`);
  }
});

Deno.test('the function clamps rounds and repeats where expandSessionSteps does, and draws the 80 % line in whole numbers', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `least(greatest(b.rounds, 1), ${MAX_SESSION_ROUNDS})`);
  assertStringIncludes(sql, `least(greatest(i.repeats, 1), ${MAX_SESSION_REPEATS})`);
  assertStringIncludes(sql, 'v_completed * 5 >= v_total * 4');
  assertStringIncludes(sql, "i.kind <> 'rest'");
  assertEquals(SESSION_LOG_MAX_ITEM_STEPS, MAX_SESSION_ROUNDS * MAX_SESSION_REPEATS * 2);
});

function asking(status: AskedChange['status'] = 'waiting') {
  const calls: unknown[] = [];
  const asked = (action: 'edit' | 'delete', fields: string[] | null): AskedChange => ({
    change_id: '3d400000-0000-4000-8000-0000000000c1',
    kind: 'gym_workout',
    workout_id: WORKOUT_ID,
    started_at: '2026-12-18T12:30:00+00:00',
    action,
    fields,
    status,
    expires_at: '2026-12-19T12:30:00+00:00',
    repeated: status !== 'waiting',
  });
  const ownData = {
    requestWorkoutEdit: (token: string, payload: Record<string, unknown>) => {
      calls.push({ dep: 'edit', token, payload });
      return Promise.resolve(asked('edit', Object.keys(payload).filter((k) => k !== 'request_id' && k !== 'workout_id')));
    },
    requestWorkoutDelete: (token: string, workoutId: string, requestId: string) => {
      calls.push({ dep: 'delete', token, workoutId, requestId });
      return Promise.resolve(asked('delete', null));
    },
  } as unknown as McpDeps['ownData'];
  const handler = (flags: Partial<ToolFlags>) =>
    makeMcpHandler(testDeps({ ownData, readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, ...flags }) }));
  return { handler, calls };
}
const callTool = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) =>
  rpc(handler, 'tools/call', { name, arguments: args });

Deno.test('the two session requests are served only where an app may ask to change what the runner entered', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(asking().handler(flags), 'tools/list')).result.tools
      .map((t: { name: string }) => t.name).filter((n: string) => n.startsWith('request_session_')).sort();
  assertEquals(await names({ own_data_write: true }), ['request_session_delete', 'request_session_edit']);
  assertEquals(await names({ gym_log_write: true, plan_write: true }), []);
});

Deno.test('request_session_edit asks for the title, notes, start and length, and never for steps or sets', async () => {
  const { handler, calls } = asking();
  const h = handler({ own_data_write: true });
  const edit = { request_id: 'req-sedit-0001', workout_id: WORKOUT_ID, title: 'Morning pilates', duration_s: 1200 };
  const res = await callTool(h, 'request_session_edit', edit);
  assertEquals(res.result.structuredContent.fields, ['title', 'duration_s']);
  assertStringIncludes(res.result.content[0].text, 'Nothing has changed yet');
  assertEquals(calls, [{ dep: 'edit', token: TOKEN, payload: edit }]);
  for (const field of ['exercises', 'unit', 'steps', 'adherence', 'session_adherence', 'is_public', 'plan_id']) {
    assertStringIncludes(refusedText(await callTool(h, 'request_session_edit', { ...edit, [field]: 'x' })), field);
  }
  refusedText(await callTool(h, 'request_session_edit', { ...edit, workout_id: 'latest' }));
  refusedText(await callTool(h, 'request_session_edit', { ...edit, started_at: '2026-12-18T07:30:00' }));
  assertEquals(calls.length, 1);
});

Deno.test('request_session_delete asks, and says nothing is deleted yet', async () => {
  const { handler, calls } = asking();
  const res = await callTool(handler({ own_data_write: true }), 'request_session_delete', { request_id: 'req-sdel-0001', workout_id: WORKOUT_ID });
  assertEquals([res.result.structuredContent.action, res.result.structuredContent.status], ['delete', 'waiting']);
  assertStringIncludes(res.result.content[0].text, 'Nothing has changed yet');
  assertEquals(calls, [{ dep: 'delete', token: TOKEN, workoutId: WORKOUT_ID, requestId: 'req-sdel-0001' }]);
});

Deno.test('a session may be asked about and its sets may not: the database agrees', async () => {
  const sql = await Deno.readTextFile(new URL('../../migrations/20280604100100_change_requests_session_workouts.sql', import.meta.url));
  assert(!/not \(g\.metadata \? 'session_plan_id'\)/.test(sql), 'gym_workout_to_change no longer leaves sessions out');
  assertStringIncludes(sql, "if v_workout.metadata ? 'session_plan_id' and payload ?| array['exercises', 'unit'] then");
});

Deno.test('a request the runner refused, left unanswered or changed under comes back as nothing changed, never as waiting or done', async () => {
  for (const status of ['expired', 'refused', 'stale'] as const) {
    const h = asking(status).handler({ own_data_write: true });
    for (const [name, args] of [
      ['request_session_edit', { request_id: 'req-sedit-0002', workout_id: WORKOUT_ID, title: 'Morning pilates' }],
      ['request_session_delete', { request_id: 'req-sdel-0002', workout_id: WORKOUT_ID }],
    ] as const) {
      const res = (await callTool(h, name, args)).result;
      const label = `${name} ${status}`;
      const text = res.content[0].text;
      assert(!res.isError, label);
      assert(text.startsWith('Nothing was changed: '), `${label}: ${text}`);
      assert(!text.includes('is done') && !text.includes('Nothing has changed yet'), `${label}: ${text}`);
      assertEquals([res.structuredContent.status, res.structuredContent.repeated], [status, true], label);
    }
  }
});
