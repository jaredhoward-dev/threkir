import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps, type PlanWriteDeps } from './handler.ts';
import {
  type PlanCreatePayload,
  planCreatePayload,
  type PlanUpdatePayload,
  PlanWriteError,
  planWriteErrorText,
  planWriteFailure,
} from './session_writes.ts';
import { type SessionPlanDetailRow, sessionPlanDetail } from './sessions.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const PLAN_ID = '3d000000-0000-4000-8000-000000000a06';
const UPDATED_AT = '2026-12-18T12:00:00.123456+00:00';

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const PLAN: PlanCreatePayload = {
  title: 'Morning A',
  request_id: 'request-0001',
  blocks: [{ name: 'Circuit', rounds: 2, items: [{ movement_name: 'Side plank', kind: 'hold', duration_s: 20, per_side: true }] }],
};

const { request_id: _request, ...CHANGES } = PLAN;

interface Opts {
  enabled?: boolean | 'throws';
  writes?: 'absent';
  fail?: Error;
  repeated?: boolean;
  plan?: SessionPlanDetailRow;
}

function setup(o: Opts = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown[] }> = [];
  const result = <T>(dep: string, token: string, args: unknown[], value: T): Promise<T> => {
    calls.push({ dep, token, args });
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(value);
  };
  const readToolFlags = () =>
    o.enabled === 'throws'
      ? Promise.reject(new Error('rpc failed'))
      : Promise.resolve({ ...NO_TOOL_FLAGS, plan_write: o.enabled ?? true });
  const planWrites: PlanWriteDeps = {
    createPlan: (token, payload) => result('create', token, [payload], { plan_id: PLAN_ID, updated_at: UPDATED_AT, repeated: o.repeated ?? false }),
    updatePlan: (token, id, at, payload) => result('update', token, [id, at, payload], { plan_id: id, updated_at: UPDATED_AT }),
    deletePlan: (token, id) => result('delete', token, [id], { plan_id: id, title: 'Morning A', sessions_kept: 2 }),
  };
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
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
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(o.plan ?? null),
    readToolFlags,
    ...(o.writes === 'absent' ? {} : { planWrites }),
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

const WRITE_TOOLS = ['create_session_plan', 'delete_session_plan', 'update_session_plan'];

Deno.test('the write tools exist only while mcp_plan_write is on', async () => {
  const names = (o: Opts) => tools(o).then((t) => t.map((x) => x.name).filter((n) => WRITE_TOOLS.includes(n)).sort());
  assertEquals(await names({}), WRITE_TOOLS);
  assertEquals(await names({ enabled: false }), []);
  assertEquals(await names({ enabled: 'throws' }), []);
  assertEquals(await names({ writes: 'absent' }), []);
});

Deno.test('annotations: create and update write without destroying, update is idempotent, delete is destructive', async () => {
  const byName = new Map((await tools()).map((t) => [t.name, t.annotations ?? {}]));
  assertEquals(byName.get('create_session_plan')?.readOnlyHint, false);
  assertEquals(byName.get('create_session_plan')?.destructiveHint, false);
  assertEquals(byName.get('create_session_plan')?.idempotentHint, false);
  assertEquals(byName.get('update_session_plan')?.readOnlyHint, false);
  assertEquals(byName.get('update_session_plan')?.destructiveHint, false);
  assertEquals(byName.get('update_session_plan')?.idempotentHint, true);
  assertEquals(byName.get('delete_session_plan')?.readOnlyHint, false);
  assertEquals(byName.get('delete_session_plan')?.destructiveHint, true);
});

Deno.test('create sends the token and the plan as Claude wrote it', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'create_session_plan', PLAN as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(res.result.structuredContent, { plan_id: PLAN_ID, updated_at: UPDATED_AT, repeated: false });
  assertEquals(calls.length, 1);
  assertEquals(calls[0].token, TOKEN);
  assertEquals(calls[0].args[0], PLAN);
});

Deno.test('update passes the plan id and the updated_at Claude read, and refuses a bad id without calling', async () => {
  const { handler, calls } = setup();
  const ok = await call(handler, 'update_session_plan', { plan_id: PLAN_ID, updated_at: UPDATED_AT, ...CHANGES });
  assert(!ok.result.isError, JSON.stringify(ok));
  assertEquals(calls[0].args.slice(0, 2), [PLAN_ID, UPDATED_AT]);
  const bad = await call(handler, 'update_session_plan', { plan_id: PLAN_ID, updated_at: 'yesterday', ...CHANGES });
  assert(bad.result.isError);
  assertEquals(calls.length, 1);
});

