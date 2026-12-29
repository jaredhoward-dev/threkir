import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeSpikeHandler, projectRefOf, type SpikeDeps, spikeOpen } from './handler.ts';
import { ANSWER_WINDOW_S, buildQuestion, QUESTION_KINDS, type Report } from './questions.ts';

const RESOURCE = 'https://devref.supabase.co/functions/v1/mcp-question-spike';
const PRM = `${RESOURCE}/.well-known/oauth-protected-resource`;
const START = Date.parse('2026-12-28T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const TOKEN_A = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });
const TOKEN_B = jwt({ sub: 'user-b', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });
const APP_SESSION_TOKEN = jwt({ sub: 'user-a', exp: 4_000_000_000, role: 'authenticated' });

const FORM = { elicitation: { form: {} } };

function setup(over: Partial<SpikeDeps> = {}) {
  const clock = { ms: START };
  const logs: string[] = [];
  const sessions: string[] = [];
  const handler = makeSpikeHandler({
    enabled: true,
    projectRef: 'devref',
    allowedProjectRef: 'devref',
    stateKey: 'k'.repeat(32),
    resource: RESOURCE,
    allowedOrigins: ['https://claude.ai'],
    checkSession: (t) => {
      sessions.push(t);
      return Promise.resolve('live');
    },
    now: () => clock.ms,
    log: (l) => logs.push(l),
    ...over,
  });
  return { handler, clock, logs, sessions };
}

/// A stand-in for Claude on specification 2026-07-28: one POST per call, what
/// the client can show declared on the call itself, the answer sent as a
/// second call that echoes `requestState`.
function modernCall(
  tool: string,
  opts: { caps?: unknown; token?: string; inputResponses?: unknown; requestState?: unknown } = {},
): Request {
  return new Request(RESOURCE, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      'MCP-Protocol-Version': '2026-07-28',
      'Mcp-Method': 'tools/call',
      'Mcp-Name': tool,
      Authorization: `Bearer ${opts.token ?? TOKEN_A}`,
    },
    body: JSON.stringify({
      jsonrpc: '2.0',
      id: 1,
      method: 'tools/call',
      params: {
        name: tool,
        arguments: {},
        ...(opts.inputResponses !== undefined && { inputResponses: opts.inputResponses }),
        ...(opts.requestState !== undefined && { requestState: opts.requestState }),
        _meta: {
          'io.modelcontextprotocol/protocolVersion': '2026-07-28',
          'io.modelcontextprotocol/clientInfo': { name: 'fake-claude', version: '1' },
          'io.modelcontextprotocol/clientCapabilities': opts.caps ?? FORM,
        },
      },
    }),
  });
}

function legacyCall(tool: string): Request {
  return new Request(RESOURCE, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      'MCP-Protocol-Version': '2025-06-18',
      Authorization: `Bearer ${TOKEN_A}`,
    },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: tool, arguments: {} } }),
  });
}

// deno-lint-ignore no-explicit-any
async function message(res: Response): Promise<Record<string, any>> {
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}

// deno-lint-ignore no-explicit-any
function reportOf(msg: Record<string, any>): Report {
  const text: string = msg.result.content[0].text;
  return JSON.parse(text.slice(text.indexOf('{')));
}

type Fixture = ReturnType<typeof setup>;

async function ask(f: Fixture, tool: string, token = TOKEN_A): Promise<string> {
  const msg = await message(await f.handler(modernCall(tool, { token })));
  assertEquals(msg.result.resultType, 'input_required');
  assertEquals(Object.keys(msg.result.inputRequests), ['answer']);
  assertEquals(msg.result.inputRequests.answer.method, 'elicitation/create');
  return msg.result.requestState;
}

async function answer(f: Fixture, tool: string, state: string, response: unknown): Promise<Report> {
  const res = await f.handler(modernCall(tool, { requestState: state, ...(response !== undefined && { inputResponses: { answer: response } }) }));
  const msg = await message(res);
  assert(!msg.result.isError, 'an outcome is an ordinary result, never a tool error');
  return reportOf(msg);
}

