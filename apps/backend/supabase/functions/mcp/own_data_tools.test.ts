import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { ChatQuestionDeps } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { makeMcpHandler } from './handler.ts';
import { GymWriteError } from './gym_tools.ts';
import {
  type AskedChange,
  askedText,
  OWN_CHANGES_WAITING,
  OWN_DELETES_A_DAY,
  OWN_EDITS_A_DAY,
  type OwnDataDeps,
  ownDataErrorText,
} from './own_data_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const WORKOUT_ID = '6c000000-0000-4000-8000-00000000011a';
const MEAL_ID = '7c000000-0000-4000-8000-000000000101';
const TOOLS = ['list_waiting_changes', 'request_gym_workout_delete', 'request_gym_workout_edit', 'request_saved_meal_delete', 'request_saved_meal_edit', 'request_water_total'];
const EDIT = { request_id: 'req-own-0001', workout_id: WORKOUT_ID, title: 'Leg day', notes: null };
const DELETE = { request_id: 'req-own-0002', workout_id: WORKOUT_ID };
const WATER = { request_id: 'req-own-0003', date: '2026-12-22', amount: 64, unit: 'fl_oz' };
const MEAL = { request_id: 'req-own-0004', saved_meal_id: MEAL_ID, meal_slot: null, foods: [{ food_id: MEAL_ID, calories: 210 }, { item_name: 'Milk' }] };
const MEAL_DELETE = { request_id: 'req-own-0005', saved_meal_id: MEAL_ID };
const REQUESTS = [
  ['request_gym_workout_edit', EDIT],
  ['request_gym_workout_delete', DELETE],
  ['request_water_total', WATER],
  ['request_saved_meal_edit', MEAL],
  ['request_saved_meal_delete', MEAL_DELETE],
] as const;
const ASKED: AskedChange = {
  change_id: '6c000000-0000-4000-8000-0000000000f1',
  kind: 'gym_workout',
  workout_id: WORKOUT_ID,
  started_at: '2026-12-18T23:00:00+00:00',
  action: 'edit',
  fields: ['notes', 'title'],
  status: 'waiting',
  expires_at: '2026-12-24T10:00:00+00:00',
  repeated: false,
};

const SHOWN = 'QX9-CURRENT-TEXT';
const ROW = {
  item_kind: 'gym_workout',
  action: 'edit',
  item_name: `Porridge with ${SHOWN} honey`,
  item_date: '2026-12-20T12:30:00+00:00',
  before: { calories: 380 },
  after: { calories: 420 },
  time_zone: 'America/New_York',
};
const rowFor = (tool: string) => ({
  ...ROW,
  item_kind: tool.startsWith('request_saved_meal') ? 'saved_meal' : tool === 'request_water_total' ? 'water_day' : 'gym_workout',
});
const FORM = { elicitation: { form: {} } };
const YES = { action: 'accept', content: {} };
const NO = { action: 'decline' };

