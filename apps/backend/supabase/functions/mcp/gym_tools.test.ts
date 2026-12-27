import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler } from './handler.ts';
import {
  type GymReadDeps,
  type GymRoutineRow,
  GymWriteError,
  gymWriteErrorText,
  gymWriteFailure,
  type GymWorkoutRow,
  type GymWriteDeps,
  MODALITIES,
  ROUTINE_MAX_EXERCISES,
  ROUTINE_MAX_SETS,
  ROUTINE_TEXT_NOTICE,
  ROUTINES_A_DAY,
  SET_TYPES,
} from './gym_tools.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';

const MIGRATION = new URL('../../migrations/20280315100000_mcp_gym.sql', import.meta.url);
const ROUTINE_ID = '3f000000-0000-4000-8000-0000000000e1';
const NOW = Date.parse('2031-03-05T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const WORKOUT: GymWorkoutRow = {
  id: '3f000000-0000-4000-8000-0000000000f1',
  started_at: '2031-03-04T23:30:00Z',
  title: 'Legs',
  title_withheld: false,
  notes: null,
  notes_withheld: true,
  duration_s: 3000,
  set_count: 2,
  volume_kg: 600,
  from_routine_id: ROUTINE_ID,
  logged_by_connected_app: true,
  sets: [
    { exercise: 'Back squat', set_type: 'working', reps: 5, weight_kg: 60, rpe: 7, duration_s: null },
    { exercise: 'Back squat', set_type: 'working', reps: 5, weight_kg: 60, rpe: 8, duration_s: null },
  ],
};

const ROUTINE: GymRoutineRow = {
  id: ROUTINE_ID,
  title: 'Strength A',
  title_withheld: false,
  notes: null,
  notes_withheld: false,
  exercise_count: 1,
  made_by_connected_app: true,
  is_public_template: false,
  updated_at: '2031-03-01T10:00:00Z',
  exercises: [{ name: 'Back squat', modality: 'weight_reps', sets: [{ reps_min: 5, reps_max: 5, weight_kg: 60 }] }],
};

function setup(o: { write?: boolean; workouts?: GymWorkoutRow[]; routines?: GymRoutineRow[]; fail?: Error } = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown }> = [];
  const gym: GymReadDeps = {
    readTrainingPrefs: () => Promise.resolve({ time_zone: 'America/New_York', week_start_day: 1 } as never),
    listGymWorkouts: (token, opts) => {
      calls.push({ dep: 'workouts', token, args: opts });
      return Promise.resolve(o.workouts ?? [WORKOUT]);
    },
    listGymRoutines: (token) => {
      calls.push({ dep: 'routines', token, args: null });
      return Promise.resolve(o.routines ?? [ROUTINE]);
    },
  };
  const gymWrites: GymWriteDeps = {
    createRoutine: (token, payload) => {
      calls.push({ dep: 'create', token, args: payload });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ routine_id: ROUTINE_ID, repeated: false });
    },
    deleteRoutine: (token, id) => {
      calls.push({ dep: 'delete', token, args: id });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ routine_id: id, title: 'Strength A', workouts_kept: 2, restorable_until: null });
    },
  };
  const deps = testDeps({
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, gym_write: o.write ?? true }),
    gym,
    gymWrites,
    now: () => NOW,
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
const call = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) =>
  rpc(handler, { method: 'tools/call', params: { name, arguments: args } });

const ROUTINE_ARGS = {
  request_id: 'req-gym-0001',
  title: 'Strength A',
  unit: 'lb',
  exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 135 }, { reps: 5, load: 135, rest_s: 120 }] }],
};

Deno.test('the reads are always there; the writes only while mcp_gym_write is on', async () => {
  const names = async (write: boolean) =>
    (await rpc(setup({ write }).handler, { method: 'tools/list' })).result.tools.map((t: { name: string }) => t.name);
  const on = await names(true);
  const off = await names(false);
  for (const n of ['list_gym_workouts', 'list_gym_routines']) {
    assert(on.includes(n), n);
    assert(off.includes(n), n);
  }
  for (const n of ['create_gym_routine', 'delete_gym_routine']) {
    assert(on.includes(n), n);
    assert(!off.includes(n), n);
  }
});

Deno.test('list_gym_workouts gives local dates, kg loads and the withheld flag, never a note that names heart rate', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'list_gym_workouts', { from: '2031-03-01', to: '2031-03-05', limit: 5 });
  const body = res.result.structuredContent;
  assertEquals(body.time_zone, 'America/New_York');
  assertEquals(body.workouts[0].local_date, '2031-03-04');
  assertEquals(body.workouts[0].local_time, '18:30');
  assertEquals(body.workouts[0].notes_withheld, true);
  assertEquals(body.workouts[0].sets[0].weight_kg, 60);
  assertEquals(body.truncated, false);
  assertEquals((calls[0].args as { limit: number }).limit, 5);
  assertEquals((calls[0].args as { fromIso: string }).fromIso, '2031-03-01T05:00:00.000Z');
});

Deno.test('list_gym_workouts says when more matched than the limit', async () => {
  const res = await call(setup({ workouts: [WORKOUT, WORKOUT] }).handler, 'list_gym_workouts', { limit: 1 });
  assertEquals(res.result.structuredContent.truncated, true);
  assertEquals(res.result.structuredContent.workouts.length, 1);
});