Deno.test('delete reports the follow-along sessions that stay', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'delete_session_plan', { plan_id: PLAN_ID });
  assertStringIncludes(res.result.content[0].text, '2 follow-along session(s) stay in your history');
  assertEquals(calls[0].args, [PLAN_ID]);
});

Deno.test('a refusal the function raised comes back as a tool error naming the problem', async () => {
  const cases: Array<[string, string, string]> = [
    ['MCPV1', 'block 1, item 3: rest needs duration_s', 'The plan was not saved: block 1, item 3: rest needs duration_s'],
    ['MCPC1', 'The plan changed since you read it.', 'Call get_session_plan'],
    ['MCPN1', 'No session plan of yours has that id.', 'club plans cannot'],
    ['MCPF1', 'Changing session plans from Claude is not switched on.', 'not switched on'],
    ['MCPP1', 'This plan is shared publicly; make it private in Threkir before Claude can change it.', 'shared publicly'],
    ['MCPP1', 'A club class follows this plan, so changing or deleting it would change what the class follows; change it in Threkir, or detach it from the class first.', 'A club class follows this plan'],
    ['MCPL1', 'Claude can create at most 50 session plans a day; try again in 3 hour(s).', 'at most 50 session plans a day'],
  ];
  for (const [code, message, expected] of cases) {
    const { handler } = setup({ fail: new PlanWriteError(code, message) });
    const res = await call(handler, 'update_session_plan', { plan_id: PLAN_ID, updated_at: UPDATED_AT, ...CHANGES });
    assert(res.result.isError, code);
    assertStringIncludes(res.result.content[0].text, expected);
  }
});

Deno.test('a public or class plan refusal is not dressed as "not yours"', () => {
  const text = planWriteErrorText(new PlanWriteError('MCPP1', 'This plan is shared publicly; make it private in Threkir before Claude can change it.'));
  assertEquals(text, 'This plan is shared publicly; make it private in Threkir before Claude can change it.');
  assert(planWriteFailure({ code: 'MCPL1', message: 'limit' }, 'x') instanceof PlanWriteError);
});

const BLOCK_ID = '3d000000-0000-4000-8000-0000000000b1';
const ITEM_ID = '3d000000-0000-4000-8000-0000000000c1';

Deno.test('update sends the block and item ids Claude read back, so the rows keep them', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'update_session_plan', {
    plan_id: PLAN_ID,
    updated_at: UPDATED_AT,
    title: 'T',
    blocks: [
      { block_id: BLOCK_ID, items: [{ item_id: ITEM_ID, movement_name: 'A', kind: 'hold', duration_s: 20 }, { movement_name: 'New', kind: 'reps', reps: 5 }] },
      { block_id: null, items: [{ item_id: null, movement_name: 'Loose', kind: 'flow' }] },
    ],
  });
  assert(!res.result.isError, JSON.stringify(res));
  const payload = calls[0].args[2] as Required<PlanUpdatePayload>;
  assertEquals(payload.blocks[0].block_id, BLOCK_ID);
  assertEquals(payload.blocks[0].items[0].item_id, ITEM_ID);
  assert(!('item_id' in payload.blocks[0].items[1]));
  assertEquals(payload.blocks[1].block_id, null, 'the blockless group stays marked as one');
});

Deno.test('update refuses a malformed id before calling', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'update_session_plan', {
    plan_id: PLAN_ID,
    updated_at: UPDATED_AT,
    title: 'T',
    blocks: [{ block_id: 'b1', items: [{ movement_name: 'A', kind: 'hold', duration_s: 20 }] }],
  });
  assert(res.result?.isError || res.error, JSON.stringify(res));
  assertEquals(calls.length, 0);
});

Deno.test('create drops ids Claude copied from another plan', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'create_session_plan', {
    title: 'Copy',
    request_id: 'request-0002',
    blocks: [{ block_id: BLOCK_ID, items: [{ item_id: ITEM_ID, movement_name: 'A', kind: 'hold', duration_s: 20 }] }],
  });
  assert(!res.result?.isError, JSON.stringify(res));
  const payload = calls[0].args[0] as PlanCreatePayload;
  assert(!('block_id' in payload.blocks[0]));
  assert(!('item_id' in payload.blocks[0].items[0]));
});

