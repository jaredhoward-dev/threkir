import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { type FoodWriteDeps, makeMcpHandler, type NutritionDeps } from './handler.ts';
import {
  type FoodWritePayload,
  FoodWriteError,
  foodPayload,
  foodWriteErrorText,
  foodWriteFailure,
  foodChanges,
  foodRow,
  loggedDay,
  shownFoodRow,
  writeEntryOf,
} from './food_writes.ts';
import { FOOD_NAME_WITHHELD_NOTE, FOOD_TEXT_NOTICE, FOOD_UNDO_ONE_DAY_NOTE, type FoodLogRow, type ShownFoodRow } from './nutrition.ts';
import { HOSTILE_MARK, HOSTILE_TEXTS } from './test_hostile_text.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const NOW = Date.parse('2026-12-18T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const MEAL: FoodWritePayload = {
  request_id: '7c1d-req-meal',
  started_at: '2026-12-18T07:30:00-05:00',
  meal_slot: 'breakfast',
  entries: [
    { item_name: 'Oats', calories: 300, protein_g: 10, carbs_g: 54, fat_g: 5, is_estimate: true },
    { item_name: 'Coffee', is_estimate: false },
  ],
};

function row(over: Partial<FoodLogRow>): FoodLogRow {
  return {
    id: '1',
    started_at: '2026-12-18T12:30:00+00:00',
    item_name: 'Oats',
    meal_slot: 'breakfast',
    calories: 300,
    protein_g: 10,
    carbs_g: 54,
    fat_g: 5,
    fiber_g: null,
    sugar_g: null,
    sodium_mg: null,
    saturated_fat_g: null,
    cholesterol_mg: null,
    is_estimate: true,
    logged_by_connector: true,
    ...over,
  };
}

const COFFEE = row({ id: '3f000000-0000-4000-8000-0000000c0ffe', item_name: 'Coffee', meal_slot: null, calories: null, protein_g: null, carbs_g: null, fat_g: null, is_estimate: false });
const LOGGED: FoodLogRow[] = [row({}), COFFEE];
const DAY_ROWS: FoodLogRow[] = [
  ...LOGGED,
  row({ id: '3', started_at: '2026-12-18T06:00:00+00:00', item_name: 'Banana', meal_slot: 'snack', calories: 105.4, protein_g: 1.3, carbs_g: 27, fat_g: 0.4, is_estimate: false, logged_by_connector: false }),
];
const ENTRY_ID = '3f000000-0000-4000-8000-00000000f001';

interface Opts {
  write?: boolean | 'throws';
  read?: boolean;
  consent?: boolean;
  writes?: 'absent';
  fail?: Error;
  listFails?: boolean;
  prefsFail?: boolean;
  reports?: string[];
  timeZone?: string;
  overCeiling?: boolean;
  repeated?: boolean;
  logged?: ShownFoodRow[];
  nameHeldBack?: boolean;
  entry?: FoodLogRow;
  previous?: FoodLogRow;
  deleted?: FoodLogRow;
  restorableUntil?: string;
}

