import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { ChatQuestionDeps } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import { type AskedChange, askedText } from './own_data_tools.ts';
import { RUN_DELETES_A_DAY, type RunDeleteDeps, runDeleteErrorText } from './run_delete_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const ID = '5f000000-0000-4000-8000-00000000d001';
const ASKED: AskedChange = {
  change_id: '5f000000-0000-4000-8000-00000000d002',
  kind: 'run',
  run_id: ID,
  started_at: '2026-12-20T07:30:00+00:00',
  action: 'delete',
  fields: null,
  status: 'waiting',
  expires_at: '2026-12-24T12:00:00+00:00',
  repeated: false,
};
const DELETE = { request_id: 'run-delete-0001', run_id: ID };

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number; reply?: AskedChange } = {}) {
  const calls: unknown[] = [];
  const runDeletes: RunDeleteDeps = {
    requestRunDelete: (_token, runId, requestId) => {
      calls.push([runId, requestId]);
      return o.fail ? Promise.reject(o.fail) : Promise.resolve(o.reply ?? ASKED);
    },
  };
  const handler = makeMcpHandler(testDeps({
    runDeletes,
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, own_data_write: true, ...o.flags }),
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
  (await rpc(handler, 'tools/call', { name: 'request_run_delete', arguments: args })).result;

Deno.test('request_run_delete is served only while own_data_write is on', async () => {
  const served = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.some((t: { name: string }) => t.name === 'request_run_delete');
  assert(await served({}));
  assert(!(await served({ own_data_write: false, training_write: true, gear_edit: true })));
});

Deno.test('it is labelled as able to delete once the runner approves, states its daily limit, and sends the function the run and the request', async () => {
  const { handler, calls } = setup();
  const tool = (await rpc(handler, 'tools/list')).result.tools.find((t: { name: string }) => t.name === 'request_run_delete');
  assertEquals(tool.annotations, { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false });
  assertStringIncludes(tool.description, ANSWERED_BY_THE_RUNNER);
  assertStringIncludes(tool.description, 'in Threkir, under Waiting for you');
  assertStringIncludes(tool.description, 'Threkir may also put its own question to the runner in this chat');
  assertStringIncludes(tool.description, "A yes the runner types to you does not count, and you cannot answer Threkir's question for them.");
  assertStringIncludes(tool.description, 'say it is done only when the reply says it is');
  for (const untrue of ['This only asks', 'Nothing changes when you call it', 'Nothing is deleted when you call it', 'never say it is done']) {
    assert(!tool.description.includes(untrue), `"${untrue}" is false once the runner can answer in the chat`);
  }
  assertStringIncludes(tool.description, 'their yes on it deletes the run at once, within this call');
  assertEquals(Object.keys(tool.inputSchema.properties).sort(), ['request_id', 'run_id']);
  assertStringIncludes(tool.description, `at most ${RUN_DELETES_A_DAY} runs a day`);
  const sql = await Deno.readTextFile(new URL('../../migrations/20280602100000_change_requests_run_delete.sql', import.meta.url));
  assertStringIncludes(sql, `c_run_deletes_a_day constant integer := ${RUN_DELETES_A_DAY};`);
  assertStringIncludes(sql, 'c_deletes_a_day constant integer := 20;');
  assertStringIncludes(sql, 'c_edits_a_day constant integer := 50;');
  assertStringIncludes(sql, 'c_max_waiting constant integer := 5;');
  assertStringIncludes(tool.description, 'Recently deleted');
  await call(handler, DELETE);
  assertEquals(calls, [[ID, 'run-delete-0001']]);
});

Deno.test('the reply says nothing is deleted until the runner answers in Threkir', async () => {
  const { handler } = setup();
  const res = await call(handler, DELETE);
  assert(!res.isError);
  assertStringIncludes(res.content[0].text, 'Nothing has changed yet');
  assertStringIncludes(res.content[0].text, 'this delete');
  assertStringIncludes(res.content[0].text, 'Waiting for you');
  assertEquals(res.structuredContent, ASKED);
  const applied = await call(setup({ reply: { ...ASKED, status: 'applied', repeated: true } }).handler, DELETE);
  assertStringIncludes(applied.content[0].text, 'already approved this delete');
  const stale = await call(setup({ reply: { ...ASKED, status: 'stale', repeated: true } }).handler, DELETE);
  assertStringIncludes(stale.content[0].text, 'Nothing was changed: the run had changed');
  const refusedByRunner = await call(setup({ reply: { ...ASKED, status: 'refused', repeated: true } }).handler, DELETE);
  assertStringIncludes(refusedByRunner.content[0].text, 'the runner refused this delete');
});

Deno.test('a call the form would refuse asks nothing', async () => {
  const { handler, calls } = setup();
  const bad: Array<Record<string, unknown>> = [
    { run_id: ID },
    { request_id: 'run-delete-0001' },
    { ...DELETE, run_id: 'nope' },
    { ...DELETE, run_id: [ID, ID] },
    { ...DELETE, run_ids: [ID] },
    { ...DELETE, for_good: true },
    { ...DELETE, confirmed: true },
    { ...DELETE, user_id: 'x' },
  ];
  for (const args of bad) assert((await call(handler, args)).isError, JSON.stringify(args));
  assertEquals(calls, []);
});

Deno.test('an app approved on an older page is refused before the database is asked', async () => {
  const { handler, calls } = setup({ page: 2 });
  assert((await call(handler, DELETE)).isError);
  assertEquals(calls, []);
});

Deno.test('a refusal reaches the app in the function\'s words, and a fault is not dressed up as one', async () => {
  assertStringIncludes(runDeleteErrorText(new GymWriteError('MCPL1', 'Why not.')) ?? '', 'Nothing was deleted and nothing was asked: Why not.');
  assertEquals(runDeleteErrorText(new Error('57014')), null);
  const { handler } = setup({ fail: new GymWriteError('MCPL1', 'Connected apps can ask for at most 10 deleted runs a day; try again in 3 hour(s).') });
  const res = await call(handler, DELETE);
  assert(res.isError);
  assertStringIncludes(res.content[0].text, 'at most 10 deleted runs a day');
});

Deno.test('a request the runner refused, left unanswered or changed under comes back as nothing changed, never as waiting or done', async () => {
  for (const status of ['expired', 'refused', 'stale'] as const) {
    const res = await call(setup({ reply: { ...ASKED, status, repeated: true } }).handler, DELETE);
    const label = `request_run_delete ${status}`;
    const text = res.content[0].text;
    assert(!res.isError, label);
    assert(text.startsWith('Nothing was changed: '), `${label}: ${text}`);
    assert(!text.includes('is done') && !text.includes('Nothing has changed yet'), `${label}: ${text}`);
    assertEquals([res.structuredContent.status, res.structuredContent.repeated], [status, true], label);
  }
});

const FORM = { elicitation: { form: {} } };
const SHOWN = 'QX9-SHOWN-TEXT';
// The stub answers with a kind the question can show today; which kinds it shows is decided in change_question.ts.
const ROW = {
  item_kind: 'food',
  action: 'delete',
  item_name: SHOWN,
  item_date: '2026-12-20T07:30:00+00:00',
  before: {},
  after: {},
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
  const runDeletes: RunDeleteDeps = { requestRunDelete: () => store(ASKED) };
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
    runDeletes,
    chatQuestion,
    questionStateKey: 'k'.repeat(32),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, own_data_write: true }),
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

const REFUSED = 'Nothing was deleted and nothing was asked:';
const CASES = [['request_run_delete', DELETE, ASKED]] as const;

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
      assertEquals(result.content[0].text.includes('it is done'), approve, label);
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