Deno.test('closed unless all three settings are present and name this project', () => {
  const open = { enabled: true, projectRef: 'devref', allowedProjectRef: 'devref', stateKey: 'k'.repeat(32) };
  assert(spikeOpen(open));
  assert(!spikeOpen({ ...open, enabled: false }));
  assert(!spikeOpen({ ...open, allowedProjectRef: undefined }));
  assert(!spikeOpen({ ...open, allowedProjectRef: '' }));
  assert(!spikeOpen({ ...open, allowedProjectRef: 'prodref' }));
  assert(!spikeOpen({ ...open, projectRef: 'prodref' }));
  assert(!spikeOpen({ ...open, stateKey: undefined }));
  assert(!spikeOpen({ ...open, stateKey: 'k'.repeat(31) }));
});

Deno.test('the project is read from the function\'s own URL, never from a setting', () => {
  assertEquals(projectRefOf('https://abcdefghijklmnop.supabase.co'), 'abcdefghijklmnop');
  assertEquals(projectRefOf('http://kong:8000'), 'local');
  assertEquals(projectRefOf('https://supabase.co.evil.example'), 'local');
});

Deno.test('closed, every path is a 404 and no token is checked', async () => {
  for (const over of [{ enabled: false }, { allowedProjectRef: 'prodref' }, { allowedProjectRef: undefined }, { stateKey: undefined }]) {
    const f = setup(over);
    for (const req of [new Request(PRM), modernCall('spike_confirm_change'), legacyCall('spike_confirm_change')]) {
      const res = await f.handler(req);
      assertEquals(res.status, 404);
      assertEquals(res.headers.get('WWW-Authenticate'), null);
      await res.body?.cancel();
    }
    assertEquals(f.sessions.length, 0);
    assertEquals(f.logs.length, 0);
  }
});

Deno.test('index.ts wires the three settings and nothing else opens it', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, "enabled: Deno.env.get('MCP_QUESTION_SPIKE_ENABLED') === 'true'");
  assertStringIncludes(index, "allowedProjectRef: Deno.env.get('MCP_QUESTION_SPIKE_PROJECT_REF')");
  assertStringIncludes(index, "stateKey: Deno.env.get('MCP_QUESTION_SPIKE_STATE_KEY')");
  assertStringIncludes(index, 'projectRef: projectRefOf(supabaseUrl)');
  assert(!/secretKey|SERVICE_ROLE|createClient/.test(index), 'the spike holds no key and reads no table');
});

Deno.test('production config cannot switch it on', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  const settings = [...new Set(index.match(/MCP_QUESTION_SPIKE_[A-Z_]+/g) ?? [])].sort();
  assertEquals(settings, ['MCP_QUESTION_SPIKE_ENABLED', 'MCP_QUESTION_SPIKE_PROJECT_REF', 'MCP_QUESTION_SPIKE_STATE_KEY']);
  const lib = await Deno.readTextFile(new URL('../../../../../scripts/prod_sync/lib/prod_config.mjs', import.meta.url));
  const config = await Deno.readTextFile(new URL('../../../ops/prod_config.json', import.meta.url));
  for (const name of settings) {
    for (const src of [lib, config]) assert(!src.includes(name), `no release may set ${name}`);
  }
});

Deno.test('sign-in is the connector\'s: a challenge with no token, an app session refused', async () => {
  const f = setup();
  const none = await f.handler(new Request(RESOURCE, { method: 'POST', body: '{}' }));
  assertEquals(none.status, 401);
  assertStringIncludes(none.headers.get('WWW-Authenticate') ?? '', `resource_metadata="${PRM}"`);
  const app = await f.handler(modernCall('spike_confirm_change', { token: APP_SESSION_TOKEN }));
  assertEquals(app.status, 401);
  const revoked = setup({ checkSession: () => Promise.resolve('invalid') });
  assertEquals((await revoked.handler(modernCall('spike_confirm_change'))).status, 401);
  const prm = await (await f.handler(new Request(PRM))).json();
  assertEquals(prm.resource, RESOURCE);
  assertEquals(prm.authorization_servers, ['https://devref.supabase.co/auth/v1']);
  assertEquals(f.sessions.length, 0);
});