function setup(
  o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number; status?: AskedChange['status']; question?: { row: unknown } } = {},
) {
  const asked: AskedChange = o.status ? { ...ASKED, status: o.status, repeated: true } : ASKED;
  const calls: unknown[][] = [];
  let answered: AskedChange['status'] = 'waiting';
  const chatQuestion: ChatQuestionDeps = {
    changeQuestion: (_t, id) => {
      calls.push(['question', id]);
      return Promise.resolve(o.question?.row);
    },
    answerChange: (_t, id, approve) => {
      calls.push(['answer', id, approve]);
      answered = approve ? 'applied' : 'refused';
      return Promise.resolve({ result: answered });
    },
    changeStatus: (_t, id) => {
      calls.push(['status', id]);
      return Promise.resolve({ status: answered });
    },
  };
  const dep = <R>(name: string, reply: R) => (_token: string, ...args: unknown[]) => {
    calls.push([name, ...args]);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(reply);
  };
  const { repeated: _, ...waiting } = asked;
  const { workout_id: _w, started_at: _s, ...other } = asked;
  const ownData: OwnDataDeps = {
    requestWorkoutEdit: dep('edit', asked),
    requestWorkoutDelete: dep('delete', { ...asked, action: 'delete' as const, fields: null }),
    requestWaterTotal: dep('water', { ...other, kind: 'water_day' as const, date: '2026-12-22', fields: ['water_ml'] }),
    requestSavedMealEdit: dep('meal', { ...other, kind: 'saved_meal' as const, saved_meal_id: MEAL_ID, fields: ['foods', 'meal_slot'] }),
    requestSavedMealDelete: dep('meal-delete', { ...other, kind: 'saved_meal' as const, saved_meal_id: MEAL_ID, action: 'delete' as const, fields: null }),
    waitingChanges: dep('list', [waiting]),
  };
  const handler = makeMcpHandler(testDeps({
    ownData,
    ...(o.question && { chatQuestion, questionStateKey: 'k'.repeat(32) }),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, own_data_write: true, water_write: true, food_log: true, saved_meals: true, ...o.flags }),
    readConsentPage: () => Promise.resolve(o.page ?? 3),
    reportFailure: () => Promise.resolve(),
  }));
  return { handler, calls };
}

const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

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
  return JSON.parse(data ? data.slice(6) : text).result;
}
const call = (handler: ReturnType<typeof makeMcpHandler>, name: string, args: unknown) => rpc(handler, 'tools/call', { name, arguments: args });

/// A call from a client that can show a form, on the protocol that carries one.
async function formCall(
  handler: ReturnType<typeof makeMcpHandler>,
  name: string,
  args: unknown,
  o: { requestState?: unknown; answer?: unknown } = {},
  // deno-lint-ignore no-explicit-any
): Promise<{ raw: string; result: any }> {
  const res = await handler(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        Authorization: `Bearer ${TOKEN}`,
        'MCP-Protocol-Version': '2026-07-28',
        'Mcp-Method': 'tools/call',
        'Mcp-Name': name,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: {
          name,
          arguments: args,
          ...(o.answer !== undefined && { inputResponses: { threkir_question: o.answer } }),
          ...(o.requestState !== undefined && { requestState: o.requestState }),
          _meta: {
            'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientInfo': { name: 'fake-claude', version: '1' },
            'io.modelcontextprotocol/clientCapabilities': FORM,
          },
        },
      }),
    }),
  );
  const raw = await res.text();
  const data = raw.split('\n').find((l) => l.startsWith('data: '));
  return { raw, result: JSON.parse(data ? data.slice(6) : raw).result };
}

Deno.test('the requests are served only on their own flag, and one about water or a saved meal only where the app can see it', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).tools
      .map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await names({}), TOOLS);
  const without = (name: string) => TOOLS.filter((t) => t !== name);
  assertEquals(await names({ food_log: false }), without('request_water_total'));
  assertEquals(await names({ water_write: false }), without('request_water_total'));
  assertEquals(await names({ saved_meals: false }), TOOLS.filter((t) => !t.startsWith('request_saved_meal_')));
  assertEquals(await names({ own_data_write: false, gym_log_write: true, gym_write: true }), []);
});

Deno.test('a request passes on what was sent, a cleared field as null, and nothing that says the runner agreed', async () => {
  const { handler, calls } = setup();
  for (const [name, args] of REQUESTS) await call(handler, name, args);
  assertEquals(calls, [['edit', EDIT], ['delete', WORKOUT_ID, 'req-own-0002'], ['water', WATER], ['meal', MEAL], ['meal-delete', MEAL_ID, 'req-own-0005']]);
  for (const field of ['confirmed', 'approved', 'runner_agreed', 'is_public', 'user_id', 'source', 'metadata', 'routine_id']) {
    for (const [name, args] of REQUESTS) {
      const res = await call(handler, name, { ...args, [field]: true });
      assertEquals(res.isError, true, `${name} ${field}`);
      assertStringIncludes(res.content[0].text, field);
    }
  }
  assertEquals(calls.length, 5);
});

