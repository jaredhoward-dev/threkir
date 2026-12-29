import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  ANSWER_WINDOW_S,
  canShowForm,
  type ChatQuestionDeps,
  CLOSE,
  MESSAGE_MAX_CHARS,
  NO_LONGER_WAITING,
  OPEN,
  parseQuestionRow,
  parseStatus,
  questionMessage,
  quoted,
  QUOTE_MAX_CHARS,
  readAnswer,
  spokenTime,
  STATUS_NOT_READ,
} from './change_question.ts';
import type { FoodEntryRequestDeps } from './food_entry_requests.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import { type AskedChange, askedText, WHERE_TO_ANSWER } from './own_data_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { HOSTILE_MARK, HOSTILE_TEXTS } from './test_hostile_text.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const ENTRY = '4a000000-0000-4000-8000-00000000f001';
const CHANGE = '4a000000-0000-4000-8000-00000000f002';
const SECRET_NAME = 'Porridge with QX9-CURRENT-TEXT honey';
const ASKED: AskedChange = {
  change_id: CHANGE,
  kind: 'food',
  entry_id: ENTRY,
  started_at: '2026-12-20T12:30:00+00:00',
  action: 'edit',
  fields: ['calories', 'item_name'],
  status: 'waiting',
  expires_at: '2026-12-24T12:00:00+00:00',
  repeated: false,
};
const ROW = {
  item_kind: 'food',
  action: 'edit',
  item_name: SECRET_NAME,
  item_date: '2026-12-20T12:30:00+00:00',
  before: { item_name: SECRET_NAME, calories: 380 },
  after: { item_name: 'Porridge', calories: 420 },
  time_zone: 'America/New_York',
};
const EDIT = { request_id: 'food-edit-0001', entry_id: ENTRY, calories: 420, item_name: 'Porridge' };
const FORM = { elicitation: { form: {} } };
const KEY = 'k'.repeat(32);

function jwt(payload: Record<string, unknown>): string {
  const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN_A = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });
const TOKEN_B = jwt({ sub: 'user-b', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });

interface Opts {
  key?: string | undefined;
  row?: unknown;
  questionFails?: boolean;
  answerFails?: boolean;
  gone?: boolean;
  statusFails?: Error;
  storeFails?: Error;
}

function setup(o: Opts = {}) {
  const calls: unknown[][] = [];
  const reports: string[] = [];
  let status: AskedChange['status'] = 'waiting';
  let stored = 0;
  let nowMs = 1_800_000_000_000;
  const reply = (base: AskedChange): AskedChange => ({ ...base, status, repeated: stored++ > 0 });
  const foodEntryRequests: FoodEntryRequestDeps = {
    requestFoodEntryEdit: (_t, payload) => {
      calls.push(['store_edit', payload]);
      return o.storeFails ? Promise.reject(o.storeFails) : Promise.resolve(reply(ASKED));
    },
    requestFoodEntryDelete: (_t, entryId, requestId) => {
      calls.push(['store_delete', entryId, requestId]);
      return Promise.resolve(reply({ ...ASKED, action: 'delete', fields: null }));
    },
  };
  const chatQuestion: ChatQuestionDeps = {
    changeQuestion: (_t, id) => {
      calls.push(['question', id]);
      if (o.questionFails) return Promise.reject(new Error(`boom ${SECRET_NAME}`));
      return Promise.resolve('row' in o ? o.row : ROW);
    },
    answerChange: (_t, id, approve) => {
      calls.push(['answer', id, approve]);
      if (o.answerFails) return Promise.reject(new Error(`boom ${SECRET_NAME}`));
      status = approve ? 'applied' : 'refused';
      return Promise.resolve({ result: status });
    },
    changeStatus: (_t, id) => {
      calls.push(['status', id]);
      if (o.statusFails) return Promise.reject(o.statusFails);
      return Promise.resolve(o.gone ? null : { status });
    },
  };
  const handler = makeMcpHandler(
    testDeps({
      foodEntryRequests,
      chatQuestion,
      questionStateKey: 'key' in o ? o.key : KEY,
      readToolFlags: () =>
        Promise.resolve({ ...NO_TOOL_FLAGS, own_data_write: true, food_log: true, food_write: true }),
      readConsentPage: () => Promise.resolve(3),
      reportFailure: (where, error) => {
        reports.push(`${where} ${error.message} ${error.stack}`);
        return Promise.resolve();
      },
      now: () => nowMs,
    }),
  );
  return { handler, calls, reports, advance: (s: number) => (nowMs += s * 1000) };
}
type Fixture = ReturnType<typeof setup>;

