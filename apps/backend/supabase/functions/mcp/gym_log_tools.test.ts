import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  GYM_LOG_MAX_DURATION_S,
  GYM_LOG_MAX_EXERCISES,
  GYM_LOG_MAX_SETS,
  type GymLogDeps,
  gymLogErrorText,
  GYM_LOGS_A_DAY,
} from './gym_log_tools.ts';
import { GymWriteError, SET_TYPES } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const MIGRATION = new URL('../../migrations/20280430100000_change_requests.sql', import.meta.url);
const WORKOUT_ID = '3b200000-0000-4000-8000-0000000000f1';
const ROUTINE_ID = '3b200000-0000-4000-8000-0000000000e1';

const ARGS = {
  request_id: 'req-glog-0001',
  started_at: '2026-12-18T18:00:00-05:00',
  duration_s: 3000,
  unit: 'lb',
  routine_id: ROUTINE_ID,
  exercises: [
    { name: 'Back squat', sets: [{ set_type: 'warmup', reps: 10, load: 45 }, { reps: 5, load: 135, rpe: 8.5 }] },
    { name: 'Plank', sets: [{ duration_s: 60 }] },
  ],
};

function setup(o: { flags?: Partial<ToolFlags>; repeated?: boolean; fail?: Error } = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown }> = [];
  const gymLog: GymLogDeps = {
    logWorkout: (token, payload) => {
      calls.push({ dep: 'log', token, args: payload });
      return o.fail
        ? Promise.reject(o.fail)
        : Promise.resolve({ workout_id: WORKOUT_ID, started_at: '2026-12-18T23:00:00+00:00', set_count: 3, volume_kg: 510.25, repeated: o.repeated ?? false });
    },
    undoWorkout: (token, id) => {
      calls.push({ dep: 'undo', token, args: id });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ workout_id: id, started_at: '2026-12-18T23:00:00+00:00', restorable_until: null });
    },
    undoableWorkouts: () => Promise.resolve(new Set<string>()),
  };
  const flags = { ...NO_TOOL_FLAGS, ...(o.flags ?? { gym_log_write: true }) };
  return { handler: makeMcpHandler(testDeps({ gymLog, readToolFlags: () => Promise.resolve(flags) })), calls };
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
const call = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) =>
  rpc(handler, 'tools/call', { name, arguments: args });
const refusedText = (res: { error?: { message: string }; result?: { isError?: boolean; content: Array<{ text: string }> } }) => {
  assert(res.error || res.result?.isError, `expected a refusal, got ${JSON.stringify(res)}`);
  return res.error?.message ?? res.result!.content[0].text;
};

Deno.test('the two tools are served only on their own flag', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools
      .map((t: { name: string }) => t.name).filter((n: string) => n.endsWith('_gym_workout')).sort();
  assertEquals(await names({ gym_log_write: true }), ['log_gym_workout', 'undo_gym_workout']);
  assertEquals(await names({ gym_write: true, training_write: true }), []);
});

Deno.test('log_gym_workout passes the workout on unchanged, loads in the unit given', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'log_gym_workout', ARGS);
  assertEquals(res.result.structuredContent, {
    workout_id: WORKOUT_ID,
    started_at: '2026-12-18T23:00:00+00:00',
    set_count: 3,
    volume_kg: 510.25,
    repeated: false,
  });
  assertEquals(calls, [{ dep: 'log', token: TOKEN, args: ARGS }]);
  assertStringIncludes(res.result.content[0].text, 'Only the runner can see it');
});

Deno.test('a repeat says nothing new was added', async () => {
  const res = await call(setup({ repeated: true }).handler, 'log_gym_workout', ARGS);
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'nothing new was added');
});

Deno.test('visibility, owner, source and any other unknown field never reach the database', async () => {
  const { handler, calls } = setup();
  for (const field of ['is_public', 'user_id', 'source', 'external_id', 'title', 'notes', 'metadata']) {
    assertStringIncludes(refusedText(await call(handler, 'log_gym_workout', { ...ARGS, [field]: 'x' })), field);
  }
  const inSet = { ...ARGS, exercises: [{ name: 'Row', sets: [{ reps: 8, weight_kg: 40 }] }] };
  assertStringIncludes(refusedText(await call(handler, 'log_gym_workout', inSet)), 'weight_kg');
  assertEquals(calls, []);
});

Deno.test('a workout without its id, length, unit or a real start is refused before the database', async () => {
  const { handler, calls } = setup();
  for (const field of ['request_id', 'started_at', 'duration_s', 'unit', 'exercises'] as const) {
    const { [field]: _, ...rest } = ARGS;
    refusedText(await call(handler, 'log_gym_workout', rest));
  }
  for (const started_at of ['2026-12-18T18:00:00', '2026-13-45T18:00:00Z']) {
    refusedText(await call(handler, 'log_gym_workout', { ...ARGS, started_at }));
  }
  refusedText(await call(handler, 'undo_gym_workout', { workout_id: 'latest' }));
  assertEquals(calls, []);
});

Deno.test('undo_gym_workout names what it removed', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'undo_gym_workout', { workout_id: WORKOUT_ID });
  assertEquals(res.result.structuredContent, { workout_id: WORKOUT_ID, started_at: '2026-12-18T23:00:00+00:00', restorable_until: null });
  assertEquals(calls, [{ dep: 'undo', token: TOKEN, args: WORKOUT_ID }]);
});

Deno.test('a refusal reaches the runner in words; an infrastructure failure does not', async () => {
  const overlap = await call(
    setup({ fail: new GymWriteError('MCPV1', 'a workout is already logged at that time') }).handler,
    'log_gym_workout',
    ARGS,
  );
  assertEquals(refusedText(overlap), 'The workout was not logged: a workout is already logged at that time');
  const edited = await call(
    setup({ fail: new GymWriteError('MCPP1', 'This workout was edited since this app logged it.') }).handler,
    'undo_gym_workout',
    { workout_id: WORKOUT_ID },
  );
  assertEquals(refusedText(edited), 'This workout was edited since this app logged it.');
  assertEquals(gymLogErrorText(new Error('42501')), null);
});

Deno.test('both descriptions ask for a yes first', async () => {
  const tools = (await rpc(setup().handler, 'tools/list')).result.tools as Array<{ name: string; description: string }>;
  for (const name of ['log_gym_workout', 'undo_gym_workout']) {
    assertStringIncludes(tools.find((t) => t.name === name)!.description, 'only after they say yes in this conversation');
  }
});

Deno.test('the schema limits match the database function', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `c_max_exercises constant integer := ${GYM_LOG_MAX_EXERCISES};`);
  assertStringIncludes(sql, `c_max_sets constant integer := ${GYM_LOG_MAX_SETS};`);
  assertStringIncludes(sql, `c_max_workout_s constant integer := ${GYM_LOG_MAX_DURATION_S};`);
  assertStringIncludes(sql, `c_logs_a_day constant integer := ${GYM_LOGS_A_DAY};`);
  assertStringIncludes(sql, `not in ('${SET_TYPES.join("', '")}')`);
});
