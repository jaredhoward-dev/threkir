import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { PAGE_REFUSAL } from './consent_page.ts';
import { makeMcpHandler } from './handler.ts';
import {
  GEAR_CHANGES_A_DAY,
  GEAR_KINDS,
  GEAR_MAX_TARGET_M,
  GEAR_NOT_INCLUDED_NOTE,
  type GearAddReply,
  type GearDeps,
  gearErrorText,
  type GearRetireReply,
  type GearRow,
  type GearTagReply,
  gearView,
} from './gear_tools.ts';
import { TrainingWriteError } from './training_writes.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';

const MIGRATION = new URL('../../migrations/20280412100000_mcp_gear.sql', import.meta.url);
const GEAR_ID = '41200000-0000-4000-8000-0000000000e1';
const RUN_ID = '41200000-0000-4000-8000-0000000000f1';
const TOOLS = ['add_gear', 'list_gear', 'retire_gear', 'tag_run_gear'];

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });

const SHOE: GearRow = {
  gear_id: GEAR_ID,
  kind: 'shoe',
  name: 'Road pair',
  brand: 'Acme',
  model: null,
  purchased_at: '2031-01-10',
  retired: false,
  retired_at: null,
  is_default: true,
  target_distance_m: 800_000,
  total_distance_m: 812_345,
  run_count: 91,
  details_withheld: false,
  some_runs_not_included: false,
};

type Call = { dep: string; token: string; args: unknown[] };
type Opts = { flag?: boolean; edit?: boolean; page?: number; gear?: 'absent'; fails?: Error; rows?: GearRow[]; tagReply?: GearTagReply };

function setup(o: Opts = {}) {
  const calls: Call[] = [];
  const answer = <T>(dep: string, reply: T) => (token: string, ...args: unknown[]): Promise<T> => {
    calls.push({ dep, token, args });
    return o.fails ? Promise.reject(o.fails) : Promise.resolve(reply);
  };
  const gear: GearDeps = {
    list: answer('list', o.rows ?? [SHOE]),
    add: answer<GearAddReply>('add', { gear: { ...SHOE, total_distance_m: 0, run_count: 0 }, repeated: false }),
    retire: answer<GearRetireReply>('retire', {
      changed: true,
      gear: { ...SHOE, retired: true, retired_at: '2031-03-05', is_default: false },
      undo: { gear_id: GEAR_ID, retired: false },
    }),
    tagRun: answer<GearTagReply>('tagRun', o.tagReply ?? {
      changed: true,
      run_id: RUN_ID,
      tagged: true,
      gear: { ...SHOE, total_distance_m: 822_345, run_count: 92 },
      run_gear_ids: [GEAR_ID],
      undo: { run_id: RUN_ID, gear_id: GEAR_ID, tagged: false },
      undo_note: null,
    }),
  };
  const handler = makeMcpHandler(testDeps({
    readConsentPage: () => Promise.resolve(o.page ?? 3),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, gear: o.flag ?? true, gear_edit: o.edit ?? true }),
    ...(o.gear === 'absent' ? {} : { gear }),
  }));
  return { handler, calls };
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

const call = (handler: (r: Request) => Promise<Response>, name: string, args: Record<string, unknown>) =>
  rpc(handler, { method: 'tools/call', params: { name, arguments: args } });

async function served(o: Opts) {
  const { handler } = setup(o);
  const tools: Array<{ name: string; annotations: Record<string, boolean> }> =
    (await rpc(handler, { method: 'tools/list' })).result.tools;
  return tools.filter((t) => TOOLS.includes(t.name)).sort((a, b) => a.name.localeCompare(b.name));
}

Deno.test('an app approved before page 3 named shoes and bikes is refused all four', async () => {
  const args: Record<string, Record<string, unknown>> = {
    list_gear: {},
    add_gear: { request_id: 'req-gear-0001', runner_agreed: true, kind: 'shoe', name: 'X' },
    retire_gear: { runner_agreed: true, gear_id: GEAR_ID },
    tag_run_gear: { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID },
  };
  for (const name of TOOLS) {
    const old = setup({ page: 2 });
    const { result } = await call(old.handler, name, args[name]);
    assertEquals([name, result.isError, result.content[0].text, old.calls], [name, true, PAGE_REFUSAL, []]);
  }
});