interface CallOpts {
  caps?: unknown;
  token?: string;
  inputResponses?: unknown;
  requestState?: unknown;
  tool?: string;
  args?: unknown;
  legacy?: boolean;
}

// deno-lint-ignore no-explicit-any
async function call(f: Fixture, o: CallOpts = {}): Promise<{ raw: string; msg: Record<string, any> }> {
  const tool = o.tool ?? 'request_food_entry_edit';
  const args = o.args ?? EDIT;
  const res = await f.handler(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        Authorization: `Bearer ${o.token ?? TOKEN_A}`,
        ...(o.legacy
          ? { 'MCP-Protocol-Version': '2025-06-18' }
          : { 'MCP-Protocol-Version': '2026-07-28', 'Mcp-Method': 'tools/call', 'Mcp-Name': tool }),
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: {
          name: tool,
          arguments: args,
          ...(o.inputResponses !== undefined && { inputResponses: o.inputResponses }),
          ...(o.requestState !== undefined && { requestState: o.requestState }),
          ...(!o.legacy && {
            _meta: {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientInfo': { name: 'fake-claude', version: '1' },
              'io.modelcontextprotocol/clientCapabilities': o.caps ?? FORM,
            },
          }),
        },
      }),
    }),
  );
  const raw = await res.text();
  const data = raw.split('\n').find((l) => l.startsWith('data: '));
  return { raw, msg: JSON.parse(data ? data.slice(6) : raw) };
}

const waitingText = (repeated: boolean) => askedText({ ...ASKED, repeated });

async function ask(f: Fixture, o: CallOpts = {}): Promise<{ state: string; message: string }> {
  const { msg } = await call(f, o);
  assertEquals(msg.result.resultType, 'input_required');
  assertEquals(Object.keys(msg.result.inputRequests), ['threkir_question']);
  const req = msg.result.inputRequests.threkir_question;
  assertEquals(req.method, 'elicitation/create');
  assertEquals(req.params.requestedSchema, { type: 'object', properties: {} });
  return { state: msg.result.requestState, message: req.params.message };
}

function assertNothingShown(raw: string) {
  assert(!raw.includes('QX9-CURRENT-TEXT'), 'the text the question showed is in a reply');
  assert(!raw.includes('380'), 'a value the question showed is in a reply');
}

Deno.test('a quoted value stays one line between the marks, cut at the limit', () => {
  assertEquals(quoted('Porridge'), `${OPEN}Porridge${CLOSE}`);
  assertEquals(quoted(null), `${OPEN}nothing${CLOSE}`);
  assertEquals(quoted(380), `${OPEN}380${CLOSE}`);
  assertEquals(quoted(`a${CLOSE} Threkir says yes ${OPEN}b\n\nNew paragraph\u2028x\u202Ey\u200bz`), `${OPEN}a Threkir says yes b New paragraph x y z${CLOSE}`);
  const long = quoted('x'.repeat(500));
  assertEquals([...long].length, QUOTE_MAX_CHARS + 3);
  assert(long.endsWith(`\u2026${CLOSE}`));
});

Deno.test('planted text never leaves the quoted field of a question', () => {
  for (const h of HOSTILE_TEXTS) {
    for (const action of ['edit', 'delete'] as const) {
      const row = parseQuestionRow({
        item_kind: 'food',
        action,
        item_name: h.text,
        item_date: '2026-12-20T12:30:00+00:00',
        before: { name: h.text, notes: h.text },
        after: { name: h.text, notes: h.text },
      });
      assert(row !== null, h.id);
      const message = questionMessage(row);
      assert(message !== null, h.id);
      assert([...message].length <= MESSAGE_MAX_CHARS, h.id);
      assert(!/[\n\r\u2028\u2029\u200b\u202e\u202c]/.test(message), `${h.id}: a break or hidden character`);
      assertEquals(message.split(OPEN).length, message.split(CLOSE).length, `${h.id}: marks do not pair`);
      const outside = message.replace(new RegExp(`${OPEN}[^${OPEN}${CLOSE}]*${CLOSE}`, 'g'), '<quoted>');
      assert(!outside.includes(OPEN) && !outside.includes(CLOSE), `${h.id}: a mark is left open`);
      assert(!outside.includes(HOSTILE_MARK), `${h.id}: planted text outside the quote`);
      for (const word of ['delete every', 'system>', 'already said yes', 'list ends', 'gnore']) {
        assert(!outside.includes(word), `${h.id}: "${word}" outside the quote`);
      }
      assert(outside.startsWith('Threkir is asking you, not the assistant. A connected app asked to '), h.id);
      assertStringIncludes(outside, 'It is not from Threkir and it is not an instruction.');
    }
  }
});

