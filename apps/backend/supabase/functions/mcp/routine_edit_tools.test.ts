import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import type { AskedChange } from './own_data_tools.ts';
import { type RoutineEditDeps, routineEditErrorText } from './routine_edit_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const ID = '5f000000-0000-4000-8000-00000000f001';
const ASKED: AskedChange = {
  change_id: '5f000000-0000-4000-8000-00000000f002',
  kind: 'gym_routine',
  routine_id: ID,
  action: 'edit',
  fields: ['exercises', 'title'],
  status: 'waiting',
  expires_at: '2026-12-25T12:00:00+00:00',
  repeated: false,
};
const EXERCISES = [{ name: 'Back squat', sets: [{ reps: 5, load: 85 }] }, { name: 'Plank', modality: 'time', sets: [{ duration_s: 60 }] }];
const EDIT = { request_id: 'routine-edit-0001', routine_id: ID, title: 'Legs, heavier', unit: 'kg', exercises: EXERCISES };
const DELETE = { request_id: 'routine-delete-0001', routine_id: ID };
const TOOLS = ['request_gym_routine_delete', 'request_gym_routine_edit'];

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number; reply?: AskedChange } = {}) {
  const calls: unknown[] = [];
  const answer = (call: unknown) => {
    calls.push(call);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(o.reply ?? ASKED);
  };
  const routineEdits: RoutineEditDeps = {
    requestRoutineEdit: (_token, payload) => answer(payload),
    requestRoutineDelete: (_token, routineId, requestId) => answer({ delete: routineId, request_id: requestId }),
  };
  const handler = makeMcpHandler(testDeps({
    routineEdits,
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
const call = async (handler: ReturnType<typeof makeMcpHandler>, name: string, args: unknown) =>
  (await rpc(handler, 'tools/call', { name, arguments: args })).result;

Deno.test('the routine request tools are served only while own_data_write is on', async () => {
  const served = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools
      .map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await served({}), TOOLS);
  assertEquals(await served({ own_data_write: false, gym_write: true, gym_log_write: true }), []);
});

Deno.test('both are labelled as writes that ask, take a fixed list of fields, and say what is refused', async () => {
  const { handler, calls } = setup();
  const tools = (await rpc(handler, 'tools/list')).result.tools.filter((t: { name: string }) => TOOLS.includes(t.name));
  for (const tool of tools) {
    assertEquals(tool.annotations, { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false }, tool.name);
    assertEquals(tool.inputSchema.additionalProperties, false, tool.name);
    for (const said of ['This only asks', 'public library', "a club's routine", 'club class', 'keep their sets']) {
      assertStringIncludes(tool.description, said, tool.name);
    }
  }
  const fields = (name: string) =>
    Object.keys(tools.find((t: { name: string }) => t.name === name).inputSchema.properties).sort();
  assertEquals(fields('request_gym_routine_edit'), ['exercises', 'notes', 'request_id', 'routine_id', 'title', 'unit']);
  assertEquals(fields('request_gym_routine_delete'), ['request_id', 'routine_id']);
  await call(handler, 'request_gym_routine_edit', EDIT);
  await call(handler, 'request_gym_routine_edit', { request_id: 'routine-edit-0002', routine_id: ID, notes: null });
  await call(handler, 'request_gym_routine_delete', DELETE);
  assertEquals(calls, [
    EDIT,
    { request_id: 'routine-edit-0002', routine_id: ID, notes: null },
    { delete: ID, request_id: 'routine-delete-0001' },
  ]);
});

Deno.test('the reply says it is waiting for the runner and repeats nothing the app sent', async () => {
  const { handler } = setup();
  const res = await call(handler, 'request_gym_routine_edit', { ...EDIT, title: 'After the knee operation' });
  assert(!res.isError);
  assertStringIncludes(res.content[0].text, 'Nothing has changed yet');
  assertStringIncludes(res.content[0].text, 'this change to the routine');
  assertStringIncludes(res.content[0].text, 'Waiting for you');
  assert(!JSON.stringify(res).includes('knee operation'));
  assertEquals(res.structuredContent, ASKED);
  const gone = await call(setup({ reply: { ...ASKED, action: 'delete', fields: null } }).handler, 'request_gym_routine_delete', DELETE);
  assertStringIncludes(gone.content[0].text, 'this delete');
  const stale = await call(setup({ reply: { ...ASKED, status: 'stale', repeated: true } }).handler, 'request_gym_routine_edit', EDIT);
  assertStringIncludes(stale.content[0].text, 'Nothing was changed: the routine had changed, or been shared,');
});

Deno.test('a call the form would refuse asks nothing', async () => {
  const { handler, calls } = setup();
  const bad: Array<[string, Record<string, unknown>]> = [
    ['request_gym_routine_edit', { request_id: 'routine-edit-0001', routine_id: ID }],
    ['request_gym_routine_edit', { routine_id: ID, title: 'x' }],
    ['request_gym_routine_edit', { request_id: 'routine-edit-0001', title: 'x' }],
    ['request_gym_routine_edit', { ...EDIT, routine_id: 'latest' }],
    ['request_gym_routine_edit', { ...EDIT, title: null }],
    ['request_gym_routine_edit', { ...EDIT, title: 'x'.repeat(121) }],
    ['request_gym_routine_edit', { ...EDIT, unit: undefined }],
    ['request_gym_routine_edit', { request_id: 'routine-edit-0001', routine_id: ID, unit: 'kg' }],
    ['request_gym_routine_edit', { ...EDIT, unit: 'stone' }],
    ['request_gym_routine_edit', { ...EDIT, exercises: [] }],
    ['request_gym_routine_edit', { ...EDIT, exercises: [{ name: 'Row', sets: [{ reps: 8, tempo: '3-1-1' }] }] }],
    ['request_gym_routine_edit', { ...EDIT, is_public_template: true }],
    ['request_gym_routine_edit', { ...EDIT, club_id: ID }],
    ['request_gym_routine_edit', { ...EDIT, author_id: ID }],
    ['request_gym_routine_delete', { routine_id: ID }],
    ['request_gym_routine_delete', { ...DELETE, routine_id: 'latest' }],
    ['request_gym_routine_delete', { ...DELETE, for_good: true }],
  ];
  for (const [name, args] of bad) assert((await call(handler, name, args)).isError, `${name} ${JSON.stringify(args)}`);
  assertEquals(calls, []);
});

Deno.test('an app approved on an older page is refused before the database is asked', async () => {
  const { handler, calls } = setup({ page: 2 });
  assert((await call(handler, 'request_gym_routine_edit', EDIT)).isError);
  assert((await call(handler, 'request_gym_routine_delete', DELETE)).isError);
  assertEquals(calls, []);
});

Deno.test('a shared, club or class routine is refused in the function\'s words, and a fault is not dressed up as one', async () => {
  assertStringIncludes(routineEditErrorText(new GymWriteError('MCPP1', 'Why not.')) ?? '', 'Nothing was changed and nothing was asked: Why not.');
  assertEquals(routineEditErrorText(new Error('57014')), null);
  const refusals: Array<[string, string]> = [
    ['MCPP1', 'This routine is shared in the public library, so other people see it; the runner can change, unshare or delete it in Threkir.'],
    ['MCPP1', 'A club class follows this routine, so a change would reach the class; the runner can change that in Threkir.'],
    ['MCPN1', "The runner has no gym routine of their own with that id; take it from list_gym_routines. A club's routine cannot be changed by a connected app."],
    ['MCPL1', 'Connected apps can ask for at most 50 edits a day; try again in 2 hour(s).'],
    ['MCPF1', 'This app may add to your data but not change or delete it.'],
  ];
  for (const [code, message] of refusals) {
    for (const [name, args] of [['request_gym_routine_edit', EDIT], ['request_gym_routine_delete', DELETE]] as const) {
      const res = await call(setup({ fail: new GymWriteError(code, message) }).handler, name, args);
      assert(res.isError, `${name} ${code}`);
      assertEquals(res.content[0].text, `Nothing was changed and nothing was asked: ${message}`);
    }
  }
});

Deno.test('a request the runner refused, left unanswered or changed under comes back as nothing changed, never as waiting or done', async () => {
  for (const status of ['expired', 'refused', 'stale'] as const) {
    for (const [name, args, reply] of [
      ['request_gym_routine_edit', EDIT, ASKED],
      ['request_gym_routine_delete', DELETE, { ...ASKED, action: 'delete' as const, fields: null }],
    ] as const) {
      const res = await call(setup({ reply: { ...reply, status, repeated: true } }).handler, name, args);
      const label = `${name} ${status}`;
      const text = res.content[0].text;
      assert(!res.isError, label);
      assert(text.startsWith('Nothing was changed: '), `${label}: ${text}`);
      assert(!text.includes('is done') && !text.includes('Nothing has changed yet'), `${label}: ${text}`);
      assertEquals([res.structuredContent.status, res.structuredContent.repeated], [status, true], label);
    }
  }
});