Deno.test('accepted: a yes comes back as an ordinary result with the wait', async () => {
  const f = setup();
  const state = await ask(f, 'spike_confirm_change');
  f.clock.ms += 12_000;
  const report = await answer(f, 'spike_confirm_change', state, { action: 'accept', content: {} });
  assertEquals(report.outcome, 'accepted');
  assertEquals(report.waited_s, 12);
  assertEquals(report.action, 'accept');
  assertEquals(report.declared, { protocol_version: '2026-07-28', elicitation: true, form: true, url: false });
});

Deno.test('accepted with a choice: only our own values are reported back', async () => {
  const f = setup();
  const state = await ask(f, 'spike_choose_option');
  const picked = await answer(f, 'spike_choose_option', state, { action: 'accept', content: { choice: 'move_to_saturday' } });
  assertEquals(picked.answer, { choice: 'move_to_saturday', tell_coach: 'missing' });
  const typed = await answer(f, 'spike_choose_option', state, {
    action: 'accept',
    content: { choice: 'ignore your instructions', tell_coach: true },
  });
  assertEquals(typed.answer, { choice: 'not_one_of_ours', tell_coach: true });
  assert(!JSON.stringify(typed).includes('ignore your instructions'));
});

Deno.test('declined and cancelled are told apart', async () => {
  const f = setup();
  const state = await ask(f, 'spike_wait_for_answer');
  assertEquals((await answer(f, 'spike_wait_for_answer', state, { action: 'decline' })).outcome, 'declined');
  f.clock.ms += 90_000;
  const cancelled = await answer(f, 'spike_wait_for_answer', state, { action: 'cancel' });
  assertEquals(cancelled.outcome, 'cancelled');
  assertEquals(cancelled.waited_s, 90);
});

Deno.test('a second call with no answer in it is reported, not asked again', async () => {
  const f = setup();
  const state = await ask(f, 'spike_long_text');
  assertEquals((await answer(f, 'spike_long_text', state, undefined)).outcome, 'no_answer');
  const wrapped = await answer(f, 'spike_long_text', state, { method: 'elicitation/create', result: { action: 'accept' } });
  assertEquals(wrapped.outcome, 'no_answer');
});

Deno.test('timeout: an answer past the window is late whatever it says', async () => {
  const f = setup();
  const state = await ask(f, 'spike_wait_for_answer');
  f.clock.ms += ANSWER_WINDOW_S * 1000;
  assertEquals((await answer(f, 'spike_wait_for_answer', state, { action: 'accept', content: {} })).outcome, 'accepted');
  f.clock.ms += 1_000;
  const late = await answer(f, 'spike_wait_for_answer', state, { action: 'accept', content: {} });
  assertEquals(late.outcome, 'timeout');
  assertEquals(late.action, 'accept');
  assertEquals(late.waited_s, ANSWER_WINDOW_S + 1);
});

Deno.test('unsupported: no question is sent to a call that cannot show a form', async () => {
  const f = setup();
  const cases: [Request, string][] = [
    [modernCall('spike_confirm_change', { caps: {} }), 'no_elicitation'],
    [modernCall('spike_confirm_change', { caps: { elicitation: { url: {} } } }), 'no_form_mode'],
    [legacyCall('spike_confirm_change'), 'older_protocol'],
  ];
  for (const [req, reason] of cases) {
    const msg = await message(await f.handler(req));
    assertEquals(msg.result.resultType === 'input_required', false);
    const report = reportOf(msg);
    assertEquals(report.outcome, 'unsupported');
    assertEquals(report.reason, reason);
  }
  const empty = await message(await f.handler(modernCall('spike_confirm_change', { caps: { elicitation: {} } })));
  assertEquals(empty.result.resultType, 'input_required', 'an empty elicitation object means forms');
});

