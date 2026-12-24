import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler } from './handler.ts';
import {
  ROUTE_CHANGES_A_DAY,
  ROUTE_NAME_MAX,
  ROUTE_NAME_WITHHELD_NOTE,
  ROUTE_TEXT_NOTICE,
  type SavedRouteDeps,
  savedRouteErrorText,
  type SavedRouteRow,
} from './saved_route_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';
import { TrainingWriteError, trainingWriteFailure } from './training_writes.ts';

const MIGRATION = new URL('../../migrations/20280427100000_mcp_saved_routes.sql', import.meta.url);
const ROUTE_ID = '3d180000-0000-4000-8000-000000000a01';
const RUN_ID = '3d180000-0000-4000-8000-000000000b01';
const RENAME = { runner_agreed: true, route_id: ROUTE_ID, name: 'Canal loop' };
const LINK = { runner_agreed: true, run_id: RUN_ID, route_id: ROUTE_ID };

const ROUTE: SavedRouteRow = {
  route_id: ROUTE_ID,
  name: 'River loop',
  distance_m: 5000,
};

/// What a function would add if it returned the whole row: none of it may
/// reach a reply.
const REST_OF_ROW = {
  waypoints: [{ lat: 47.3712, lng: 8.5412 }],
  start_point: 'SRID=4326;POINT(8.5412 47.3712)',
  geom: '0102000020E6100000',
  bbox: [8.5412, 47.3712, 8.5512, 47.3812],
  slug: 'at-47-3712',
  description: 'Starts at 47.3712, 8.5412',
  tags: ['zurich'],
  elevation_m: 82,
  climb_m: 82,
  surface: 'trail',
  runs_linked: 2,
  details_withheld: false,
  some_runs_not_included: true,
};
const NOT_SHARED = /47[.-]|8\.5|waypoint|lat|lng|geom|point|bbox|slug|zurich|"description"|"tags"|elevation|climb_m|surface|runs_linked|some_runs/i;

function setup(o: { flags?: Partial<ToolFlags>; row?: Partial<SavedRouteRow>; none?: boolean; fail?: Error; unchanged?: boolean } = {}) {
  const calls: Array<{ dep: string; token: string; args?: unknown }> = [];
  const route = { ...ROUTE, ...REST_OF_ROW, ...o.row } as SavedRouteRow;
  const reply = <T>(dep: string, token: string, args: unknown, body: T): Promise<T> => {
    calls.push({ dep, token, args });
    return o.fail ? Promise.reject(o.fail) : Promise.resolve({ ...body, ...REST_OF_ROW });
  };
  const savedRoutes: SavedRouteDeps = {
    list: (token) =>
      reply('list', token, undefined, { routes: o.none ? [] : [route], truncated: false }),
    rename: (token, change) =>
      reply('rename', token, change, {
        changed: !o.unchanged,
        route,
        undo: o.unchanged ? null : { route_id: ROUTE_ID, name: 'River loop', ...REST_OF_ROW },
      }),
    linkRun: (token, change) =>
      reply('link', token, change, {
        changed: !o.unchanged,
        run_id: RUN_ID,
        linked: true,
        route,
        undo: o.unchanged ? null : { run_id: RUN_ID, route_id: ROUTE_ID, linked: false, ...REST_OF_ROW },
      }),
  };
  const handler = makeMcpHandler(
    testDeps({ savedRoutes, readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, ...(o.flags ?? { saved_routes: true }) }) }),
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

const TOOLS = ['link_run_to_route', 'list_saved_routes', 'rename_route'];

Deno.test('the three tools are served only on their own flag', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await names({ saved_routes: true }), TOOLS);
  assertEquals(await names({ training_write: true, training_load_read: true, plan_upkeep: true }), []);
});

Deno.test('no reply, changed, unchanged or refused, carries any part of where a route is, or the rest of its row', async () => {
  const refusals = ['MCPV1', 'MCPF1', 'MCPL1'].map((code) => new TrainingWriteError(code, 'Refused.'));
  const setups = [
    {},
    { unchanged: true },
    { row: { name: null } },
    ...refusals.map((fail) => ({ fail })),
    // A fault as index.ts turns it into an error.
    { fail: trainingWriteFailure({ code: '23514', message: 'Failing row contains (47.3712, 8.5412)' }, 'saved_route_rename_failed') },
  ];
  for (const o of setups) {
    for (const [name, args] of [['list_saved_routes', {}], ['rename_route', RENAME], ['link_run_to_route', LINK]] as const) {
      const { handler, calls } = setup(o);
      const res = await call(handler, name, args);
      assertEquals(calls.length, 1, `${name} was reached`);
      const said = JSON.stringify(res.error ?? res.result);
      assert(!NOT_SHARED.test(said), `${name} with ${JSON.stringify(o)} said ${said}`);
    }
  }
});