function setup(o: Opts = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown[] }> = [];
  const held = (r: FoodLogRow): ShownFoodRow => (o.nameHeldBack ? { ...r, item_name: null } : r);
  const nutrition: NutritionDeps = {
    readHealthConsent: () => Promise.resolve(o.consent ?? true),
    listFoodLog: (token, userId, opts) => {
      calls.push({ dep: 'list', token, args: [userId, opts] });
      return o.listFails ? Promise.reject(new Error('57014')) : Promise.resolve(DAY_ROWS);
    },
    readNutritionTargets: () => Promise.reject(new Error('not read here')),
    readWaterIntake: () => Promise.reject(new Error('not read here')),
  };
  const foodWrites: FoodWriteDeps = {
    logFood: (token, payload) => {
      calls.push({ dep: 'log', token, args: [payload] });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ logged: o.logged ?? LOGGED, repeated: o.repeated ?? false });
    },
    updateFoodEntry: (token, entryId, changes) => {
      calls.push({ dep: 'update', token, args: [entryId, changes] });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ entry: held(o.entry ?? row({ calories: 420 })), previous: held(o.previous ?? row({ sodium_mg: 5 })) });
    },
    deleteFoodEntry: (token, entryId) => {
      calls.push({ dep: 'delete', token, args: [entryId] });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ deleted: held(o.deleted ?? COFFEE), repeated: o.repeated ?? false, restorable_until: o.restorableUntil ?? null });
    },
  };
  const deps = testDeps({
    readToolFlags: () =>
      o.write === 'throws'
        ? Promise.reject(new Error('rpc failed'))
        : Promise.resolve({ ...NO_TOOL_FLAGS, food_log: o.read ?? true, food_write: o.write ?? true }),
    spendToolCall: () => Promise.resolve(o.overCeiling ? { allowed: false, retryAfterSeconds: 30 } : { allowed: true }),
    readTrainingPrefs: () =>
      o.prefsFail
        ? Promise.reject(new Error('57014'))
        : Promise.resolve({ week_start_day: 'monday', time_zone: o.timeZone ?? 'America/New_York' }),
    reportFailure: (where) => {
      o.reports?.push(where);
      return Promise.resolve();
    },
    nutrition,
    ...(o.writes === 'absent' ? {} : { foodWrites }),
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

async function tools(o: Opts = {}): Promise<Array<{ name: string; annotations?: Record<string, boolean> }>> {
  const { handler } = setup(o);
  return (await rpc(handler, { method: 'tools/list' })).result.tools;
}

const call = (handler: (r: Request) => Promise<Response>, args: Record<string, unknown>, name = 'log_food') =>
  rpc(handler, { method: 'tools/call', params: { name, arguments: args } });

const WRITES = ['log_food', 'update_food_entry', 'delete_food_entry'];
const hasLogFood = async (o: Opts) => {
  const names = (await tools(o)).map((t) => t.name);
  const present = WRITES.filter((n) => names.includes(n)).length;
  assert(present === 0 || present === WRITES.length, 'the three food writes come and go together');
  return present > 0;
};

Deno.test('the food writes exist only while mcp_food_write and mcp_food_log are both on', async () => {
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

Deno.test('annotations: log_food only adds, and a repeat adds nothing more', async () => {
  const t = (await tools()).find((x) => x.name === 'log_food');
  assertEquals(t?.annotations?.readOnlyHint, false);
  assertEquals(t?.annotations?.destructiveHint, false);
  assertEquals(t?.annotations?.idempotentHint, true);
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
    { request_id: 'req-bad-0001', started_at: '2026-12-18T07:30:00', entries: [{ item_name: 'A', is_estimate: false }] },
    { request_id: 'req-bad-0001', started_at: '2026-12-18', entries: [{ item_name: 'A', is_estimate: false }] },
    { request_id: 'x', entries: [{ item_name: 'A', is_estimate: false }] },
    { entries: [{ item_name: 'No request id', is_estimate: false }] },
    { request_id: 'req-bad-0001', entries: [] },
    { request_id: 'req-bad-0001', entries: [{ item_name: 'A', is_estimate: false, calories: 10001 }] },
    { request_id: 'req-bad-0001', entries: [{ item_name: 'A', is_estimate: false, protein_g: -1 }] },
    { request_id: 'req-bad-0001', entries: [{ item_name: 'A', is_estimate: false, meal_slot: 'brunch' }] },
    { request_id: 'req-bad-0001', entries: Array.from({ length: 21 }, (_, i) => ({ item_name: `F${i}`, is_estimate: false })) },
    { request_id: 'req-bad-0001', entries: [{ item_name: '', is_estimate: false }] },
    { request_id: 'req-bad-0001', entries: [{ item_name: 'No estimate flag', calories: 100 }] },
    { request_id: 'req-bad-0001', entries: [{ item_name: 'A', is_estimate: false, weight_g: 100 }] },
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
  assertEquals(
    body.logged.map((e: Record<string, unknown>) => [e.entry_id, e.item_name, e.meal_slot, e.local_time, e.is_estimate]),
    [['1', 'Oats', 'breakfast', '07:30', true], ['3f000000-0000-4000-8000-0000000c0ffe', 'Coffee', 'snack', '07:30', false]],
  );
  assertEquals(body.day, {
    date: '2026-12-18',
    time_zone: 'America/New_York',
    time_zone_known: true,
    entry_count: 3,
    estimated_entries: 1,
    totals: {
      calories: { total: null, at_least: 405, entries_missing: 1 },
      protein_g: { total: null, at_least: 11, entries_missing: 1 },
      carbs_g: { total: null, at_least: 81, entries_missing: 1 },
      fat_g: { total: null, at_least: 5, entries_missing: 1 },
    },
  });
  const list = calls.find((c) => c.dep === 'list');
  assertEquals(list?.args, ['user-a', {
    fromIso: '2026-12-18T05:00:00.000Z',
    toExclusiveIso: '2026-12-19T05:00:00.000Z',
    limit: 1000,
  }]);
  const text = res.result.content[0].text;
  assertStringIncludes(text, 'Logged 2 food entries. 2026-12-18 so far');
  assertEquals(JSON.parse(text.split('\n').at(-1)!), {
    logged: [
      { entry_id: '1', item_name: 'Oats', meal_slot: 'breakfast', is_estimate: true },
      { entry_id: '3f000000-0000-4000-8000-0000000c0ffe', item_name: 'Coffee', meal_slot: 'snack', is_estimate: false },
    ],
  });
  assertStringIncludes(text, '2026-12-18 so far: at least 405 kcal');
  assertStringIncludes(text, 'of 3 entries, missing calories on 1');
  assert(!text.includes('now totals'), text);
});

Deno.test('log_food passes a request_id, and says so when the meal was already logged', async () => {
  const { handler, calls } = setup({ repeated: true });
  const res = await call(handler, { ...MEAL, request_id: '7c1d-req-0001' } as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals((calls.find((c) => c.dep === 'log')?.args[0] as FoodWritePayload).request_id, '7c1d-req-0001');
  assertEquals(res.result.structuredContent.repeated, true);
  assertStringIncludes(res.result.content[0].text, 'already in the food log; nothing new was added');
  const list = (await rpc(handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  assertStringIncludes(list.find((t) => t.name === 'log_food')?.description ?? '', 'request_id is required');
});

Deno.test('a failed totals read after the write still reports the log, so Claude does not log twice', async () => {
  const reports: string[] = [];
  const { handler } = setup({ listFails: true, reports });
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(res.result.structuredContent.day, null);
  assertStringIncludes(res.result.content[0].text, 'call list_food_log');
  assertEquals(reports, ['food day totals'], 'the failure reaches Sentry, named');
});

Deno.test('an unreadable time zone stops a food write before it happens, rather than guessing the day', async () => {
  const { handler, calls } = setup({ prefsFail: true });
  for (const [name, args] of [['log_food', MEAL], ['update_food_entry', { entry_id: ENTRY_ID, calories: 1 }], ['delete_food_entry', { entry_id: ENTRY_ID }]] as const) {
    const res = await call(handler, args as unknown as Record<string, unknown>, name);
    assert(res.error || res.result?.isError, name);
  }
  assertEquals(calls, []);
});

Deno.test('a refusal the function raised comes back as a tool error naming the problem', async () => {
  const cases: Array<[string, string, string]> = [
    ['MCPV1', 'entry 2: calories must be from 0 to 10000', 'Nothing was logged: entry 2: calories must be from 0 to 10000'],
    ['MCPF1', 'Logging food from a connected app is not switched on.', 'not switched on'],
    ['MCPF1', 'Turn on health data consent in Threkir to log food from a connected app.', 'health data consent'],
    ['MCPL1', 'Connected apps can log at most 100 food entries a day; nothing was logged. Try again in 3 hour(s), or log it in Threkir.', 'at most 100 food entries a day'],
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
  assertEquals(foodPayload({ request_id: 'req-tea-0001', entries: [{ item_name: 'Tea', is_estimate: false, fiber_g: 1 }] }), {
    started_at: null,
    meal_slot: null,
    request_id: 'req-tea-0001',
    entries: [{
      item_name: 'Tea', meal_slot: null, calories: null, protein_g: null, carbs_g: null, fat_g: null,
      fiber_g: 1, sugar_g: null, sodium_mg: null, saturated_fat_g: null, cholesterol_mg: null, is_estimate: false,
    }],
  });
});

Deno.test('foodRow reads numerics sent as text and never invents a flag', () => {
  const r = foodRow({ id: 'x', item_name: 'Rice', meal_slot: null, started_at: 't', calories: '205.3', protein_g: 4, carbs_g: null, fat_g: '0.4' });
  assertEquals([r.calories, r.protein_g, r.carbs_g, r.fat_g, r.sodium_mg], [205.3, 4, null, 0.4, null]);
  assertEquals([r.is_estimate, r.logged_by_connector], [false, false]);
});

Deno.test('foodChanges sends what the call named, a null included, and nothing else', () => {
  assertEquals(foodChanges({ calories: 420, sugar_g: null, item_name: undefined }), { calories: 420, sugar_g: null });
});

Deno.test('update_food_entry sends the changes and returns arguments that undo it', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, { entry_id: ENTRY_ID, calories: 420, sugar_g: null }, 'update_food_entry');
  assert(!res.result.isError, JSON.stringify(res));
  assertEquals(calls[0], { dep: 'update', token: TOKEN, args: [ENTRY_ID, { calories: 420, sugar_g: null }] });
  const body = res.result.structuredContent;
  assertEquals(body.entry.calories, 420);
  assertEquals(body.undo, { entry_id: '1', started_at: '2026-12-18T12:30:00+00:00', ...writeEntryOf(row({ sodium_mg: 5 })) });
  assertEquals(body.day.date, '2026-12-18');
  const back = await call(handler, { ...body.undo, entry_id: ENTRY_ID }, 'update_food_entry');
  assert(!back.result?.isError && !back.error, 'the undo arguments pass the tool\'s own schema');
});

Deno.test('delete_food_entry returns log_food arguments that log the entry again', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, { entry_id: ENTRY_ID }, 'delete_food_entry');
  assertEquals(calls[0], { dep: 'delete', token: TOKEN, args: [ENTRY_ID] });
  const { undo, deleted } = res.result.structuredContent;
  assertEquals(deleted.item_name, 'Coffee');
  assertEquals(undo.request_id, `undo-${COFFEE.id.replaceAll('-', '')}`, 'the undo\'s request_id comes from the entry, so every reply gives the same one');
  const again = await call(handler, undo);
  assert(!again.result?.isError && !again.error, 'the undo arguments pass log_food\'s own schema');
  assertEquals((calls.find((c) => c.dep === 'log')?.args[0] as FoodWritePayload).entries[0].item_name, 'Coffee');
});

Deno.test('a retried log_food whose entry the runner renamed to mention heart rate comes back without the name', async () => {
  const renamed = shownFoodRow({ ...row({ logged_by_connector: false }), item_name: null });
  assertEquals(renamed.item_name, null);
  assertEquals(shownFoodRow(COFFEE).item_name, 'Coffee');
  const res = await call(setup({ repeated: true, logged: [renamed, COFFEE] }).handler, MEAL as unknown as Record<string, unknown>);
  assert(!res.result.isError, JSON.stringify(res));
  const body = res.result.structuredContent;
  assertEquals(body.logged.map((e: { item_name: string | null }) => e.item_name), [null, 'Coffee']);
  assertEquals(body.names_note, FOOD_NAME_WITHHELD_NOTE);
  const text = res.result.content[0].text;
  assertStringIncludes(text, 'These 2 food entries were already in the food log; nothing new was added.');
  assertEquals(
    JSON.parse(text.split('\n').at(-1)!).logged.map((e: { item_name: string | null }) => e.item_name),
    [null, 'Coffee'],
  );
  assertStringIncludes(text, FOOD_NAME_WITHHELD_NOTE);
  const plain = (await call(setup().handler, MEAL as unknown as Record<string, unknown>)).result;
  assertEquals(plain.structuredContent.names_note, undefined);
  assert(!plain.content[0].text.includes('not shown'), plain.content[0].text);
});

Deno.test('the retry key and the undo\'s product are the database\'s: no logged_by_connector in the lookup, the product from the kept delete', async () => {
  const sql = await Deno.readTextFile(new URL('../../migrations/20280619100000_mcp_food_request_ids.sql', import.meta.url));
  const fn = sql.slice(sql.indexOf('create or replace function public.mcp_log_food('));
  const body = fn.slice(0, fn.indexOf('\n$$;'));
  assert(!/f\.logged_by_connector and left\(f\.external_id/.test(body), 'an entry the runner corrected must still answer for its request_id');
  assertStringIncludes(body, 'select d.product_ref from private.mcp_food_deletions d');
  assertStringIncludes(sql, 'values (v_old.id, v_old.user_id, v_gone, v_old.product_ref)');
  const tools = await Deno.readTextFile(new URL('nutrition_tools.ts', import.meta.url));
  assertStringIncludes(tools, 'the entry logged again keeps the product the food came from');
});

Deno.test('a changed or deleted entry whose name is held back comes back without it, and its undo leaves the name out', async () => {
  const changed = (await call(setup({ nameHeldBack: true }).handler, { entry_id: ENTRY_ID, calories: 420 }, 'update_food_entry')).result;
  assertEquals(changed.structuredContent.entry.item_name, null);
  assertEquals(changed.structuredContent.names_note, FOOD_NAME_WITHHELD_NOTE);
  assert(!('item_name' in changed.structuredContent.undo), 'the undo never sends a null name');
  assertStringIncludes(changed.content[0].text, FOOD_NAME_WITHHELD_NOTE);

  const { handler, calls } = setup({ nameHeldBack: true });
  const back = await call(handler, { ...changed.structuredContent.undo, entry_id: ENTRY_ID }, 'update_food_entry');
  assert(!back.result?.isError && !back.error, 'the undo passes update_food_entry\'s own schema');
  const gone = (await call(handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result;
  assertEquals(gone.structuredContent.deleted.item_name, null);
  assertEquals(gone.structuredContent.names_note, `${FOOD_NAME_WITHHELD_NOTE} ${FOOD_UNDO_ONE_DAY_NOTE}`);
  assertStringIncludes(gone.content[0].text, FOOD_UNDO_ONE_DAY_NOTE);
  const kept = (await call(setup({ nameHeldBack: true, restorableUntil: '2027-01-15T12:00:00Z' }).handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result;
  assertEquals(kept.structuredContent.names_note, FOOD_NAME_WITHHELD_NOTE, 'the trash keeps the name past the day');
  assert(!('item_name' in gone.structuredContent.undo.entries[0]));
  const again = await call(handler, gone.structuredContent.undo);
  assert(!again.result?.isError && !again.error, 'the undo passes log_food\'s own schema');
  assertEquals((calls.find((c) => c.dep === 'log')?.args[0] as FoodWritePayload).entries[0].item_name, null, 'the database puts the name back');

  const plain = (await call(setup().handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result;
  assertEquals(plain.structuredContent.names_note, undefined);
});

Deno.test('a delete retried after a lost reply hands back the same entry and the same undo', async () => {
  const first = (await call(setup().handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result.structuredContent;
  const again = (await call(setup({ repeated: true }).handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result;
  assertEquals(again.structuredContent.undo, first.undo);
  assertEquals([first.repeated, again.structuredContent.repeated], [false, true]);
  assertStringIncludes(again.content[0].text, 'The entry was already deleted. To undo');
  assertEquals(JSON.parse(again.content[0].text.split('\n').at(-1)!).deleted.item_name, 'Coffee');
});

Deno.test('update and delete refuse a bad id, no change, a user id and an unknown field before calling', async () => {
  const { handler, calls } = setup();
  for (const [name, args] of [
    ['update_food_entry', { entry_id: 'x', calories: 1 }],
    ['update_food_entry', { entry_id: ENTRY_ID }],
    ['update_food_entry', { entry_id: ENTRY_ID, item_name: null }],
    ['update_food_entry', { entry_id: ENTRY_ID, started_at: '2026-12-18' }],
    ['update_food_entry', { entry_id: ENTRY_ID, calories: 1, user_id: 'user-b' }],
    ['delete_food_entry', { entry_id: 'x' }],
    ['delete_food_entry', {}],
  ] as const) {
    const res = await call(handler, args, name);
    assert(res.error || res.result?.isError, `${name} ${JSON.stringify(args)}`);
  }
  assertEquals(calls, []);
});

Deno.test('a refused change or delete says what did not happen', async () => {
  const bad = setup({ fail: new FoodWriteError('MCPV1', 'the entry: needs item_name') });
  const upd = await call(bad.handler, { entry_id: ENTRY_ID, calories: 1 }, 'update_food_entry');
  assertEquals(upd.result.content[0].text, 'Nothing was changed: the entry: needs item_name');
  const gone = setup({ fail: foodWriteFailure({ code: 'MCPN1', message: 'There is no food log entry with that id.' }) });
  const del = await call(gone.handler, { entry_id: ENTRY_ID }, 'delete_food_entry');
  assert(del.result.isError);
  assertEquals(del.result.content[0].text, 'There is no food log entry with that id.');
});

Deno.test('the descriptions ask for confirmation, mark estimates and forbid correction entries', async () => {
  const list = await tools() as Array<{ name: string; description: string; annotations: Record<string, boolean> }>;
  const get = (n: string) => list.find((t) => t.name === n)!;
  assertStringIncludes(get('log_food').description, 'get their yes');
  assertStringIncludes(get('log_food').description, 'say that you are estimating');
  for (const n of WRITES) assertStringIncludes(get(n).description, '"correction"');
  assertEquals(get('delete_food_entry').annotations.destructiveHint, true);
  assertEquals(get('update_food_entry').annotations.destructiveHint, true);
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
  for (const fn of ['mcp_log_food', 'mcp_update_food_entry', 'mcp_delete_food_entry']) assertStringIncludes(index, `rpc('${fn}'`);
  assert(!/from\('food_log'\)\s*\.(insert|update|upsert|delete)/.test(index), 'food_log written directly');
});

Deno.test('log_food spends a tool call first, and over the ceiling writes nothing', async () => {
  const { handler, calls } = setup({ overCeiling: true });
  const res = await call(handler, MEAL as unknown as Record<string, unknown>);
  assert(res.result.isError);
  assertEquals(calls.length, 0);
});

function marked(value: unknown, key = '', out: Array<[string, string]> = []): Array<[string, string]> {
  if (typeof value === 'string') {
    if (value.includes(HOSTILE_MARK)) out.push([key, value]);
  } else if (Array.isArray(value)) for (const v of value) marked(v, key, out);
  else if (value !== null && typeof value === 'object') for (const [k, v] of Object.entries(value)) marked(v, k, out);
  return out;
}

Deno.test('a food write hands a name back only as the value of item_name, beside the notice, in no sentence of its own', async () => {
  for (const hostile of HOSTILE_TEXTS) {
    const planted = row({ item_name: hostile.text });
    const replies = [
      ['log_food', MEAL as unknown as Record<string, unknown>, setup({ logged: [planted, COFFEE] }), 1],
      ['log_food', MEAL as unknown as Record<string, unknown>, setup({ logged: [planted], repeated: true }), 1],
      ['update_food_entry', { entry_id: ENTRY_ID, calories: 420 }, setup({ entry: planted, previous: planted }), 2],
      ['delete_food_entry', { entry_id: ENTRY_ID }, setup({ deleted: planted }), 2],
      ['delete_food_entry', { entry_id: ENTRY_ID }, setup({ deleted: planted, repeated: true, restorableUntil: '2026-12-25T12:00:00Z' }), 2],
    ] as const;
    for (const [name, args, { handler }, inBody] of replies) {
      const where = `${name}, ${hostile.id}`;
      const listed = await rpc(handler, { method: 'tools/list' });
      assert(!JSON.stringify(listed).includes(HOSTILE_MARK), `${where}: planted text reached tools/list`);
      const res = (await call(handler, args, name)).result;
      assert(!res.isError, `${where}: ${JSON.stringify(res.content)}`);
      const body = res.structuredContent;
      const text: string = res.content[0].text;

      const inReply = marked(body);
      assertEquals(inReply.length, inBody, `${where}: the planted name was not read`);
      for (const [key, value] of inReply) assertEquals([key, value], ['item_name', hostile.text], where);
      assertEquals(body.notice, FOOD_TEXT_NOTICE, where);

      const lines = text.split('\n');
      assertEquals(lines.length, 3, `${where}: a line break in a name made a line of its own: ${text}`);
      assert(!lines[0].includes(HOSTILE_MARK), `${where}: the name sits in the connector's own sentence: ${lines[0]}`);
      assertEquals(lines[1], FOOD_TEXT_NOTICE, where);
      const inText = marked(JSON.parse(lines[2]));
      assertEquals(inText, [['item_name', hostile.text]], where);
    }
  }
});

Deno.test('a food write that shows no name carries no notice, and an undo that holds the old name does', async () => {
  const none = (await call(setup({ nameHeldBack: true }).handler, { entry_id: ENTRY_ID }, 'delete_food_entry')).result;
  assertEquals(none.structuredContent.notice, undefined);
  assert(!none.content[0].text.includes(FOOD_TEXT_NOTICE), none.content[0].text);
  const changed = (await call(setup().handler, { entry_id: ENTRY_ID, calories: 420 }, 'update_food_entry')).result;
  assertEquals(changed.structuredContent.undo.item_name, 'Oats');
  assertEquals(changed.structuredContent.notice, FOOD_TEXT_NOTICE);
});