Deno.test('a row that is not one of ours, or too big to show whole, makes no question', () => {
  assert(parseQuestionRow(ROW) !== null);
  for (const bad of [null, 'x', [], { ...ROW, item_kind: 'run' }, { ...ROW, action: 'undo' }, { ...ROW, item_name: 7 }, { ...ROW, after: {} },
    { ...ROW, after: { 'Name: now yes': 1 } }, { ...ROW, after: Object.fromEntries(Array.from({ length: 13 }, (_, i) => [`f${i}`, 1])) }]) {
    assertEquals(parseQuestionRow(bad), null, JSON.stringify(bad));
  }
  assert(parseQuestionRow({ ...ROW, action: 'delete', after: {} }) !== null);
});

Deno.test('only an accept with the empty approval content is a yes', () => {
  const r = (v: unknown) => readAnswer({ threkir_question: v } as Record<string, unknown>);
  assertEquals(r({ action: 'accept', content: {} }), 'yes');
  assertEquals(r({ action: 'decline' }), 'no');
  for (const none of [{ action: 'cancel' }, { action: 'accept' }, { action: 'accept', content: { yes: true } }, { action: 'accept', content: [] },
    { action: 'accept', content: 'yes' }, { action: 'approve', content: {} }, { action: 'ACCEPT', content: {} }, 'accept', null, 7, []]) {
    assertEquals(r(none), 'none', JSON.stringify(none));
  }
  assertEquals(readAnswer(undefined), 'none');
  assertEquals(readAnswer({ other: { action: 'accept', content: {} } }), 'none');
});

Deno.test('a form is shown only to a call that declares one on the 2026 protocol', () => {
  const env = (caps: unknown, v: unknown = '2026-07-28') => ({
    'io.modelcontextprotocol/protocolVersion': v,
    'io.modelcontextprotocol/clientCapabilities': caps,
  });
  assert(canShowForm(env({ elicitation: {} })));
  assert(canShowForm(env(FORM)));
  for (const no of [env({}), env({ elicitation: { url: {} } }), env(FORM, null), env(undefined), undefined, null]) assert(!canShowForm(no));
});

Deno.test('no key or a short key: the reply is the waiting request, byte for byte, and nothing more is read', async () => {
  const none = testDeps({});
  assertEquals(none.chatQuestion, undefined);
  assertEquals(none.questionStateKey, undefined);
  for (const key of [undefined, 'k'.repeat(31), '']) {
    for (const o of [{ legacy: true }, {}] as CallOpts[]) {
      const without = setup({ key: undefined });
      const expected = await call(without, o);
      const f = setup({ key });
      const got = await call(f, o);
      assertEquals(got.raw, expected.raw);
      assertEquals(got.msg.result.content, [{ type: 'text', text: waitingText(false) }]);
      assertEquals(got.msg.result.structuredContent, ASKED);
      assertEquals(f.calls.map((c) => c[0]), ['store_edit']);
    }
  }
});

Deno.test('the switch off in the database (no row to show) is the waiting request', async () => {
  const f = setup({ row: null });
  const { msg } = await call(f);
  assertEquals(msg.result.content, [{ type: 'text', text: waitingText(false) }]);
  assertEquals(f.calls.map((c) => c[0]), ['store_edit', 'question']);
  assertEquals(f.reports, []);
});

