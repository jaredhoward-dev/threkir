import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { ChatQuestionDeps } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import { type AskedChange, askedText } from './own_data_tools.ts';
import { PLAN_ENDS_A_DAY, type PlanEndDeps, planEndErrorText } from './plan_end_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const ID = '5f000000-0000-4000-8000-00000000e001';
const ASKED: AskedChange = {
  change_id: '5f000000-0000-4000-8000-00000000e002',
  kind: 'training_plan',
  plan_id: ID,
  end_as: 'abandoned',
  action: 'end',
  fields: null,
  status: 'waiting',
  expires_at: '2026-12-24T12:00:00+00:00',
  repeated: false,
};
const END = { request_id: 'plan-end-0001', plan_id: ID, end_as: 'abandoned' };

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number; reply?: AskedChange } = {}) {
  const calls: unknown[] = [];
  const planEnd: PlanEndDeps = {
    requestPlanEnd: (_token, planId, endAs, requestId) => {
      calls.push([planId, endAs, requestId]);
      return o.fail ? Promise.reject(o.fail) : Promise.resolve(o.reply ?? ASKED);
    },
  };
  const handler = makeMcpHandler(testDeps({
    planEnd,
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, plan_upkeep: true, own_data_write: true, ...o.flags }),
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
const call = async (handler: ReturnType<typeof makeMcpHandler>, args: unknown) =>
  (await rpc(handler, 'tools/call', { name: 'request_plan_end', arguments: args })).result;

Deno.test('request_plan_end is served only while plan_upkeep and own_data_write are both on', async () => {
  const served = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.map((t: { name: string }) => t.name);
  assert((await served({})).includes('request_plan_end'));
  assert(!(await served({ own_data_write: false })).includes('request_plan_end'));
  assert(!(await served({ plan_upkeep: false })).includes('request_plan_end'));
  assert(!(await served({})).includes('end_training_plan'), 'no tool ends a plan at once');
});

Deno.test('it says only the runner ends the plan, that it cannot be undone, its daily limit, and sends the function what was asked', async () => {
  const { handler, calls } = setup();
  const tool = (await rpc(handler, 'tools/list')).result.tools.find((t: { name: string }) => t.name === 'request_plan_end');
  assertEquals(tool.annotations, { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false });
  assertStringIncludes(tool.description, ANSWERED_BY_THE_RUNNER);
  assertStringIncludes(tool.description, 'in Threkir, under Waiting for you');
  assertStringIncludes(tool.description, 'Threkir may also put its own question to the runner in this chat');
  assertStringIncludes(tool.description, "A yes the runner types to you does not count, and you cannot answer Threkir's question for them.");
  assertStringIncludes(tool.description, 'their yes on it ends the plan at once, within this call');
  assertStringIncludes(tool.description, 'this cannot be undone, by you or by the runner');
  assertStringIncludes(tool.description, 'pause_training_plan');
  for (const untrue of ['This only asks', 'Nothing changes when you call it', 'after a clear yes in this conversation', 'Recently deleted']) {
    assert(!tool.description.includes(untrue), `"${untrue}" is not true of ending a plan`);
  }
  assertEquals(Object.keys(tool.inputSchema.properties).sort(), ['end_as', 'plan_id', 'request_id']);
  assertStringIncludes(tool.description, `at most ${PLAN_ENDS_A_DAY} plans a day`);
  const sql = await Deno.readTextFile(new URL('../../migrations/20280730200000_mcp_plan_end_request.sql', import.meta.url));
  assertStringIncludes(sql, `c_plan_ends_a_day constant integer := ${PLAN_ENDS_A_DAY};`);
  assertStringIncludes(sql, 'c_run_deletes_a_day constant integer := 10;');
  assertStringIncludes(sql, 'c_deletes_a_day constant integer := 20;');
  assertStringIncludes(sql, 'c_edits_a_day constant integer := 50;');
  assertStringIncludes(sql, 'c_max_waiting constant integer := 5;');
  assertStringIncludes(sql, 'drop function public.mcp_end_training_plan(uuid, text);');
  await call(handler, END);
  assertEquals(calls, [[ID, 'abandoned', 'plan-end-0001']]);
});

Deno.test('the reply says the plan has not ended until the runner answers, and that an approved end cannot be undone', async () => {
  const { handler } = setup();
  const res = await call(handler, END);
  assert(!res.isError);
  assertStringIncludes(res.content[0].text, 'Nothing has changed yet');
  assertStringIncludes(res.content[0].text, 'ending the plan');
  assertStringIncludes(res.content[0].text, 'Waiting for you');
  assertEquals(res.structuredContent, ASKED);
  const applied = await call(setup({ reply: { ...ASKED, status: 'applied', end_as: null, repeated: true } }).handler, END);
  assertEquals(applied.content[0].text, 'The runner approved ending the plan, and it has ended. This cannot be undone; the runner can start it again as a new copy in Threkir.');
  const stale = await call(setup({ reply: { ...ASKED, status: 'stale', repeated: true } }).handler, END);
  assertStringIncludes(stale.content[0].text, 'Nothing was changed: the plan had been paused, resumed, renamed, moved or ended');
  const refusedByRunner = await call(setup({ reply: { ...ASKED, status: 'refused', repeated: true } }).handler, END);
  assertStringIncludes(refusedByRunner.content[0].text, 'the runner refused ending the plan');
});

Deno.test('a call the form would refuse asks nothing', async () => {
  const { handler, calls } = setup();
  const bad: Array<Record<string, unknown>> = [
    { plan_id: ID, end_as: 'abandoned' },
    { request_id: 'plan-end-0001', end_as: 'abandoned' },
    { request_id: 'plan-end-0001', plan_id: ID },
    { ...END, plan_id: 'current' },
    { ...END, end_as: 'deleted' },
    { ...END, end_as: null },
    { ...END, confirmed: true },
    { ...END, runner_agreed: true },
    { ...END, user_id: 'x' },
  ];
  for (const args of bad) assert((await call(handler, args)).isError, JSON.stringify(args));
  assertEquals(calls, []);
});

Deno.test('an app approved on an older page is refused before the database is asked', async () => {
  const { handler, calls } = setup({ page: 2 });
  assert((await call(handler, END)).isError);
  assertEquals(calls, []);
});

Deno.test('a refusal reaches the app in the function\'s words, and a fault is not dressed up as one', async () => {
  assertStringIncludes(planEndErrorText(new GymWriteError('MCPL1', 'Why not.')) ?? '', 'Nothing was ended and nothing was asked: Why not.');
  assertEquals(planEndErrorText(new Error('57014')), null);
  const { handler } = setup({ fail: new GymWriteError('MCPL1', 'Connected apps can ask for at most 5 ended plans a day; try again in 3 hour(s).') });
  const res = await call(handler, END);
  assert(res.isError);
  assertStringIncludes(res.content[0].text, 'at most 5 ended plans a day');
});

Deno.test('a request the runner refused, left unanswered or changed under comes back as nothing changed, never as waiting or done', async () => {
  for (const status of ['expired', 'refused', 'stale'] as const) {
    const res = await call(setup({ reply: { ...ASKED, status, repeated: true } }).handler, END);
    const text = res.content[0].text;
    assert(!res.isError, status);
    assert(text.startsWith('Nothing was changed: '), `${status}: ${text}`);
    assert(!text.includes('has ended') && !text.includes('Nothing has changed yet'), `${status}: ${text}`);
    assertEquals([res.structuredContent.status, res.structuredContent.repeated], [status, true], status);
  }
});

const FORM = { elicitation: { form: {} } };
const SHOWN = 'QX9-SHOWN-TEXT';
const ROW = {
  item_kind: 'training_plan',
  action: 'end',
  item_name: SHOWN,
  item_name_held_back: false,
  item_date: null,
  before: { status: 'active', start_date: '2026-09-07', end_date: '2026-11-29' },
  after: { status: 'abandoned' },
  time_zone: null,
};

function asking(o: { row?: unknown; fail?: Error } = {}) {
  const calls: unknown[][] = [];
  let status: AskedChange['status'] = 'waiting';
  let stored = 0;
  const store = (base: AskedChange) => {
    calls.push(['store']);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve({ ...base, status, repeated: stored++ > 0 });
  };
  const planEnd: PlanEndDeps = { requestPlanEnd: () => store(ASKED) };
  const chatQuestion: ChatQuestionDeps = {
    changeQuestion: (_t, id) => {
      calls.push(['question', id]);
      return Promise.resolve('row' in o ? o.row : ROW);
    },
    answerChange: (_t, id, approve) => {
      calls.push(['answer', id, approve]);
      status = approve ? 'applied' : 'refused';
      return Promise.resolve({ result: status });
    },
    changeStatus: (_t, id) => {
      calls.push(['status', id]);
      return Promise.resolve({ status });
    },
  };
  const handler = makeMcpHandler(testDeps({
    planEnd,
    chatQuestion,
    questionStateKey: 'k'.repeat(32),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, plan_upkeep: true, own_data_write: true }),
    readConsentPage: () => Promise.resolve(3),
    reportFailure: () => Promise.resolve(),
    now: () => 1_800_000_000_000,
  }));
  return { handler, calls };
}