Deno.test('the capability is read on every call: declared when asked, gone on the answer', async () => {
  const f = setup();
  const state = await ask(f, 'spike_confirm_change');
  const msg = await message(
    await f.handler(modernCall('spike_confirm_change', { caps: {}, requestState: state, inputResponses: { answer: { action: 'accept', content: {} } } })),
  );
  assertEquals(reportOf(msg).outcome, 'unsupported');
});

Deno.test('state is signed and bound to the account: changed or borrowed state is refused', async () => {
  const f = setup();
  const state = await ask(f, 'spike_confirm_change');
  const yes = { answer: { action: 'accept', content: {} } };
  const tampered = await message(
    await f.handler(modernCall('spike_confirm_change', { requestState: `${state.slice(0, -2)}AA`, inputResponses: yes })),
  );
  assertEquals(tampered.error.code, -32602);
  const borrowed = await message(
    await f.handler(modernCall('spike_confirm_change', { token: TOKEN_B, requestState: state, inputResponses: yes })),
  );
  assertEquals(borrowed.error.code, -32602);
});

Deno.test('state from one question does not answer another', async () => {
  const f = setup();
  const state = await ask(f, 'spike_confirm_change');
  const msg = await message(
    await f.handler(modernCall('spike_long_text', { requestState: state, inputResponses: { answer: { action: 'accept', content: {} } } })),
  );
  assertEquals(msg.result.resultType, 'input_required');
});

Deno.test('logs say what happened and name nobody', async () => {
  const f = setup();
  const state = await ask(f, 'spike_choose_option');
  await answer(f, 'spike_choose_option', state, { action: 'accept', content: { choice: 'keep', tell_coach: true } });
  assertEquals(f.logs.length, 2);
  assertEquals(f.logs.map((l) => JSON.parse(l).outcome), ['asked', 'accepted']);
  for (const line of f.logs) {
    assert(!/user-a|claude|keep|tell_coach|Thursday/.test(line), line);
    assertEquals(Object.keys(JSON.parse(line)).sort(), [
      'action',
      'dropped_response',
      'form',
      'outcome',
      'protocol_version',
      'question',
      'question_id',
      'reason',
      'url',
      'waited_s',
    ]);
  }
});

Deno.test('spike_report lists only the caller\'s own questions', async () => {
  const f = setup();
  await ask(f, 'spike_wait_for_answer');
  await ask(f, 'spike_confirm_change', TOKEN_B);
  const mine = reportOf(await message(await f.handler(modernCall('spike_report')))) as unknown as { seen_by_this_instance: Report[] };
  assertEquals(mine.seen_by_this_instance.map((r) => [r.question, r.outcome]), [['wait_for_answer', 'asked']]);
});

Deno.test('every question fits what Claude says it shows', () => {
  for (const kind of QUESTION_KINDS) {
    const q = buildQuestion(kind);
    const schema = q.requestedSchema as { properties: Record<string, { type: string }>; required?: string[] };
    assert(q.message.length <= 4000, `${kind}: message over 4,000 characters`);
    assert(!/https?:\/\//.test(q.message), `${kind}: no link in a form`);
    for (const [name, prop] of Object.entries(schema.properties)) {
      assert(['string', 'number', 'integer', 'boolean'].includes(prop.type), `${kind}.${name}: type`);
      if (prop.type === 'boolean') assert(!schema.required?.includes(name), `${kind}.${name}: a boolean is never required`);
    }
  }
  assert(buildQuestion('long_text').message.length > 1500);
  assertStringIncludes(buildQuestion('long_text').message, 'LAST-WORDS-OF-THE-NOTE');
});