Deno.test('list_saved_routes gives each route, and says why a name is missing', async () => {
  const one = (await call(setup().handler, 'list_saved_routes')).result;
  assertEquals(one.structuredContent, { routes: [ROUTE], truncated: false, notice: ROUTE_TEXT_NOTICE });
  assertEquals(JSON.parse(one.content[0].text), one.structuredContent);

  const held = (await call(setup({ row: { name: null } }).handler, 'list_saved_routes')).result.structuredContent;
  assertEquals([held.routes[0].name, held.names_note], [null, ROUTE_NAME_WITHHELD_NOTE]);

  const none = (await call(setup({ none: true }).handler, 'list_saved_routes')).result;
  assertStringIncludes(none.content[0].text, 'no saved routes of their own');
});

Deno.test('a reply has these keys and no other: a route is its id, name and distance', async () => {
  const route = ['distance_m', 'name', 'route_id'];
  const expected = {
    list_saved_routes: { args: {}, keys: ['names_note', 'notice', 'routes', 'truncated'], undo: null },
    rename_route: { args: RENAME, keys: ['changed', 'route', 'undo'], undo: ['name', 'route_id'] },
    link_run_to_route: { args: LINK, keys: ['changed', 'linked', 'route', 'run_id', 'undo'], undo: ['linked', 'route_id', 'run_id'] },
  };
  for (const [name, { args, keys, undo }] of Object.entries(expected)) {
    const { content, structuredContent } = (await call(setup({ row: { name: null } }).handler, name, args)).result;
    const inText = JSON.parse(content[0].text.slice(content[0].text.indexOf('{')));
    assertEquals(inText, structuredContent, `${name} says the same in its text`);
    assertEquals(Object.keys(structuredContent).sort(), keys, name);
    for (const r of structuredContent.routes ?? [structuredContent.route]) assertEquals(Object.keys(r).sort(), route, `${name}: a route`);
    if (undo) assertEquals(Object.keys(structuredContent.undo).sort(), undo, `${name}: the undo`);
  }
});

Deno.test('the writes pass the change on unchanged and answer with the undo', async () => {
  const { handler, calls } = setup();
  const renamed = (await call(handler, 'rename_route', RENAME)).result;
  assertEquals(renamed.structuredContent.undo, { route_id: ROUTE_ID, name: 'River loop' });
  assertStringIncludes(renamed.content[0].text, 'Renamed.');
  const linked = (await call(handler, 'link_run_to_route', { ...LINK, linked: false })).result;
  assertEquals(linked.structuredContent.undo, { run_id: RUN_ID, route_id: ROUTE_ID, linked: false });
  assertEquals(calls.map((c) => [c.dep, c.token, c.args]), [['rename', TOKEN, RENAME], ['link', TOKEN, { ...LINK, linked: false }]]);
  const same = setup({ unchanged: true }).handler;
  assertStringIncludes((await call(same, 'rename_route', RENAME)).result.content[0].text, 'Nothing changed');
  assertStringIncludes((await call(same, 'link_run_to_route', LINK)).result.content[0].text, 'Nothing changed');
});

Deno.test('a change the runner did not agree to, or with a field too many, is refused before the database', async () => {
  const { handler, calls } = setup();
  const { runner_agreed: _r, ...unasked } = RENAME;
  const { runner_agreed: _l, ...unaskedLink } = LINK;
  for (const args of [unasked, { ...RENAME, runner_agreed: false }, { ...RENAME, is_public: true }, { ...RENAME, name: '' }, { ...RENAME, name: 'x'.repeat(ROUTE_NAME_MAX + 1) }, { ...RENAME, route_id: 'x' }]) {
    refusedText(await call(handler, 'rename_route', args));
  }
  for (const args of [unaskedLink, { ...LINK, is_public: true }, { ...LINK, run_id: 'x' }, { ...LINK, linked: 'no' }]) {
    refusedText(await call(handler, 'link_run_to_route', args));
  }
  assertEquals(calls, []);
});

Deno.test('a refusal the functions raised is worded for the runner, and a fault is not', () => {
  assertEquals(savedRouteErrorText(new TrainingWriteError('MCPV1', 'No.')), 'Nothing was changed: No.');
  assertEquals(savedRouteErrorText(new TrainingWriteError('MCPF1', 'Off.')), 'Off.');
  assertEquals(savedRouteErrorText(new TrainingWriteError('MCPL1', 'Later.')), 'Later.');
  assertEquals(savedRouteErrorText(new Error('boom')), null);
});

Deno.test('the bounds and the level the tool text gives are the ones the functions hold', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  assertStringIncludes(sql, `c_changes_a_day constant integer := ${ROUTE_CHANGES_A_DAY};`);
  assertStringIncludes(sql, `not between 1 and ${ROUTE_NAME_MAX}`);
  const check = sql.slice(sql.indexOf('function private.mcp_saved_routes_check_change('));
  assertStringIncludes(check.slice(0, check.indexOf('\n$$;')), "private.mcp_require_level('edit')");
  for (const fn of ['mcp_rename_saved_route', 'mcp_link_run_to_route']) {
    const body = sql.slice(sql.indexOf(`function public.${fn}(`));
    assertStringIncludes(body.slice(0, body.indexOf('\n$$;')), 'perform private.mcp_saved_routes_check_change(v_uid, payload,');
  }
});
