import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { type FoodWriteDeps, makeMcpHandler, type McpDeps, type NutritionDeps } from './handler.ts';
import {
  type FoodWritePayload,
  FoodWriteError,
  foodPayload,
  foodWriteErrorText,
  foodWriteFailure,
  loggedDay,
  type LoggedFood,
  loggedFood,
} from './food_writes.ts';
import type { FoodLogRow } from './nutrition.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';
const NOW = Date.parse('2026-12-18T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const MEAL: FoodWritePayload = {
  started_at: '2026-12-18T07:30:00-05:00',
  meal_slot: 'breakfast',
  entries: [
    { item_name: 'Oats', calories: 300, protein_g: 10, carbs_g: 54, fat_g: 5 },
    { item_name: 'Coffee', meal_slot: 'snack' },
  ],
};

const LOGGED: LoggedFood[] = [
  { item_name: 'Oats', meal_slot: 'breakfast', started_at: '2026-12-18T12:30:00+00:00', calories: 300, protein_g: 10, carbs_g: 54, fat_g: 5 },
  { item_name: 'Coffee', meal_slot: 'snack', started_at: '2026-12-18T12:30:00+00:00', calories: null, protein_g: null, carbs_g: null, fat_g: null },
];

const DAY_ROWS: FoodLogRow[] = [
  { id: '1', started_at: '2026-12-18T12:30:00+00:00', item_name: 'Oats', meal_slot: 'breakfast', calories: 300, protein_g: 10, carbs_g: 54, fat_g: 5 },
  { id: '2', started_at: '2026-12-18T12:30:00+00:00', item_name: 'Coffee', meal_slot: 'snack', calories: null, protein_g: null, carbs_g: null, fat_g: null },
  { id: '3', started_at: '2026-12-18T06:00:00+00:00', item_name: 'Banana', meal_slot: 'snack', calories: 105.4, protein_g: 1.3, carbs_g: 27, fat_g: 0.4 },
];

interface Opts {
  write?: boolean | 'throws';
  read?: boolean;
  consent?: boolean;
  writes?: 'absent';
  fail?: Error;
  listFails?: boolean;
  timeZone?: string;
  overCeiling?: boolean;
  repeated?: boolean;
}

function setup(o: Opts = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown[] }> = [];
  const nutrition: NutritionDeps = {
    readHealthConsent: () => Promise.resolve(o.consent ?? true),
    listFoodLog: (token, userId, opts) => {
      calls.push({ dep: 'list', token, args: [userId, opts] });
      return o.listFails ? Promise.reject(new Error('57014')) : Promise.resolve(DAY_ROWS);
    },
  };
  const foodWrites: FoodWriteDeps = {
    logFood: (token, payload) => {
      calls.push({ dep: 'log', token, args: [payload] });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ logged: LOGGED, repeated: o.repeated ?? false });
    },
  };
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    readToolFlags: () =>
      o.write === 'throws'
        ? Promise.reject(new Error('rpc failed'))
        : Promise.resolve({ ...NO_TOOL_FLAGS, food_log: o.read ?? true, food_write: o.write ?? true }),
    spendToolCall: () => Promise.resolve(o.overCeiling ? { allowed: false, retryAfterSeconds: 30 } : { allowed: true }),
    recordToolCall: () => Promise.resolve(),
    listRecentRuns: () => Promise.resolve([]),
    hiddenRunCounts: () => Promise.resolve([]),
    markedDoneWorkouts: () => Promise.resolve([]),
    handEnteredRuns: () => Promise.resolve(new Set<string>()),
    getRun: () => Promise.resolve(null),
    getRunLaps: () => Promise.resolve([]),
    readTrainingPrefs: () => Promise.resolve({ week_start_day: 'monday', time_zone: o.timeZone ?? 'America/New_York' }),
    listActivePlans: () => Promise.resolve([]),
    listPlanWorkouts: () => Promise.resolve([]),
    listPersonalRecords: () => Promise.resolve([]),
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    nutrition,
    ...(o.writes === 'absent' ? {} : { foodWrites }),
    now: () => NOW,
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

