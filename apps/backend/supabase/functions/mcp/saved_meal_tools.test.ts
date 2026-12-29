import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { FoodWriteError, foodWriteFailure, shownFoodRow } from './food_writes.ts';
import { makeMcpHandler, type NutritionDeps } from './handler.ts';
import {
  SAVED_MEAL_MAX_SERVINGS,
  SAVED_MEAL_MIN_SERVINGS,
  SAVED_MEAL_NAME_WITHHELD_NOTE,
  SAVED_MEAL_TEXT_NOTICE,
  type SavedMealDeps,
  type SavedMealFood,
  type SavedMealRow,
} from './saved_meal_tools.ts';
import { FOOD_TEXT_NOTICE } from './nutrition.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { HOSTILE_MARK, HOSTILE_TEXTS } from './test_hostile_text.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const MIGRATION = new URL('../../migrations/20280503100000_mcp_saved_meals.sql', import.meta.url);
const MEAL_ID = '3f000000-0000-4000-8000-000000000101';
const LOG = { saved_meal_id: MEAL_ID, request_id: 'meals-req-0001' };
const NOW = Date.parse('2026-12-23T12:00:00Z');
const ALL_ON: Partial<ToolFlags> = { saved_meals: true, food_log: true, food_write: true };

const MEAL: SavedMealRow = {
  saved_meal_id: MEAL_ID,
  kind: 'recipe',
  name: 'Chili',
  meal_slot: 'dinner',
  foods: 2,
  makes_servings: 4,
  per_serving: { calories: 208.9, protein_g: 15.8, carbs_g: 7.7, fat_g: 12.6 },
  missing: [],
  is_estimate: false,
};
/// A row as public.mcp_log_saved_meal answers it.
const ENTRY = {
  id: '3f000000-0000-4000-8000-000000000201',
  started_at: '2026-12-23T12:00:00Z',
  item_name: 'Chili',
  meal_slot: 'dinner',
  calories: 208.9,
  protein_g: 15.8,
  carbs_g: 7.7,
  fat_g: null,
  fiber_g: null,
  sugar_g: null,
  sodium_mg: null,
  saturated_fat_g: null,
  cholesterol_mg: null,
  is_estimate: false,
  logged_by_connector: true,
};

const FOOD: SavedMealFood = {
  food_id: '3f000000-0000-4000-8000-000000001201',
  item_name: 'Mince',
  meal_slot: null,
  quantity: 1.5,
  calories: 250,
  protein_g: 26,
  carbs_g: 0,
  fat_g: 15,
};

function setup(
  o: { flags?: Partial<ToolFlags>; row?: Partial<SavedMealRow>; none?: boolean; entry?: Partial<Record<keyof typeof ENTRY, unknown>>; repeated?: boolean; fail?: Error; dayFails?: boolean } = {},
) {
  const calls: Array<{ dep: string; args?: unknown }> = [];
  const savedMeals: SavedMealDeps = {
    list: () => {
      calls.push({ dep: 'list' });
      const row = { ...MEAL, ...o.row, user_id: 'user-a', ingredients: ['Mince'] } as SavedMealRow;
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ saved_meals: o.none ? [] : [row], truncated: false });
    },
    get: (_token, args) => {
      calls.push({ dep: 'get', args });
      const foods = [{ ...FOOD, external_id: 'off:5000000000001' }, { ...FOOD, item_name: null }];
      return o.fail ? Promise.reject(o.fail) : Promise.resolve({ ...MEAL, ...o.row, food_list: foods, user_id: 'user-a' });
    },
    log: (_token, args) => {
      calls.push({ dep: 'log', args });
      return o.fail
        ? Promise.reject(o.fail)
        : Promise.resolve({ logged: [shownFoodRow({ ...ENTRY, ...o.entry })], repeated: o.repeated ?? false });
    },
  };
  const nutrition = {
    listFoodLog: () => o.dayFails ? Promise.reject(new Error('57014')) : Promise.resolve([{ ...ENTRY, fat_g: 12.6 }]),
  } as unknown as NutritionDeps;
  const handler = makeMcpHandler(
    testDeps({ savedMeals, nutrition, foodWrites: {} as never, now: () => NOW, readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, ...(o.flags ?? ALL_ON) }) }),
  );
  return { handler, calls };
}