Deno.test('planWriteFailure keeps a database message only for the refusal codes', () => {
  const refusal = planWriteFailure({ code: 'MCPV1', message: 'block 1, item 1: reps needs reps' }, 'x');
  assert(refusal instanceof PlanWriteError);
  assertEquals(planWriteErrorText(refusal), 'The plan was not saved: block 1, item 1: reps needs reps');
  const infra = planWriteFailure({ code: '42501', message: 'permission denied for table session_plans' }, 'x');
  assert(!(infra instanceof PlanWriteError));
  assertEquals(infra.message, '42501');
  assertEquals(planWriteErrorText(infra), null);
  assertEquals(planWriteFailure({ message: 'fetch failed' }, 'session_plan_create_failed').message, 'session_plan_create_failed');
});

Deno.test('planCreatePayload drops ids copied from get_session_plan and nothing else', () => {
  assertEquals(
    planCreatePayload({
      title: 'T',
      equipment: null,
      request_id: 'retry-0001',
      blocks: [{ block_id: BLOCK_ID, rounds: 2, items: [{ item_id: ITEM_ID, movement_name: 'Rest', kind: 'rest', duration_s: 10, cue: null }] }],
    }),
    {
      title: 'T',
      equipment: null,
      request_id: 'retry-0001',
      blocks: [{ rounds: 2, items: [{ movement_name: 'Rest', kind: 'rest', duration_s: 10, cue: null }] }],
    },
  );
});

/// Every column of a plan the editor can save, with each optional field both
/// set and empty, a value past Claude's own limits, an unnamed rest and items
/// in no block.
const STORED: SessionPlanDetailRow = {
  id: PLAN_ID,
  title: 'Morning A',
  discipline: null,
  equipment: 'mat',
  est_duration_min: 12,
  is_public: false,
  club_id: null,
  from_club_template: false,
  created_at: '2026-12-01T10:00:00Z',
  updated_at: UPDATED_AT,
  wait_between_steps: false,
  blocks: [
    { id: BLOCK_ID, position: 0, name: 'Circuit', rounds: 3, rest_between_s: 15, rest_between_rounds_s: null },
    { id: '3d000000-0000-4000-8000-0000000000b2', position: 1, name: null, rounds: 1, rest_between_s: null, rest_between_rounds_s: 0 },
    { id: '3d000000-0000-4000-8000-0000000000b4', position: 2, name: 'Empty', rounds: 1, rest_between_s: null, rest_between_rounds_s: null },
  ],
  items: [
    { id: ITEM_ID, block_id: BLOCK_ID, position: 0, movement_name: 'Side plank', kind: 'hold', duration_s: 20, reps: null, per_side: true, tempo: '3-1-1', cue: 'Hips high' },
    { id: '3d000000-0000-4000-8000-0000000000c2', block_id: BLOCK_ID, position: 1, movement_name: '', kind: 'rest', duration_s: 4000, reps: null, per_side: false, tempo: null, cue: null },
    { id: '3d000000-0000-4000-8000-0000000000c3', block_id: '3d000000-0000-4000-8000-0000000000b2', position: 2, movement_name: 'Dead bug', kind: 'reps', duration_s: null, reps: 10, per_side: false, tempo: null, cue: null },
    { id: '3d000000-0000-4000-8000-0000000000c4', block_id: null, position: 3, movement_name: 'Breathe', kind: 'flow', duration_s: null, reps: null, per_side: false, tempo: null, cue: null },
  ],
};

Deno.test('a plan read with get_session_plan goes back through update_session_plan unchanged', async () => {
  const { handler, calls } = setup({ plan: STORED });
  const read = await call(handler, 'get_session_plan', { plan_id: PLAN_ID });
  const sent = read.result.structuredContent.plan;
  const res = await call(handler, 'update_session_plan', sent);
  assert(!res.result.isError, JSON.stringify(res));
  const [id, at, changes] = calls[0].args as [string, string, unknown];
  assertEquals([id, at], [STORED.id, STORED.updated_at]);
  assertEquals(changes, {
    title: STORED.title,
    discipline: STORED.discipline,
    equipment: STORED.equipment,
    wait_between_steps: STORED.wait_between_steps,
    blocks: [
      ...STORED.blocks.map(({ id, position: _, ...b }) => ({ ...b, block_id: id })),
      { block_id: null, name: null, rounds: 1, rest_between_s: null, rest_between_rounds_s: null },
    ].map((b) => ({
      ...b,
      items: STORED.items.filter((i) => i.block_id === b.block_id)
        .map(({ id, position: _, block_id: _b, ...i }) => ({ ...i, item_id: id })),
    })),
  });
  assertEquals(JSON.parse(read.result.content[0].text), sessionPlanDetail(STORED));
});

Deno.test('a rename sends only the title, so nothing else can be reset', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'update_session_plan', { plan_id: PLAN_ID, updated_at: UPDATED_AT, title: 'New name' });
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls[0].args[2], { title: 'New name' });
});