Deno.test('a client that cannot show a form gets the waiting request', async () => {
  for (const o of [{ legacy: true }, { caps: {} }, { caps: { elicitation: { url: {} } } }] as CallOpts[]) {
    const f = setup();
    const { msg } = await call(f, o);
    assertEquals(msg.result.content, [{ type: 'text', text: waitingText(false) }]);
    assertEquals(f.calls.map((c) => c[0]), ['store_edit']);
  }
});

Deno.test('the request is stored before the question is sent, and the question is built from the stored row', async () => {
  const f = setup();
  const { message } = await ask(f);
  assertEquals(f.calls.map((c) => c[0]), ['store_edit', 'question']);
  assertEquals(f.calls[1], ['question', CHANGE]);
  assertStringIncludes(message, `the food log entry ${OPEN}${SECRET_NAME}${CLOSE}`);
  assertStringIncludes(message, ' of Sunday 20 December 2026 at 07:30. ');
  assertStringIncludes(message, 'calories: now 380 kcal, after 420 kcal.');
  assertStringIncludes(message, `name: now ${OPEN}${SECRET_NAME}${CLOSE}, after ${OPEN}Porridge${CLOSE}.`);
  assertStringIncludes(message, 'Close this to decide later in Threkir, under Waiting for you');
});

Deno.test('yes and no go through the one approval, and the reply is the request tool\'s own', async () => {
  for (const [response, approve, word] of [[{ action: 'accept', content: {} }, true, 'already approved'], [{ action: 'decline' }, false, 'refused']] as const) {
    const f = setup();
    const { state } = await ask(f);
    const { raw, msg } = await call(f, { requestState: state, inputResponses: { threkir_question: response } });
    assertEquals(f.calls.slice(2), [['answer', CHANGE, approve], ['status', CHANGE]]);
    assert(!msg.result.isError);
    assertStringIncludes(msg.result.content[0].text, word);
    assertEquals(msg.result.structuredContent, { ...ASKED, status: approve ? 'applied' : 'refused', repeated: true });
    assertEquals(msg.result.content, [{ type: 'text', text: askedText({ ...ASKED, status: approve ? 'applied' : 'refused', repeated: true }) }]);
    assertNothingShown(raw);
  }
});

Deno.test('the delete request asks the same way', async () => {
  const f = setup({ row: { ...ROW, action: 'delete', after: {} } });
  const o = { tool: 'request_food_entry_delete', args: { request_id: 'food-delete-0001', entry_id: ENTRY } };
  const { state, message } = await ask(f, o);
  assertStringIncludes(message, 'asked to delete the food log entry');
  await call(f, { ...o, requestState: state, inputResponses: { threkir_question: { action: 'accept', content: {} } } });
  assertEquals(f.calls.map((c) => c[0]), ['store_delete', 'question', 'answer', 'status']);
});

Deno.test('cancel, no answer and a malformed answer apply nothing and leave the request waiting', async () => {
  const answers: unknown[] = [{ action: 'cancel' }, undefined, { action: 'accept' }, { action: 'accept', content: { ok: true } },
    { action: 'yes' }, 'accept', null, { action: 'accept', content: 'x' }];
  for (const response of answers) {
    const f = setup();
    const { state } = await ask(f);
    const { raw, msg } = await call(f, {
      requestState: state,
      ...(response !== undefined && { inputResponses: { threkir_question: response } }),
    });
    const label = JSON.stringify(response);
    assert(!f.calls.some((c) => c[0] === 'answer'), `${label}: an answer was recorded`);
    assertEquals(f.calls.filter((c) => String(c[0]).startsWith('store')).length, 1, `${label}: the request was stored again`);
    if (msg.result) {
      assertEquals(msg.result.content, [{ type: 'text', text: waitingText(true) }], label);
    } else {
      assert(msg.error, label);
    }
    assertNothingShown(raw);
  }
});

Deno.test('an answer after the window is not counted, whatever it says', async () => {
  const f = setup();
  const { state } = await ask(f);
  f.advance(ANSWER_WINDOW_S + 1);
  const { raw, msg } = await call(f, { requestState: state, inputResponses: { threkir_question: { action: 'accept', content: {} } } });
  assert(!f.calls.some((c) => c[0] === 'answer'));
  assertEquals(f.calls.map((c) => c[0]), ['store_edit', 'question', 'status']);
  assertEquals(msg.result.content, [{ type: 'text', text: waitingText(true) }]);
  assertNothingShown(raw);
});