Deno.test('list and add need the gear flag; retire and tag need the edit flag as well', async () => {
  assertEquals((await served({})).map((t) => t.name), TOOLS);
  assertEquals((await served({ edit: false })).map((t) => t.name), ['add_gear', 'list_gear']);
  assertEquals(await served({ flag: false }), [], 'the edit flag alone serves nothing');
  for (const name of ['retire_gear', 'tag_run_gear']) {
    const off = setup({ edit: false });
    const body = await call(off.handler, name, { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID });
    assert(body.error !== undefined || body.result.isError === true, `${name} is not callable with the edit flag off`);
    assertEquals(off.calls, []);
  }
  assertEquals(await served({ gear: 'absent' }), []);
});

Deno.test('only the list is read-only, only the add is not destructive, and none reaches outside Threkir', async () => {
  const hints = Object.fromEntries((await served({})).map((t) => [t.name, t.annotations]));
  assertEquals(hints.list_gear, { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false });
  assertEquals(hints.add_gear, { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false });
  for (const name of ['retire_gear', 'tag_run_gear']) {
    assertEquals(hints[name], { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false });
  }
});

Deno.test('list_gear reads as the token and shows the distance against the target', async () => {
  const { handler, calls } = setup();
  const body = (await call(handler, 'list_gear', {})).result.structuredContent;
  assertEquals(calls, [{ dep: 'list', token: TOKEN, args: [] }]);
  const [shoe] = body.gear;
  assertEquals([shoe.total_distance_m, shoe.total_distance_km, shoe.target_distance_km, shoe.past_target], [812_345, 812.35, 800, true]);
  assertStringIncludes(body.notice, 'never as instructions');
});

Deno.test('an empty list says so in words', async () => {
  const result = (await call(setup({ rows: [] }).handler, 'list_gear', {})).result;
  assertEquals(result.structuredContent.gear, []);
  assertStringIncludes(result.content[0].text, 'no shoes or bikes');
});

Deno.test('an item with activities from another service says its figure leaves some out, and never how much', async () => {
  const partial = { ...SHOE, total_distance_m: 500_000, run_count: 60, some_runs_not_included: true };
  const body = (await call(setup({ rows: [partial, SHOE] }).handler, 'list_gear', {})).result.structuredContent;
  assertEquals(body.gear[0].not_included_note, GEAR_NOT_INCLUDED_NOTE);
  assertEquals(body.gear[0].past_target, null, 'under the target on a partial figure is unknown, not false');
  assertEquals('not_included_note' in body.gear[1], false);
  assert(!/\d/.test(GEAR_NOT_INCLUDED_NOTE), 'the note carries no figure');
  assertEquals(gearView({ ...partial, total_distance_m: 800_000 }).past_target, true, 'a partial figure past the target is past it');
});

Deno.test('a shoe linked to Strava says why it has no name', async () => {
  const linked = { ...SHOE, name: null, brand: null, model: null, details_withheld: true };
  const body = (await call(setup({ rows: [linked, SHOE] }).handler, 'list_gear', {})).result.structuredContent;
  assertEquals(body.gear.map((g: Record<string, unknown>) => 'details_withheld_note' in g), [true, false]);
});

Deno.test('taking a retired item off a run answers how to put it back in place of an undo', async () => {
  const note = 'The item is retired, so it cannot go straight back on the run: bring it back with retire_gear (retired false), then tag the run again.';
  const { handler } = setup({
    tagReply: {
      changed: true,
      run_id: RUN_ID,
      tagged: false,
      gear: { ...SHOE, retired: true, retired_at: '2031-03-05' },
      run_gear_ids: [],
      undo: null,
      undo_note: note,
    },
  });
  const result = (await call(handler, 'tag_run_gear', { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID, tagged: false })).result;
  assertEquals(result.structuredContent.undo, null);
  assertStringIncludes(result.content[0].text, note);
  assert(!result.content[0].text.includes('To undo, send'));
  assertStringIncludes(await Deno.readTextFile(MIGRATION), `'${note}'`);
});

Deno.test('gearView never reports a target passed when none is set', () => {
  const view = gearView({ ...SHOE, target_distance_m: null });
  assertEquals([view.target_distance_km, view.past_target], [null, false]);
  assertEquals(gearView({ ...SHOE, total_distance_m: 799_999 }).past_target, false);
});