Deno.test('a request without its id, or for nothing it can name, never reaches the database', async () => {
  const { handler, calls } = setup();
  for (const [name, args] of [
    ['request_gym_workout_edit', { workout_id: WORKOUT_ID, title: 'x' }],
    ['request_gym_workout_edit', { ...EDIT, workout_id: 'latest' }],
    ['request_gym_workout_edit', { ...EDIT, started_at: '2026-12-18T18:00:00' }],
    ['request_gym_workout_edit', { ...EDIT, started_at: '2026-13-45T18:00:00Z' }],
    ['request_gym_workout_delete', { workout_id: WORKOUT_ID }],
    ['request_water_total', { ...WATER, unit: 'cups' }],
    ['request_water_total', { ...WATER, date: 'yesterday' }],
    ['request_water_total', { ...WATER, current_ml: 750 }],
    ['request_saved_meal_edit', { ...MEAL, saved_meal_id: 'oats' }],
    ['request_saved_meal_edit', { ...MEAL, foods: [] }],
    ['request_saved_meal_edit', { ...MEAL, foods: [{ item_name: 'Milk', per_serving: 1 }] }],
    ['request_saved_meal_delete', { saved_meal_id: MEAL_ID }],
    ['request_saved_meal_delete', { ...MEAL_DELETE, saved_meal_id: 'oats' }],
    ['request_saved_meal_delete', { ...MEAL_DELETE, name: 'Oats' }],
  ] as const) {
    assertEquals((await call(handler, name, args)).isError, true, JSON.stringify(args));
  }
  assertEquals(calls, []);
});

Deno.test('every reply to a request says nothing has changed and where the runner answers', async () => {
  const { handler } = setup();
  for (const [name, args] of REQUESTS) {
    const res = await call(handler, name, args);
    assertStringIncludes(res.content[0].text, 'Nothing has changed yet.');
    assertStringIncludes(res.content[0].text, 'in Threkir, under Waiting for you');
    assertStringIncludes(res.content[0].text, 'A yes in this chat does not do it.');
    assertEquals(res.structuredContent.status, 'waiting');
  }
});

Deno.test('a repeat says how the first request ended, and only an approved one as done', () => {
  assertStringIncludes(askedText({ ...ASKED, status: 'applied' }), 'it is done');
  for (const status of ['expired', 'refused', 'stale'] as const) {
    assertStringIncludes(askedText({ ...ASKED, status }), 'Nothing was changed', status);
    assertStringIncludes(askedText({ ...ASKED, kind: 'water_day', status }), 'Nothing was changed', status);
  }
  assertStringIncludes(askedText({ ...ASKED, status: 'refused' }), 'Do not ask again');
  assertStringIncludes(askedText({ ...ASKED, status: 'stale' }), 'or another one at that time, had changed');
  assertStringIncludes(askedText({ ...ASKED, kind: 'recipe', status: 'stale' }), 'the recipe had changed');
  assertStringIncludes(askedText({ ...ASKED, kind: 'saved_meal', action: 'delete', fields: null, status: 'stale' }), 'the saved meal had changed');
  assertStringIncludes(askedText({ ...ASKED, status: 'undone' }), 'undid it');
});

Deno.test('a request the runner refused, left unanswered or changed under comes back as nothing changed, never as waiting or done', async () => {
  for (const status of ['expired', 'refused', 'stale'] as const) {
    const { handler } = setup({ status });
    for (const [name, args] of REQUESTS) {
      const res = await call(handler, name, args);
      const label = `${name} ${status}`;
      const text = res.content[0].text;
      assert(!res.isError, label);
      assert(text.startsWith('Nothing was changed: '), `${label}: ${text}`);
      assert(!text.includes('is done') && !text.includes('Nothing has changed yet'), `${label}: ${text}`);
      assertEquals([res.structuredContent.status, res.structuredContent.repeated], [status, true], label);
    }
  }
});