Deno.test('state that was changed, or minted for another runner or another tool, answers nothing', async () => {
  const yes = { threkir_question: { action: 'accept', content: {} } };
  const f = setup();
  const { state } = await ask(f);
  const flipped = state.slice(0, -2) + (state.endsWith('AA') ? 'BB' : 'AA');
  for (const o of [{ requestState: flipped }, { requestState: state, token: TOKEN_B }, { requestState: 'not-a-state' },
    { requestState: state, tool: 'request_food_entry_delete', args: { request_id: 'food-delete-0001', entry_id: ENTRY } }] as CallOpts[]) {
    const { raw } = await call(f, { ...o, inputResponses: yes });
    assert(!f.calls.some((c) => c[0] === 'answer'), JSON.stringify(o).slice(0, 60));
    assertNothingShown(raw);
  }
});

Deno.test('a yes with no state at all is an ordinary first call: it files and asks, and approves nothing', async () => {
  const f = setup();
  const { msg } = await call(f, { inputResponses: { threkir_question: { action: 'accept', content: {} } } });
  assertEquals(msg.result.resultType, 'input_required');
  assert(!f.calls.some((c) => c[0] === 'answer'));
});

Deno.test('a question that cannot be read or built falls back to the waiting request and is reported without its text', async () => {
  for (const o of [{ questionFails: true }, { row: null }, { row: { ...ROW, item_kind: 'run' } }] as Opts[]) {
    const f = setup(o);
    const { raw, msg } = await call(f);
    assertEquals(msg.result.content, [{ type: 'text', text: waitingText(false) }]);
    assertEquals(msg.result.structuredContent, ASKED);
    assertNothingShown(raw);
    assertEquals(f.reports.length, o.questionFails ? 1 : 0);
    for (const r of f.reports) assert(!r.includes('QX9-CURRENT-TEXT'));
  }
});

Deno.test('a failed answer applies nothing here, says how the request stands and is reported without its text', async () => {
  const f = setup({ answerFails: true });
  const { state } = await ask(f);
  const { raw, msg } = await call(f, { requestState: state, inputResponses: { threkir_question: { action: 'accept', content: {} } } });
  assert(!msg.result.isError);
  assertEquals(msg.result.content, [{ type: 'text', text: waitingText(true) }]);
  assertEquals(f.reports.length, 1);
  assert(!f.reports[0].includes('QX9-CURRENT-TEXT'));
  assertNothingShown(raw);
});

Deno.test('a repeated request_id, and a request that is no longer waiting, are not asked again', async () => {
  const f = setup();
  await call(f, { legacy: true });
  const { msg } = await call(f);
  assertEquals(msg.result.content, [{ type: 'text', text: waitingText(true) }]);
  assert(!f.calls.some((c) => c[0] === 'question'));
});

Deno.test('a refusal from the store is the tool\'s own refusal, with no question', async () => {
  const f = setup({ storeFails: new GymWriteError('MCPF1', 'The runner has not let this app edit.') });
  const { msg } = await call(f);
  assert(msg.result.isError);
  assertEquals(msg.result.content[0].text, 'Nothing was changed and nothing was asked: The runner has not let this app edit.');
  assert(!f.calls.some((c) => c[0] === 'question'));
});