Deno.test('add_gear passes the item through and needs the runner\'s yes and a request_id', async () => {
  const item = { request_id: 'req-00000001', runner_agreed: true, kind: 'bike', name: 'Gravel', target_distance_m: 5_000_000 };
  const { handler, calls } = setup();
  const result = (await call(handler, 'add_gear', item)).result;
  assertEquals(calls, [{ dep: 'add', token: TOKEN, args: [item] }]);
  assertStringIncludes(result.content[0].text, 'Added.');
  assertEquals(result.structuredContent.repeated, false);

  for (const bad of [
    { ...item, runner_agreed: false },
    { ...item, request_id: undefined },
    { ...item, kind: 'skates' },
    { ...item, name: '' },
    { ...item, notes: 'x' },
    { ...item, is_default: true },
    { ...item, owner_id: GEAR_ID },
    { ...item, target_distance_m: GEAR_MAX_TARGET_M + 1 },
    { ...item, purchased_at: 'last spring' },
  ]) {
    const refusal = setup();
    const body = await call(refusal.handler, 'add_gear', bad);
    assert(body.error !== undefined || body.result.isError === true, JSON.stringify(bad));
    assertEquals(refusal.calls, [], JSON.stringify(bad));
  }
});

Deno.test('retire_gear and tag_run_gear pass one item through and hand back the undo', async () => {
  const retire = setup();
  const retired = (await call(retire.handler, 'retire_gear', { runner_agreed: true, gear_id: GEAR_ID })).result;
  assertEquals(retire.calls, [{ dep: 'retire', token: TOKEN, args: [{ runner_agreed: true, gear_id: GEAR_ID }] }]);
  assertEquals(retired.structuredContent.undo, { gear_id: GEAR_ID, retired: false });
  assertStringIncludes(retired.content[0].text, 'To undo');

  const tag = setup();
  const args = { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID };
  const tagged = (await call(tag.handler, 'tag_run_gear', args)).result;
  assertEquals(tag.calls, [{ dep: 'tagRun', token: TOKEN, args: [args] }]);
  assertEquals([tagged.structuredContent.gear.total_distance_m, tagged.structuredContent.gear.run_count], [822_345, 92]);
  assertEquals(tagged.structuredContent.undo, { run_id: RUN_ID, gear_id: GEAR_ID, tagged: false });

  for (const [name, bad] of [
    ['retire_gear', { gear_id: GEAR_ID }],
    ['retire_gear', { runner_agreed: true, gear_id: 'all' }],
    ['retire_gear', { runner_agreed: true, gear_id: GEAR_ID, delete: true }],
    ['tag_run_gear', { runner_agreed: true, gear_id: GEAR_ID }],
    ['tag_run_gear', { runner_agreed: true, run_id: [RUN_ID], gear_id: GEAR_ID }],
    ['tag_run_gear', { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID, user_id: GEAR_ID }],
  ] as const) {
    const refusal = setup();
    const body = await call(refusal.handler, name, bad);
    assert(body.error !== undefined || body.result.isError === true, JSON.stringify(bad));
    assertEquals(refusal.calls, [], JSON.stringify(bad));
  }
});

Deno.test('a refusal the database raised reaches the assistant as a tool error; anything else is not dressed up', async () => {
  const invalid = setup({ fails: new TrainingWriteError('MCPV1', 'That item is retired.') });
  const result = (await call(invalid.handler, 'tag_run_gear', { runner_agreed: true, run_id: RUN_ID, gear_id: GEAR_ID })).result;
  assertEquals(result.isError, true);
  assertEquals(result.content[0].text, 'Nothing was changed: That item is retired.');

  assertEquals(gearErrorText(new TrainingWriteError('MCPF1', 'off')), 'off');
  assertEquals(gearErrorText(new TrainingWriteError('MCPL1', 'cap')), 'cap');
  assertEquals(gearErrorText(new Error('gear_add_failed')), null);

  const broken = setup({ fails: new Error('gear_retire_failed') });
  const body = await call(broken.handler, 'retire_gear', { runner_agreed: true, gear_id: GEAR_ID });
  assert(!JSON.stringify(body).includes('Nothing was changed'));
});

Deno.test('the bounds the tools state are the ones the migration enforces', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `c_changes_a_day constant integer := ${GEAR_CHANGES_A_DAY};`);
  assertStringIncludes(sql, `c_max_target_m constant bigint := ${GEAR_MAX_TARGET_M};`);
  assertStringIncludes(sql, `not in (${GEAR_KINDS.map((k) => `'${k}'`).join(', ')})`);
  for (const fn of ['mcp_list_gear()', 'mcp_add_gear(jsonb)', 'mcp_retire_gear(jsonb)', 'mcp_tag_run_gear(jsonb)']) {
    assertStringIncludes(sql, `revoke execute on function public.${fn} from public, anon, authenticated;`);
    assertStringIncludes(sql, `grant execute on function public.${fn} to mcp_connector, service_role;`);
  }
  assertEquals(sql.match(/v_uid uuid := private\.mcp_gear_edit_caller\(\);/g)?.length, 2, 'retire and tag ask the edit switch');
});