Deno.test('the list shows what is waiting, and never says it was done', async () => {
  const res = await call(setup().handler, 'list_waiting_changes', {});
  assertEquals(res.structuredContent.waiting.map((w: { fields: string[] }) => w.fields), [['notes', 'title']]);
  assertStringIncludes(res.content[0].text, 'Nothing in them has been changed yet.');
});

Deno.test('an app approved before page 3 is refused before the database', async () => {
  const { handler, calls } = setup({ page: 2 });
  assertEquals((await call(handler, 'request_gym_workout_edit', EDIT)).isError, true);
  assertEquals((await call(handler, 'list_waiting_changes', {})).isError, true);
  assertEquals(calls, []);
});

Deno.test('a refusal reaches the runner in words; an infrastructure failure does not', async () => {
  const res = await call(
    setup({ fail: new GymWriteError('MCPL1', 'The runner already has 5 changes waiting.') }).handler,
    'request_gym_workout_delete',
    DELETE,
  );
  assertEquals([res.isError, res.content[0].text], [true, 'Nothing was changed and nothing was asked: The runner already has 5 changes waiting.']);
  assertEquals(ownDataErrorText(new Error('42501')), null);
});

Deno.test('every request is labelled as able to change or delete once the runner approves, and the limits are the database function\'s', async () => {
  const tools = (await rpc(setup().handler, 'tools/list')).tools as Array<{ name: string; description: string; annotations: unknown }>;
  for (const name of TOOLS.slice(1)) {
    const tool = tools.find((t) => t.name === name)!;
    assertEquals(tool.annotations, { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false }, name);
    assertStringIncludes(tool.description, ANSWERED_BY_THE_RUNNER);
    assertStringIncludes(tool.description, 'in Threkir, under Waiting for you');
    assertStringIncludes(tool.description, 'Threkir may also put its own question to the runner in this chat');
    assertStringIncludes(tool.description, "A yes the runner types to you does not count, and you cannot answer Threkir's question for them.");
    assertStringIncludes(tool.description, 'say it is done only when the reply says it is');
    assertStringIncludes(tool.description, `At most ${OWN_CHANGES_WAITING} requests can wait at a time.`);
    for (const untrue of ['This only asks', 'Nothing changes when you call it', 'never say it is done']) {
      assert(!tool.description.includes(untrue), `${name}: "${untrue}" is false once the runner can answer in the chat`);
    }
  }
  const sql = await Deno.readTextFile(new URL('../../migrations/20280430100000_change_requests.sql', import.meta.url));
  assertStringIncludes(sql, `c_edits_a_day constant integer := ${OWN_EDITS_A_DAY};`);
  assertStringIncludes(sql, `c_deletes_a_day constant integer := ${OWN_DELETES_A_DAY};`);
  assertStringIncludes(sql, `c_max_waiting constant integer := ${OWN_CHANGES_WAITING};`);
  assert(/interval '24 hours'/.test(sql));
});

Deno.test('asking to delete a saved meal says it goes to Recently deleted, never that it is gone, and its function is asked for the id alone', async () => {
  const tools = (await rpc(setup().handler, 'tools/list')).tools as Array<{ name: string; description: string; inputSchema: { properties: object } }>;
  const tool = tools.find((t) => t.name === 'request_saved_meal_delete')!;
  assertStringIncludes(tool.description, 'goes to Recently deleted, where the runner can restore it for 28 days');
  assertStringIncludes(tool.description, `at most ${OWN_DELETES_A_DAY} deletes a day`);
  assertEquals(Object.keys(tool.inputSchema.properties).sort(), ['request_id', 'saved_meal_id']);
  const res = await call(setup().handler, 'request_saved_meal_delete', MEAL_DELETE);
  assertStringIncludes(res.content[0].text, 'Threkir is asking the runner about this delete');
  assertEquals([res.structuredContent.kind, res.structuredContent.action, res.structuredContent.fields], ['saved_meal', 'delete', null]);
  const sql = await Deno.readTextFile(new URL('../../migrations/20280728100000_request_saved_meal_delete.sql', import.meta.url));
  assertStringIncludes(sql, 'public.mcp_request_saved_meal_delete(p_saved_meal_id uuid, p_request_id text)');
  assertStringIncludes(sql, 'private.recently_deleted_enabled()');
});