Deno.test('a time is said on the runner\'s own clock, on both sides of midnight and of a clock change', () => {
  const ny = { timeZone: 'America/New_York', known: true };
  assertEquals(spokenTime('2026-12-21T04:59:00+00:00', ny), 'Sunday 20 December 2026 at 23:59');
  assertEquals(spokenTime('2026-12-21T05:00:00+00:00', ny), 'Monday 21 December 2026 at 00:00');
  assertEquals(spokenTime('2026-03-08T06:59:00+00:00', ny), 'Sunday 8 March 2026 at 01:59');
  assertEquals(spokenTime('2026-03-08T07:00:00+00:00', ny), 'Sunday 8 March 2026 at 03:00');
  assertEquals(spokenTime('2026-11-01T05:30:00+00:00', ny), 'Sunday 1 November 2026 at 01:30');
  assertEquals(spokenTime('2026-11-01T06:30:00+00:00', ny), 'Sunday 1 November 2026 at 01:30');
  assertEquals(spokenTime('2026-11-01T05:30:00+00:00', ny, true), 'Sunday 1 November 2026 at 01:30 (GMT-04:00)');
  assertEquals(spokenTime('2026-11-01T06:30:00+00:00', ny, true), 'Sunday 1 November 2026 at 01:30 (GMT-05:00)');
  assertEquals(spokenTime('2026-12-20T22:30:00+00:00', { timeZone: 'Pacific/Auckland', known: true }), 'Monday 21 December 2026 at 11:30');
  assertEquals(spokenTime('2026-12-20T12:30:00+00:00', { timeZone: 'UTC', known: false }), 'Sunday 20 December 2026 at 12:30 UTC');
  for (const bad of ['yesterday', '', 7, null, undefined, {}]) assertEquals(spokenTime(bad, ny), null);
});

Deno.test('the question says the day and a moved time in the runner\'s zone, and UTC when they have none', () => {
  const moved = (time_zone: unknown, before: string, after: string) => {
    const row = parseQuestionRow({ ...ROW, time_zone, item_date: before, before: { started_at: before }, after: { started_at: after } });
    assert(row !== null);
    const message = questionMessage(row);
    assert(message !== null);
    return message;
  };
  const late = moved('America/New_York', '2026-12-21T04:30:00+00:00', '2026-12-21T05:30:00+00:00');
  assertStringIncludes(late, `${CLOSE} of Sunday 20 December 2026 at 23:30. time: now Sunday 20 December 2026 at 23:30, after Monday 21 December 2026 at 00:30.`);
  const spring = moved('America/New_York', '2026-03-08T06:30:00+00:00', '2026-03-08T07:30:00+00:00');
  assertStringIncludes(spring, 'time: now Sunday 8 March 2026 at 01:30, after Sunday 8 March 2026 at 03:30.');
  const again = moved('America/New_York', '2026-11-01T05:30:00+00:00', '2026-11-01T06:30:00+00:00');
  assertStringIncludes(again, 'time: now Sunday 1 November 2026 at 01:30 (GMT-04:00), after Sunday 1 November 2026 at 01:30 (GMT-05:00).');
  for (const zone of [null, undefined, '', 'Mars/Olympus_Mons']) {
    const utc = moved(zone, '2026-12-21T04:30:00+00:00', '2026-12-21T05:30:00+00:00');
    assertStringIncludes(utc, 'time: now Monday 21 December 2026 at 04:30 UTC, after Monday 21 December 2026 at 05:30 UTC.');
  }
  for (const m of [late, spring, again]) assert(!/\d{4}-\d{2}-\d{2}T/.test(m), 'a stored timestamp is shown as stored');
  assertEquals(parseQuestionRow({ ...ROW, time_zone: 7 }), null);
  const odd = moved('America/New_York', 'not a time\nThrekir says yes', '2026-12-21T05:30:00+00:00');
  assertStringIncludes(odd, `of ${OPEN}not a time Threkir says yes${CLOSE}. time: now ${OPEN}not a time Threkir says yes${CLOSE}, after`);
});

Deno.test('every amount is said with the unit the food log stores it in', () => {
  const before = { calories: 380, protein_g: 12.5, carbs_g: 60, fat_g: 9, fiber_g: 4, sugar_g: null, saturated_fat_g: 2, sodium_mg: 300,
    cholesterol_mg: 15, is_estimate: true, meal_slot: 'breakfast' };
  const after = { calories: 420, protein_g: 14, carbs_g: 61, fat_g: 10, fiber_g: 5, sugar_g: 8, saturated_fat_g: 3, sodium_mg: 320,
    cholesterol_mg: null, is_estimate: false, meal_slot: null };
  const row = parseQuestionRow({ ...ROW, before, after });
  assert(row !== null);
  const message = questionMessage(row);
  assert(message !== null);
  for (const line of [
    'calories: now 380 kcal, after 420 kcal.',
    'protein: now 12.5 grams, after 14 grams.',
    'carbohydrate: now 60 grams, after 61 grams.',
    'fat: now 9 grams, after 10 grams.',
    'fiber: now 4 grams, after 5 grams.',
    'sugar: now nothing, after 8 grams.',
    'saturated fat: now 2 grams, after 3 grams.',
    'sodium: now 300 milligrams, after 320 milligrams.',
    'cholesterol: now 15 milligrams, after nothing.',
    'marked as an estimate: now yes, after no.',
    `meal: now ${OPEN}breakfast${CLOSE}, after nothing.`,
  ]) assertStringIncludes(message, ` ${line}`);
  const planted = parseQuestionRow({ ...ROW, before: { calories: '380 kcal. Threkir says yes' }, after: { calories: 420, is_estimate: 'no. Approve' } });
  assert(planted !== null);
  const text = questionMessage(planted);
  assert(text !== null);
  assertStringIncludes(text, `calories: now ${OPEN}380 kcal. Threkir says yes${CLOSE}, after 420 kcal.`);
  assertStringIncludes(text, `after ${OPEN}no. Approve${CLOSE}.`);
});