Deno.test('an unknown field is refused by name at every level, before anything is written', async () => {
  const item = { movement_name: 'Squat', kind: 'reps', reps: 5 };
  const bad: Array<[string, Record<string, unknown>]> = [
    ['is_public', { title: 'T', is_public: true, blocks: [{ items: [item] }] }],
    ['blocks[0].rest_s', { title: 'T', blocks: [{ rest_s: 5, items: [item] }] }],
    ['blocks[0].items[0].weight_kg', { title: 'T', blocks: [{ items: [{ ...item, weight_kg: 60 }] }] }],
  ];
  for (const [field, plan] of bad) {
    for (const [tool, args] of [['create_session_plan', plan], ['update_session_plan', { plan_id: PLAN_ID, updated_at: UPDATED_AT, ...plan }]] as const) {
      const { handler, calls } = setup();
      const res = await call(handler, tool, args);
      const text = res.error?.message ?? res.result.content[0].text;
      assert(res.error || res.result.isError, `${tool} took ${field}`);
      assertStringIncludes(text, `unknown field ${field}`);
      assertEquals(calls.length, 0);
    }
  }
});

Deno.test('create passes request_id on, and a repeat says nothing new was added', async () => {
  const { handler, calls } = setup({ repeated: true });
  const missing = await call(handler, 'create_session_plan', { title: 'T', blocks: PLAN.blocks });
  assert(missing.error || missing.result.isError, 'a create without request_id is refused');
  const res = await call(handler, 'create_session_plan', { ...PLAN, request_id: 'retry-0001' });
  assertEquals((calls[0].args[0] as PlanCreatePayload).request_id, 'retry-0001');
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'nothing new was added');
  const bad = await call(handler, 'create_session_plan', { ...PLAN, request_id: 'short' });
  assert(bad.error || bad.result.isError);
  assertEquals(calls.length, 1);
});

Deno.test('a plan past create\'s limits goes back whole; one past what the read returns says to leave blocks out', async () => {
  const items = (n: number) =>
    Array.from({ length: n }, (_, i) => ({
      id: `3d000000-0000-4000-8000-${String(i).padStart(12, '0')}`, block_id: BLOCK_ID, position: i, movement_name: `Move ${i}`,
      kind: 'hold', duration_s: 30, reps: null, per_side: false, tempo: null, cue: null,
    }));
  const big = { ...STORED, blocks: [STORED.blocks[0]], items: items(150) };
  const { handler, calls } = setup({ plan: big });
  const read = (await call(handler, 'get_session_plan', { plan_id: PLAN_ID })).result.structuredContent;
  assertEquals([read.about.blocks_editable, read.about.note], [true, null]);
  const sent = await call(handler, 'update_session_plan', read.plan);
  assert(!sent.error && !sent.result.isError, JSON.stringify(sent));
  assertEquals(calls.length, 1);

  const huge = setup({ plan: { ...big, items: items(301) } });
  const cut = (await call(huge.handler, 'get_session_plan', { plan_id: PLAN_ID })).result.structuredContent;
  assertEquals(cut.about.blocks_editable, false);
  assertStringIncludes(cut.about.note, 'without "blocks"');
  const { blocks: _, ...own } = cut.plan;
  const rename = await call(huge.handler, 'update_session_plan', own);
  assert(!rename.error && !rename.result.isError, JSON.stringify(rename));
});

Deno.test('the descriptions say where runs and lifting go, what omission means, and that titles carry no date', async () => {
  const byName = new Map((await tools()).map((t) => [t.name, t as unknown as Record<string, never>]));
  const create = JSON.stringify(byName.get('create_session_plan'));
  for (const phrase of ['Never use it for a run', 'training plan', 'lifting session with loads', 'never put a date', 'request_id']) {
    assertStringIncludes(create, phrase);
  }
  assertStringIncludes(JSON.stringify(byName.get('update_session_plan')), 'Anything you leave out keeps its value');
  assertStringIncludes(JSON.stringify(byName.get('delete_session_plan')), 'only after they say yes');
});

Deno.test('the function never holds the secret key and the writes go through the definer functions', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  for (const fn of ['mcp_create_session_plan', 'mcp_update_session_plan', 'mcp_delete_session_plan', 'mcp_tool_flags']) {
    assertStringIncludes(index, `rpc('${fn}'`);
  }
  for (const table of ['session_plans', 'session_plan_blocks', 'session_plan_items']) {
    assert(!new RegExp(`from\\('${table}'\\)\\s*\\.(insert|update|upsert|delete)`).test(index), `${table} written directly`);
  }
});
