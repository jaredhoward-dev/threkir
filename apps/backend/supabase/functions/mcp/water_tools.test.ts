import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler } from './handler.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';
import { TrainingWriteError } from './training_writes.ts';
import { addedText, correctedText, totalSetText, type WaterDeps, waterErrorText } from './water_tools.ts';

const ID = '5f000000-0000-4000-8000-00000000d001';
const TOOLS = ['add_water', 'correct_added_water', 'set_water_total'];
const ADDED = { addition_id: ID, date: '2026-12-23', added_ml: 500, day_total_ml: 1250 };
const DRINK = { request_id: 'drink-0001', amount: 500, unit: 'ml' };
const TOTAL = { runner_agreed: true, date: '2026-12-22', current_ml: null, amount: 64, unit: 'fl_oz' };

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number } = {}) {
  const calls: unknown[][] = [];
  const dep = <R>(name: string, reply: R) => (_token: string, arg: unknown) => {
    calls.push([name, arg]);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(reply);
  };
  const water: WaterDeps = {
    add: dep('add', { ...ADDED, repeated: false }),
    correct: dep('correct', { ...ADDED, added_ml: 0, previous_ml: 500, changed: true, already_taken_off_ml: 0 }),
    setTotal: dep('setTotal', { date: '2026-12-22', previous_ml: null, day_total_ml: 1893, changed: true }),
  };
  const handler = makeMcpHandler(testDeps({
    water,
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, water_write: true, food_log: true, ...o.flags }),
    readConsentPage: () => Promise.resolve(o.page ?? 3),
    reportFailure: () => Promise.resolve(),
  }));
  return { handler, calls };
}

function jwt(payload: Record<string, unknown>): string {
  const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });

// deno-lint-ignore no-explicit-any
async function rpc(handler: ReturnType<typeof makeMcpHandler>, method: string, params?: unknown): Promise<any> {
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
const call = async (handler: ReturnType<typeof makeMcpHandler>, name: string, args: unknown) =>
  (await rpc(handler, 'tools/call', { name, arguments: args })).result;

Deno.test('the water tools need their flag, and setting the total the food log\'s too', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools
      .map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await names({}), TOOLS);
  assertEquals(await names({ food_log: false }), ['add_water', 'correct_added_water']);
  assertEquals(await names({ water_write: false, food_write: true }), []);
});

Deno.test('each tool sends its function the amount and unit as given', async () => {
  const { handler, calls } = setup();
  const fix = { addition_id: ID, amount: 0, unit: 'ml' };
  await call(handler, 'add_water', { ...DRINK, amount: 16.9, unit: 'fl_oz', date: '2026-12-22' });
  await call(handler, 'correct_added_water', fix);
  await call(handler, 'set_water_total', TOTAL);
  assertEquals(calls, [
    ['add', { ...DRINK, amount: 16.9, unit: 'fl_oz', date: '2026-12-22' }],
    ['correct', fix],
    ['setTotal', TOTAL],
  ]);
});

Deno.test('a call missing its unit, id, total or the runner\'s yes writes nothing', async () => {
  const { handler, calls } = setup();
  const bad: Array<[string, Record<string, unknown>]> = [
    ['add_water', { request_id: 'drink-0001', amount: 500 }],
    ['add_water', { amount: 500, unit: 'ml' }],
    ['add_water', { ...DRINK, unit: 'cups' }],
    ['add_water', { ...DRINK, amount: -1 }],
    ['add_water', { ...DRINK, amount: '500' }],
    ['add_water', { ...DRINK, date: 'yesterday' }],
    ['add_water', { ...DRINK, user_id: 'x' }],
    ['correct_added_water', { addition_id: 'nope', amount: 0, unit: 'ml' }],
    ['set_water_total', { ...TOTAL, runner_agreed: false }],
    ['set_water_total', { ...TOTAL, current_ml: undefined }],
  ];
  for (const [name, args] of bad) assert((await call(handler, name, args)).isError, `${name} ${JSON.stringify(args)}`);
  assertEquals(calls, []);
});

Deno.test('an app approved on an older page is refused before the database is asked', async () => {
  const { handler, calls } = setup({ page: 2 });
  assert((await call(handler, 'add_water', DRINK)).isError);
  assertEquals(calls, []);
});

Deno.test('the reply says what was done, the new total, and how to take it back', () => {
  assertStringIncludes(addedText({ ...ADDED, repeated: false }), 'Added 500 ml to 2026-12-23. Threkir has 1250 ml');
  assertStringIncludes(addedText({ ...ADDED, repeated: false }), ID);
  assertStringIncludes(addedText({ ...ADDED, repeated: true }), 'nothing was added again');
  assertStringIncludes(addedText({ ...ADDED, day_total_ml: null, repeated: false }), 'You cannot see the total');
  const fixed = { ...ADDED, previous_ml: 750, changed: true, already_taken_off_ml: 0 };
  assertStringIncludes(correctedText(fixed), 'from 750 ml to 500 ml');
  assertStringIncludes(correctedText({ ...fixed, added_ml: 0, already_taken_off_ml: 250 }), 'already taken 250 ml of it off');
  assertStringIncludes(correctedText({ ...fixed, previous_ml: 500, changed: false }), 'nothing was changed');
  const set = { date: '2026-12-22', previous_ml: 750, day_total_ml: 1000, changed: true };
  assertStringIncludes(totalSetText(set), 'is now 1000 ml; it was 750 ml');
  assertStringIncludes(totalSetText({ ...set, previous_ml: null }), 'nothing was logged before');
  assertStringIncludes(totalSetText({ ...set, changed: false }), 'nothing was changed');
});

Deno.test('a refusal reaches the runner in the function\'s words, and a fault is not dressed up as one', async () => {
  for (const code of ['MCPV1', 'MCPN1', 'MCPF1', 'MCPL1']) {
    assertStringIncludes(waterErrorText(new TrainingWriteError(code, 'Why not.')) ?? '', 'Why not.');
  }
  assertEquals(waterErrorText(new Error('57014')), null);
  const { handler } = setup({ fail: new TrainingWriteError('MCPL1', 'Connected apps can add at most 10 litres to one day.') });
  const res = await call(handler, 'add_water', DRINK);
  assert(res.isError);
  assertStringIncludes(res.content[0].text, '10 litres');
});