// deno-lint-ignore no-explicit-any
async function callWithForm(handler: ReturnType<typeof makeMcpHandler>, name: string, args: unknown, more: Record<string, unknown> = {}): Promise<{ raw: string; result: any }> {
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
          ...more,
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

const REFUSED = 'Nothing was ended and nothing was asked:';
const CASES = [['request_plan_end', END, ASKED]] as const;

Deno.test('with no question set up, a client that can show a form gets the waiting request as before', async () => {
  for (const [name, args, asked] of CASES) {
    const { result } = await callWithForm(setup({ reply: asked }).handler, name, args);
    assertEquals(result.content, [{ type: 'text', text: askedText(asked) }], name);
    assertEquals(result.structuredContent, asked, name);
  }
});

Deno.test('a waiting request is stored first, then Threkir\'s own question goes to a client that can show a form', async () => {
  for (const [name, args, asked] of CASES) {
    const f = asking();
    const { result } = await callWithForm(f.handler, name, args);
    assertEquals(result.resultType, 'input_required', name);
    assertEquals(result.inputRequests.threkir_question.method, 'elicitation/create', name);
    assertStringIncludes(result.inputRequests.threkir_question.params.message, 'Threkir is asking you, not the assistant.');
    assertStringIncludes(result.inputRequests.threkir_question.params.message, 'This cannot be undone.');
    assertEquals(typeof result.requestState, 'string', name);
    assertEquals(f.calls, [['store'], ['question', asked.change_id]], name);
  }
});

Deno.test('a yes on the question applies the request and the reply says it is done; a no refuses it', async () => {
  for (const [name, args, asked] of CASES) {
    for (const [response, approve] of [[{ action: 'accept', content: {} }, true], [{ action: 'decline' }, false]] as const) {
      const f = asking();
      const first = await callWithForm(f.handler, name, args);
      const { raw, result } = await callWithForm(f.handler, name, args, {
        requestState: first.result.requestState,
        inputResponses: { threkir_question: response },
      });
      const label = `${name} ${approve ? 'yes' : 'no'}`;
      const now = { ...asked, status: approve ? 'applied' as const : 'refused' as const, repeated: true };
      assertEquals(f.calls.slice(2), [['answer', asked.change_id, approve], ['status', asked.change_id]], label);
      assert(!result.isError, label);
      assertEquals(result.content, [{ type: 'text', text: askedText(now) }], label);
      assertEquals(result.content[0].text.includes('it has ended'), approve, label);
      assertEquals(result.structuredContent, now, label);
      assert(!raw.includes(SHOWN), `${label}: what the question showed is in the reply`);
    }
  }
});

Deno.test('no answer to the question leaves the request waiting and stores nothing again', async () => {
  for (const [name, args, asked] of CASES) {
    for (const response of [undefined, { action: 'cancel' }, { action: 'accept', content: { ok: true } }]) {
      const f = asking();
      const first = await callWithForm(f.handler, name, args);
      const { raw, result } = await callWithForm(f.handler, name, args, {
        requestState: first.result.requestState,
        ...(response !== undefined && { inputResponses: { threkir_question: response } }),
      });
      const label = `${name} ${JSON.stringify(response)}`;
      assertEquals(f.calls.slice(2), [['status', asked.change_id]], label);
      assertEquals(result.content, [{ type: 'text', text: askedText({ ...asked, repeated: true }) }], label);
      assertStringIncludes(result.content[0].text, 'Nothing has changed yet');
      assert(!raw.includes(SHOWN), label);
    }
  }
});

Deno.test('with the question off for the runner the request waits, and a refusal from the database keeps its words', async () => {
  for (const [name, args, asked] of CASES) {
    const off = asking({ row: null });
    const waiting = await callWithForm(off.handler, name, args);
    assertEquals(waiting.result.content, [{ type: 'text', text: askedText(asked) }], name);
    assertEquals(off.calls, [['store'], ['question', asked.change_id]], name);
    const f = asking({ fail: new GymWriteError('MCPL1', 'Why not.') });
    const { result } = await callWithForm(f.handler, name, args);
    assert(result.isError, name);
    assertEquals(result.content[0].text, `${REFUSED} Why not.`, name);
    assertEquals(f.calls, [['store']], name);
  }
});

Deno.test('a plan whose name the app is not shown is not asked about in the chat: the request waits', async () => {
  for (const row of [{ ...ROW, item_name: null, item_name_held_back: true }, { ...ROW, before: {} }, { ...ROW, item_kind: 'run', action: 'delete' }]) {
    const f = asking({ row });
    const { result } = await callWithForm(f.handler, 'request_plan_end', END);
    assertEquals(result.content, [{ type: 'text', text: askedText(ASKED) }], JSON.stringify(row));
    assertEquals(f.calls, [['store'], ['question', ASKED.change_id]], JSON.stringify(row));
  }
});