Deno.test('with no question wired, or none the database will show, a client that can show a form gets the waiting request as before', async () => {
  for (const [name, args] of REQUESTS) {
    const before = await call(setup().handler, name, args);
    for (const question of [undefined, { row: null }]) {
      const { handler, calls } = setup({ question });
      const { result } = await formCall(handler, name, args);
      assertEquals(result.content, before.content, name);
      assertEquals(result.structuredContent, before.structuredContent, name);
      assertEquals(calls.length, question ? 2 : 1, name);
      assertEquals(calls.slice(1), question ? [['question', ASKED.change_id]] : [], name);
    }
  }
});

Deno.test('a waiting request is stored first and then asked in the chat; yes applies it, no refuses it, and no answer leaves it waiting', async () => {
  for (const [name, args] of REQUESTS) {
    const stored = (await call(setup().handler, name, args)).structuredContent as AskedChange;
    for (const [answer, status, says] of [
      [YES, 'applied', 'it is done'],
      [NO, 'refused', 'Nothing was changed: the runner refused'],
      [{ action: 'cancel' }, 'waiting', 'Nothing has changed yet.'],
      [undefined, 'waiting', 'Nothing has changed yet.'],
    ] as const) {
      const label = `${name} ${JSON.stringify(answer)}`;
      const { handler, calls } = setup({ question: { row: rowFor(name) } });
      const first = await formCall(handler, name, args);
      assertEquals(first.result.resultType, 'input_required', label);
      assertEquals(Object.keys(first.result.inputRequests), ['threkir_question'], label);
      assertStringIncludes(first.result.inputRequests.threkir_question.params.message, 'Threkir is asking you, not the assistant.');
      assertEquals(calls.length, 2, label);
      assertEquals(calls[1], ['question', ASKED.change_id], label);

      const second = await formCall(handler, name, args, { requestState: first.result.requestState, answer });
      assertEquals(calls.slice(2), status === 'waiting' ? [['status', ASKED.change_id]] : [['answer', ASKED.change_id, status === 'applied'], ['status', ASKED.change_id]], label);
      assert(!second.result.isError, label);
      const expected = { ...stored, status, repeated: true };
      assertEquals(second.result.structuredContent, expected, label);
      assertEquals(second.result.content, [{ type: 'text', text: askedText(expected) }], label);
      assertStringIncludes(second.result.content[0].text, says, label);
      assert(!second.raw.includes(SHOWN) && !second.raw.includes('380'), `${label}: what the question showed is in a reply`);
    }
  }
});

Deno.test('a refusal from the database asks no question, even of a client that can show one', async () => {
  for (const [name, args] of REQUESTS) {
    const { handler, calls } = setup({ question: { row: rowFor(name) }, fail: new GymWriteError('MCPL1', 'The runner already has 5 changes waiting.') });
    const { result } = await formCall(handler, name, args);
    assertEquals([result.isError, result.content[0].text], [true, 'Nothing was changed and nothing was asked: The runner already has 5 changes waiting.'], name);
    assertEquals(calls.length, 1, name);
  }
});

Deno.test('a request already answered, or a repeat, is not asked again in the chat', async () => {
  for (const [name, args] of REQUESTS) {
    const { handler, calls } = setup({ question: { row: rowFor(name) }, status: 'stale' });
    const { result } = await formCall(handler, name, args);
    assert(result.content[0].text.startsWith('Nothing was changed: '), name);
    assertEquals(calls.length, 1, name);
  }
});