const call = (handler: (r: Request) => Promise<Response>, args: Record<string, unknown>) =>
  rpc(handler, { method: 'tools/call', params: { name: 'log_food', arguments: args } });

const hasLogFood = (o: Opts) => tools(o).then((t) => t.some((x) => x.name === 'log_food'));

Deno.test('log_food exists only while mcp_food_write and mcp_food_log are both on', async () => {
  assertEquals(await hasLogFood({}), true);
  assertEquals(await hasLogFood({ write: false }), false);
  assertEquals(await hasLogFood({ write: 'throws' }), false);
  assertEquals(await hasLogFood({ read: false }), false);
  assertEquals(await hasLogFood({ writes: 'absent' }), false);
});

Deno.test('with the write flag off, list_food_log stays and a log_food call writes nothing', async () => {
  const names = (await tools({ write: false })).map((t) => t.name);
  assert(names.includes('list_food_log'));
  const { handler, calls } = setup({ write: false });
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(res.error || res.result?.isError, JSON.stringify(res));
  assertEquals(calls.filter((c) => c.dep === 'log').length, 0);
});

Deno.test('annotations: log_food writes, never destroys, and is not idempotent', async () => {
  const t = (await tools()).find((x) => x.name === 'log_food');
  assertEquals(t?.annotations?.readOnlyHint, false);
  assertEquals(t?.annotations?.destructiveHint, false);
  assertEquals(t?.annotations?.idempotentHint, false);
  assertEquals(t?.annotations?.openWorldHint, false);
});

Deno.test('log_food sends the token and only the fields the function reads, and refuses a user id', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  const log = calls.filter((c) => c.dep === 'log');
  assertEquals(log.length, 1);
  assertEquals(log[0].token, TOKEN);
  assertEquals(log[0].args[0], foodPayload(MEAL));
  const bad = await call(handler, { ...MEAL, user_id: 'user-b' });
  assert(bad.error || bad.result?.isError, 'a user_id argument is refused by the schema');
  assertEquals(calls.filter((c) => c.dep === 'log').length, 1);
});

Deno.test('log_food refuses out-of-range input before calling', async () => {
  const { handler, calls } = setup();
  for (const args of [
    { started_at: '2026-12-18T07:30:00', entries: [{ item_name: 'A' }] },
    { started_at: '2026-12-18', entries: [{ item_name: 'A' }] },
    { request_id: 'x', entries: [{ item_name: 'A' }] },
    { entries: [] },
    { entries: [{ item_name: 'A', calories: 10001 }] },
    { entries: [{ item_name: 'A', protein_g: -1 }] },
    { entries: [{ item_name: 'A', meal_slot: 'brunch' }] },
    { entries: Array.from({ length: 21 }, (_, i) => ({ item_name: `F${i}` })) },
    { entries: [{ item_name: '' }] },
  ]) {
    const res = await call(handler, args);
    assert(res.error || res.result?.isError, JSON.stringify(args));
  }
  assertEquals(calls.length, 0);
});

Deno.test('log_food returns what was logged and the day\'s new totals, in the runner\'s zone', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  const body = res.result.structuredContent;
  assertEquals(body.logged, LOGGED);
  assertEquals(body.day, {
    date: '2026-12-18',
    time_zone: 'America/New_York',
    totals: { calories: 405, proteinG: 11, carbsG: 81, fatG: 5 },
  });
  const list = calls.find((c) => c.dep === 'list');
  assertEquals(list?.args, ['user-a', {
    fromIso: '2026-12-18T05:00:00.000Z',
    toExclusiveIso: '2026-12-19T05:00:00.000Z',
    limit: 1000,
  }]);
  assertStringIncludes(res.result.content[0].text, 'Logged 2 food entries: Oats, Coffee.');
  assertStringIncludes(res.result.content[0].text, '2026-12-18 now totals 405 kcal');
});