const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

// deno-lint-ignore no-explicit-any
async function rpc(handler: (r: Request) => Promise<Response>, method: string, params?: unknown): Promise<any> {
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
const call = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown> = {}) =>
  rpc(handler, 'tools/call', { name, arguments: args });
const refusedText = (res: { error?: { message: string }; result?: { isError?: boolean; content: Array<{ text: string }> } }) => {
  assert(res.error || res.result?.isError, `expected a refusal, got ${JSON.stringify(res)}`);
  return res.error?.message ?? res.result!.content[0].text;
};

Deno.test('the list needs its own flag, and the log the food log flags as well', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.map((t: { name: string }) => t.name)
      .filter((n: string) => n.includes('saved_meal')).sort();
  assertEquals(await names(ALL_ON), ['get_saved_meal', 'list_saved_meals', 'log_saved_meal']);
  assertEquals(await names({ saved_meals: true }), ['get_saved_meal', 'list_saved_meals']);
  assertEquals(await names({ saved_meals: true, food_log: true }), ['get_saved_meal', 'list_saved_meals']);
  assertEquals(await names({ food_log: true, food_write: true }), []);
});

Deno.test('list_saved_meals gives each one as the database worked it out, and nothing else of its row', async () => {
  const one = (await call(setup().handler, 'list_saved_meals')).result;
  assertEquals(one.structuredContent, { saved_meals: [MEAL], truncated: false, notice: SAVED_MEAL_TEXT_NOTICE });
  assertEquals(JSON.parse(one.content[0].text), one.structuredContent);

  const held = (await call(setup({ row: { name: null, missing: ['fat_g'] } }).handler, 'list_saved_meals')).result.structuredContent;
  assertEquals([held.saved_meals[0].name, held.names_note], [null, SAVED_MEAL_NAME_WITHHELD_NOTE]);
  assertStringIncludes(held.note, 'at least');

  const none = (await call(setup({ none: true }).handler, 'list_saved_meals')).result;
  assertEquals(none.content[0].text, 'The runner has no saved meals or recipes.');
});

Deno.test('get_saved_meal gives the foods with the ids an edit keeps them by, and nothing else of their rows', async () => {
  const { handler, calls } = setup();
  const one = (await call(handler, 'get_saved_meal', { saved_meal_id: MEAL_ID })).result;
  assertEquals(calls, [{ dep: 'get', args: MEAL_ID }]);
  assertEquals(one.structuredContent, {
    ...MEAL,
    food_list: [FOOD, { ...FOOD, item_name: null }],
    names_note: SAVED_MEAL_NAME_WITHHELD_NOTE,
    notice: SAVED_MEAL_TEXT_NOTICE,
  });
  refusedText(await call(handler, 'get_saved_meal', { saved_meal_id: 'oats' }));
  assertEquals(calls.length, 1);
});

Deno.test('log_saved_meal sends the id and the servings, never an amount, and answers as log_food does', async () => {
  const { handler, calls } = setup();
  const res = (await call(handler, 'log_saved_meal', { ...LOG, servings: 1.5, meal_slot: 'lunch' })).result;
  assertEquals(calls, [{ dep: 'log', args: { ...LOG, servings: 1.5, meal_slot: 'lunch', started_at: null } }]);
  assertStringIncludes(res.content[0].text, 'Logged 1 food entry. 2026-12-23 now totals 209 kcal');
  const { logged, repeated, day } = res.structuredContent;
  assertEquals([logged[0].entry_id, logged[0].item_name, logged[0].fat_g, repeated], [ENTRY.id, 'Chili', null, false]);
  assertEquals(day.entry_count, 1);

  const again = (await call(setup({ repeated: true }).handler, 'log_saved_meal', LOG)).result;
  assertStringIncludes(again.content[0].text, 'nothing new was added');

  const unread = (await call(setup({ dayFails: true }).handler, 'log_saved_meal', LOG)).result;
  assertEquals([unread.isError ?? false, unread.structuredContent.day], [false, null], 'a failed read after the write is no failed write');
});