Deno.test('list_gym_routines marks Claude\'s routines and carries the data notice', async () => {
  const res = await call(setup().handler, 'list_gym_routines', {});
  const body = res.result.structuredContent;
  assertEquals(body.about_text, ROUTINE_TEXT_NOTICE);
  assertEquals(body.routines[0].routine_id, ROUTINE_ID);
  assertEquals(body.routines[0].made_by_connected_app, true);
  assertEquals(body.routines[0].shared_publicly, false);
});

Deno.test('create_gym_routine passes loads in their own fields, with the unit, and requires request_id', async () => {
  const { handler, calls } = setup();
  const ok = await call(handler, 'create_gym_routine', ROUTINE_ARGS);
  assertEquals(ok.result.structuredContent, { routine_id: ROUTINE_ID, repeated: false });
  assertEquals(calls.at(-1)?.args, ROUTINE_ARGS);
  const { request_id: _, ...noId } = ROUTINE_ARGS;
  const missing = await call(handler, 'create_gym_routine', noId);
  assert(missing.result?.isError || missing.error, 'a create without request_id is refused by the schema');
  assertEquals(calls.filter((c) => c.dep === 'create').length, 1);
});

Deno.test('the create description asks for a yes and keeps loads out of names', async () => {
  const list = (await rpc(setup().handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  const of = (n: string) => list.find((t) => t.name === n)?.description ?? '';
  assertStringIncludes(of('create_gym_routine'), 'save it only after they say yes in this conversation');
  assertStringIncludes(of('create_gym_routine'), 'never write a load or a date into an exercise name');
  assertStringIncludes(of('create_gym_routine'), 'delete_gym_routine');
});

Deno.test('create_session_plan sends a lifting session with loads to create_gym_routine', async () => {
  assertStringIncludes(await Deno.readTextFile(new URL('session_writes.ts', import.meta.url)), 'use create_gym_routine for those');
  assertStringIncludes(await Deno.readTextFile(MIGRATION), 'Save it with create_gym_routine instead');
});

Deno.test('the reads are read-only and the delete is the only destructive tool', async () => {
  const tools = (await rpc(setup().handler, { method: 'tools/list' })).result.tools as Array<{ name: string; title: string; annotations: Record<string, boolean>; inputSchema: { additionalProperties: boolean } }>;
  for (const t of tools.filter((x) => x.name.includes('gym'))) {
    assert(t.title.length > 0, t.name);
    assertEquals(t.annotations.readOnlyHint, t.name.startsWith('list_'), t.name);
    assertEquals(t.annotations.destructiveHint, t.name.startsWith('delete_'), t.name);
    assertEquals(t.annotations.openWorldHint, false, t.name);
    assertEquals(t.inputSchema.additionalProperties, false, t.name);
  }
});

Deno.test('a refusal is worded for Claude; an infrastructure failure is rethrown', async () => {
  const refused = await call(
    setup({ fail: new GymWriteError('MCPV1', 'exercise 1: "Squat 60 kg" carries a load in its text') }).handler,
    'create_gym_routine',
    ROUTINE_ARGS,
  );
  assertEquals(refused.result.isError, true);
  assertStringIncludes(refused.result.content[0].text, 'The routine was not saved: exercise 1');
  assertEquals(gymWriteErrorText(new GymWriteError('MCPN1', 'No gym routine a connected app made.')), 'No gym routine a connected app made.');
  assertEquals(gymWriteErrorText(new Error('42501')), null);
  assert(gymWriteFailure({ code: 'MCPP1', message: 'Public.' }, 'x') instanceof GymWriteError);
  assertEquals(gymWriteFailure({ code: '42501', message: 'secret detail' }, 'x').message, '42501');
});

Deno.test('delete_gym_routine says what it kept', async () => {
  const res = await call(setup().handler, 'delete_gym_routine', { routine_id: ROUTINE_ID });
  assertEquals(res.result.structuredContent.workouts_kept, 2);
  assertStringIncludes(res.result.content[0].text, '2 logged workout(s) from it keep their sets');
});

Deno.test('the schema limits match the database function', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `c_max_exercises constant integer := ${ROUTINE_MAX_EXERCISES};`);
  assertStringIncludes(sql, `c_max_sets constant integer := ${ROUTINE_MAX_SETS};`);
  assertStringIncludes(sql, `c_creates_a_day constant integer := ${ROUTINES_A_DAY};`);
  assertStringIncludes(sql, `in ('${SET_TYPES.join("', '")}')`);
  assertStringIncludes(sql, `in ('${MODALITIES.join("', '")}')`);
});

Deno.test('gym rows are written only through the two functions', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  for (const fn of ['mcp_create_gym_routine', 'mcp_delete_gym_routine', 'mcp_gym_workouts', 'mcp_gym_routines']) {
    assertStringIncludes(index, `rpc('${fn}'`);
  }
  for (const table of ['gym_routines', 'gym_routine_exercises', 'gym_routine_sets', 'gym_workouts', 'gym_sets']) {
    assert(!new RegExp(`from\\('${table}'\\)`).test(index), `${table} read or written directly`);
  }
});