Deno.test('log_food passes a request_id, and says so when the meal was already logged', async () => {
  const { handler, calls } = setup({ repeated: true });
  const res = await call(handler, { ...MEAL, request_id: '7c1d-req-0001' } as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals((calls.find((c) => c.dep === 'log')?.args[0] as FoodWritePayload).request_id, '7c1d-req-0001');
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'already logged by an earlier call with this request_id; nothing new was added');
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  assertStringIncludes(list.find((t) => t.name === 'log_food')?.description ?? '', 'send a fresh request_id with every meal');
});

Deno.test('a failed totals read after the write still reports the log, so Claude does not log twice', async () => {
  const { handler } = setup({ listFails: true });
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(res.result.structuredContent.day, null);
  assertStringIncludes(res.result.content[0].text, 'call list_food_log');
});

Deno.test('a refusal the function raised comes back as a tool error naming the problem', async () => {
  const cases: Array<[string, string, string]> = [
    ['MCPV1', 'entry 2: calories must be from 0 to 10000', 'Nothing was logged: entry 2: calories must be from 0 to 10000'],
    ['MCPF1', 'Logging food from Claude is not switched on.', 'not switched on'],
    ['MCPF1', 'Turn on health data consent in Threkir to log food from Claude.', 'health data consent'],
    ['MCPL1', 'Claude can log at most 100 food entries a day; nothing was logged. Try again in 3 hour(s), or log it in Threkir.', 'at most 100 food entries a day'],
  ];
  for (const [code, message, expected] of cases) {
    const { handler, calls } = setup({ fail: new FoodWriteError(code, message) });
    const res = await call(handler, MEAL as unknown as Record<string, unknown>);
    assert(res.result.isError, code);
    assertStringIncludes(res.result.content[0].text, expected);
    assertEquals(calls.filter((c) => c.dep === 'list').length, 0);
  }
});

Deno.test('any other failure stays an error whose database message is never shown', () => {
  const err = foodWriteFailure({ code: '23514', message: 'new row violates check constraint "secret detail"' });
  assert(!(err instanceof FoodWriteError));
  assertEquals(err.message, '23514');
  assertEquals(foodWriteErrorText(err), null);
  assert(foodWriteFailure({ code: 'MCPL1', message: 'limit' }) instanceof FoodWriteError);
  assertEquals(foodWriteFailure({ message: 'x' }).message, 'food_log_write_failed');
});

Deno.test('foodPayload keeps only the fields the function reads and fills nulls', () => {
  assertEquals(foodPayload({ entries: [{ item_name: 'Tea' }] }), {
    started_at: null,
    meal_slot: null,
    request_id: null,
    entries: [{ item_name: 'Tea', meal_slot: null, calories: null, protein_g: null, carbs_g: null, fat_g: null }],
  });
});

Deno.test('loggedFood reads numerics PostgREST sends as text', () => {
  assertEquals(
    loggedFood({ item_name: 'Rice', meal_slot: null, started_at: 't', calories: '205.3', protein_g: 4, carbs_g: null, fat_g: '0.4' }),
    { item_name: 'Rice', meal_slot: null, started_at: 't', calories: 205.3, protein_g: 4, carbs_g: null, fat_g: 0.4 },
  );
});

Deno.test('loggedDay bounds the runner\'s calendar day, and gives up on an unreadable time', () => {
  assertEquals(loggedDay('2026-12-19T03:00:00Z', 'America/New_York'), {
    date: '2026-12-18',
    fromIso: '2026-12-18T05:00:00.000Z',
    toExclusiveIso: '2026-12-19T05:00:00.000Z',
  });
  assertEquals(loggedDay('not a time', 'UTC'), null);
});

Deno.test('the food write goes through the definer function, never a direct insert', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, `rpc('mcp_log_food'`);
  assert(!/from\('food_log'\)\s*\.(insert|update|upsert|delete)/.test(index), 'food_log written directly');
});

Deno.test('log_food spends a tool call first, and over the ceiling writes nothing', async () => {
  const { handler, calls } = setup({ overCeiling: true });
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(res.result.isError);
  assertEquals(calls.length, 0);
});