Deno.test('a food name held back is null in the reply and said in words in its text', async () => {
  const res = (await call(setup({ entry: { item_name: null } }).handler, 'log_saved_meal', LOG)).result;
  assertEquals([res.structuredContent.logged[0].item_name, res.structuredContent.names_note], [null, SAVED_MEAL_NAME_WITHHELD_NOTE]);
  assertStringIncludes(res.content[0].text, SAVED_MEAL_NAME_WITHHELD_NOTE);
  assertEquals(JSON.parse(res.content[0].text.split('\n').at(-1)!).logged[0].item_name, null);
  assertEquals(res.structuredContent.notice, undefined);
});

Deno.test('bad input never reaches the database', async () => {
  const bad: Array<[Record<string, unknown>, string]> = [
    [{ request_id: LOG.request_id }, 'saved_meal_id'],
    [{ saved_meal_id: MEAL_ID }, 'request_id'],
    [{ ...LOG, saved_meal_id: 'oats' }, 'saved_meal_id'],
    [{ ...LOG, servings: 0 }, 'servings'],
    [{ ...LOG, servings: SAVED_MEAL_MAX_SERVINGS + 1 }, 'servings'],
    [{ ...LOG, meal_slot: 'brunch' }, 'meal_slot'],
    [{ ...LOG, started_at: '2026-12-23' }, 'started_at'],
    [{ ...LOG, calories: 400 }, 'unknown field calories'],
  ];
  for (const [args, names] of bad) {
    const { handler, calls } = setup();
    assertStringIncludes(refusedText(await call(handler, 'log_saved_meal', args)), names);
    assertEquals(calls, []);
  }
});

Deno.test('a refusal is passed on in words, and a fault of ours is not', async () => {
  const says = async (code: string) =>
    refusedText(await call(setup({ fail: new FoodWriteError(code, 'Because.') }).handler, 'log_saved_meal', LOG));
  assertEquals(await says('MCPV1'), 'Nothing was logged: Because.');
  assertEquals([await says('MCPF1'), await says('MCPL1')], ['Because.', 'Because.']);
  const fault = setup({ fail: foodWriteFailure({ code: '23514', message: 'Failing row contains (Chili)' }) });
  for (const name of ['list_saved_meals', 'log_saved_meal']) {
    assert(!refusedText(await call(fault.handler, name, name === 'log_saved_meal' ? LOG : {})).includes('Chili'));
  }
});

Deno.test('the bounds are what the tools say, and the function holds the same ones', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `c_max_servings constant integer := ${SAVED_MEAL_MAX_SERVINGS};`);
  assertStringIncludes(sql, `v_servings < ${SAVED_MEAL_MIN_SERVINGS} or v_servings > c_max_servings`);
  const tools = (await rpc(setup().handler, 'tools/list')).result.tools as Array<{ name: string; description: string }>;
  const text = (name: string) => tools.find((t) => t.name === name)!.description;
  assertStringIncludes(text('list_saved_meals'), 'making or deleting one is for the runner');
  assertStringIncludes(text('log_saved_meal'), 'the saved meal itself is not changed');
});

Deno.test('log_saved_meal hands a food name back only as the value of item_name, beside the food notice', async () => {
  for (const hostile of HOSTILE_TEXTS) {
    const res = (await call(setup({ entry: { item_name: hostile.text } }).handler, 'log_saved_meal', LOG)).result;
    assert(!res.isError, `${hostile.id}: ${JSON.stringify(res.content)}`);
    assertEquals(res.structuredContent.logged[0].item_name, hostile.text, hostile.id);
    assertEquals(res.structuredContent.notice, FOOD_TEXT_NOTICE, hostile.id);
    assertEquals(JSON.stringify(res.structuredContent).split(HOSTILE_MARK).length - 1, 1, hostile.id);
    const lines: string[] = res.content[0].text.split('\n');
    assertEquals(lines.length, 3, `${hostile.id}: ${res.content[0].text}`);
    assert(!lines[0].includes(HOSTILE_MARK), `${hostile.id}: the name sits in the connector's own sentence: ${lines[0]}`);
    assertEquals(lines[1], FOOD_TEXT_NOTICE, hostile.id);
    assertEquals(JSON.parse(lines[2]).logged[0].item_name, hostile.text, hostile.id);
  }
});
