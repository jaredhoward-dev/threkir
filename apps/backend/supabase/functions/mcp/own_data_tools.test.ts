import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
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
const TOOLS = ['list_waiting_changes', 'request_gym_workout_delete', 'request_gym_workout_edit'];
const EDIT = { request_id: 'req-own-0001', workout_id: WORKOUT_ID, title: 'Leg day', notes: null };
const DELETE = { request_id: 'req-own-0002', workout_id: WORKOUT_ID };
const ASKED: AskedChange = {
  change_id: '6c000000-0000-4000-8000-0000000000f1',
  workout_id: WORKOUT_ID,
  started_at: '2026-12-18T23:00:00+00:00',
  action: 'edit',
  fields: ['notes', 'title'],
  status: 'waiting',
  expires_at: '2026-12-24T10:00:00+00:00',
  repeated: false,
};

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number } = {}) {
  const calls: unknown[][] = [];
  const dep = <R>(name: string, reply: R) => (_token: string, ...args: unknown[]) => {
    calls.push([name, ...args]);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(reply);
  };
  const { repeated: _, ...waiting } = ASKED;
  const ownData: OwnDataDeps = {
    requestWorkoutEdit: dep('edit', ASKED),
    requestWorkoutDelete: dep('delete', { ...ASKED, action: 'delete' as const, fields: null }),
    waitingChanges: dep('list', [waiting]),
  };
  const handler = makeMcpHandler(testDeps({
    ownData,
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, own_data_write: true, ...o.flags }),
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

Deno.test('the three tools are served only on their own flag', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).tools
      .map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await names({}), TOOLS);
  assertEquals(await names({ own_data_write: false, gym_log_write: true, gym_write: true }), []);
});

Deno.test('a request passes on what was sent, a cleared field as null, and nothing that says the runner agreed', async () => {
  const { handler, calls } = setup();
  await call(handler, 'request_gym_workout_edit', EDIT);
  await call(handler, 'request_gym_workout_delete', DELETE);
  assertEquals(calls, [['edit', EDIT], ['delete', WORKOUT_ID, 'req-own-0002']]);
  for (const field of ['confirmed', 'approved', 'runner_agreed', 'is_public', 'user_id', 'source', 'metadata', 'routine_id']) {
    for (const [name, args] of [['request_gym_workout_edit', EDIT], ['request_gym_workout_delete', DELETE]] as const) {
      const res = await call(handler, name, { ...args, [field]: true });
      assertEquals(res.isError, true, `${name} ${field}`);
      assertStringIncludes(res.content[0].text, field);
    }
  }
  assertEquals(calls.length, 2);
});

Deno.test('a request without its id, or for no workout, never reaches the database', async () => {
  const { handler, calls } = setup();
  for (const [name, args] of [
    ['request_gym_workout_edit', { workout_id: WORKOUT_ID, title: 'x' }],
    ['request_gym_workout_edit', { ...EDIT, workout_id: 'latest' }],
    ['request_gym_workout_edit', { ...EDIT, started_at: '2026-12-18T18:00:00' }],
    ['request_gym_workout_edit', { ...EDIT, started_at: '2026-13-45T18:00:00Z' }],
    ['request_gym_workout_delete', { workout_id: WORKOUT_ID }],
  ] as const) {
    assertEquals((await call(handler, name, args)).isError, true, JSON.stringify(args));
  }
  assertEquals(calls, []);
});

Deno.test('every reply to a request says nothing has changed and where the runner answers', async () => {
  const { handler } = setup();
  for (const [name, args] of [['request_gym_workout_edit', EDIT], ['request_gym_workout_delete', DELETE]] as const) {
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
  }
  assertStringIncludes(askedText({ ...ASKED, status: 'refused' }), 'Do not ask again');
  assertStringIncludes(askedText({ ...ASKED, status: 'undone' }), 'undid it');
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

Deno.test('both requests say a yes in the chat does not count, and the limits are the database function\'s', async () => {
  const tools = (await rpc(setup().handler, 'tools/list')).tools as Array<{ name: string; description: string }>;
  for (const name of TOOLS.slice(1)) {
    assertStringIncludes(tools.find((t) => t.name === name)!.description, 'A yes in this chat does not count');
  }
  const sql = await Deno.readTextFile(new URL('../../migrations/20280430100000_change_requests.sql', import.meta.url));
  assertStringIncludes(sql, `c_edits_a_day constant integer := ${OWN_EDITS_A_DAY};`);
  assertStringIncludes(sql, `c_deletes_a_day constant integer := ${OWN_DELETES_A_DAY};`);
  assertStringIncludes(sql, `c_max_waiting constant integer := ${OWN_CHANGES_WAITING};`);
  assert(/interval '24 hours'/.test(sql));
});