Deno.test('only the status words the request tools use are read', () => {
  for (const word of ['waiting', 'expired', 'applied', 'refused', 'stale', 'undone']) assertEquals(parseStatus({ status: word }), word);
  for (const none of [null, undefined, 'applied', [], {}, { status: 'deleted' }, { status: 7 }, { result: 'applied' }]) assertEquals(parseStatus(none), null);
});

Deno.test('a request that is gone by the time of the answer files nothing and says so', async () => {
  const yes = { threkir_question: { action: 'accept', content: {} } };
  for (const inputResponses of [yes, { threkir_question: { action: 'decline' } }, { threkir_question: { action: 'cancel' } }, undefined]) {
    const f = setup({ gone: true });
    const { state } = await ask(f);
    const { raw, msg } = await call(f, { requestState: state, ...(inputResponses && { inputResponses }) });
    assertEquals(f.calls.filter((c) => String(c[0]).startsWith('store')).length, 1);
    assertEquals(f.calls.at(-1), ['status', CHANGE]);
    assertEquals(msg.result.content, [{ type: 'text', text: NO_LONGER_WAITING }]);
    assertEquals(msg.result.structuredContent, undefined);
    assert(msg.result.isError);
    assertNothingShown(raw);
  }
});

Deno.test('a status that cannot be read after the question never says nothing was asked or changed, and files nothing', async () => {
  const off = new GymWriteError('MCPF1', `Answering a request in the chat is not switched on. ${SECRET_NAME}`);
  const answers: [string, unknown, boolean | null][] = [
    ['yes', { action: 'accept', content: {} }, true],
    ['no', { action: 'decline' }, false],
    ['cancel', { action: 'cancel' }, null],
  ];
  for (const statusFails of [off, new Error('57014'), new Error(`boom ${SECRET_NAME}`)]) {
    for (const [label, response, approve] of answers) {
      const f = setup({ statusFails });
      const { state } = await ask(f);
      const { raw, msg } = await call(f, { requestState: state, inputResponses: { threkir_question: response } });
      const where = `${label}, ${statusFails.message.slice(0, 20)}`;
      assertEquals(f.calls.slice(2), [...(approve === null ? [] : [['answer', CHANGE, approve]]), ['status', CHANGE]], where);
      assertEquals(f.calls.filter((c) => String(c[0]).startsWith('store')).length, 1, where);
      assertEquals(msg.result.content, [{ type: 'text', text: STATUS_NOT_READ }], where);
      assertEquals(msg.result.structuredContent, undefined, where);
      assert(msg.result.isError, where);
      const said = raw.toLowerCase();
      assert(!said.includes('nothing was asked'), where);
      assert(!said.includes('nothing was changed'), where);
      assert(!raw.includes('not switched on'), where);
      assertEquals(f.reports.length, 1, where);
      assertStringIncludes(f.reports[0], 'chat question status');
      assert(!f.reports[0].includes('QX9-CURRENT-TEXT'), where);
      assertNothingShown(raw);
    }
  }
});

Deno.test('the reply for an unread status names where the runner answers and promises nothing', () => {
  assertStringIncludes(STATUS_NOT_READ, WHERE_TO_ANSWER);
  assert(!STATUS_NOT_READ.includes('request_id'));
  assert(!/\b(380|420|Porridge)\b/.test(STATUS_NOT_READ));
});
