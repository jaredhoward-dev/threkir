import { assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, parseToolFlags, TOOL_FLAGS, toolFlagsKey } from './tool_flags.ts';

Deno.test('every known flag is off when the body is not an object', () => {
  for (const body of [null, undefined, 'true', true, 1, [], [true]]) {
    assertEquals(parseToolFlags(body), { food_log: false, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: false, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false });
  }
  assertEquals(NO_TOOL_FLAGS, { food_log: false, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: false, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false });
});

Deno.test('only a literal true under a known key turns a flag on, and unknown keys are dropped', () => {
  assertEquals(
    parseToolFlags({ food_log: true, plan_write: 'true', other_gate: true }),
    { food_log: true, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: false, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false },
  );
  assertEquals(parseToolFlags({ plan_write: true }), { food_log: false, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: true, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false });
  assertEquals(parseToolFlags({ food_log: false, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: false, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false }), { food_log: false, food_write: false, gear: false, gear_edit: false, goal_write: false, gym_log_write: false, gym_write: false, own_data_write: false, plan_upkeep: false, plan_write: false, race_write: false, run_notes: false, saved_meals: false, saved_routes: false, settings: false, training_load_read: false, training_write: false, water_write: false });
});

Deno.test('the variant key tells every combination apart', () => {
  const keys = new Set<string>();
  for (let mask = 0; mask < 1 << TOOL_FLAGS.length; mask++) {
    const flags = Object.fromEntries(TOOL_FLAGS.map((f, i) => [f, (mask & (1 << i)) !== 0]));
    keys.add(toolFlagsKey(parseToolFlags(flags)));
  }
  assertEquals(keys.size, 1 << TOOL_FLAGS.length);
});

/// Every function's newest definition across the migrations, by qualified name:
/// a later migration replaces an earlier one's body.
async function latestDefinitions(): Promise<Map<string, string>> {
  const dir = new URL('../../migrations/', import.meta.url);
  const names = [];
  for await (const e of Deno.readDir(dir)) if (e.isFile && e.name.endsWith('.sql')) names.push(e.name);
  const latest = new Map<string, string>();
  for (const name of names.sort()) {
    const sql = (await Deno.readTextFile(new URL(name, dir))).replace(/--[^\n]*/g, '');
    for (const m of sql.matchAll(/create or replace function ((?:public|private)\.\w+)\s*\([\s\S]*?as \$\$([\s\S]*?)\$\$;/gi)) {
      latest.set(m[1].toLowerCase(), m[2]);
    }
  }
  return latest;
}

const DEFINITIONS = await latestDefinitions();

function definition(name: string): string {
  const body = DEFINITIONS.get(name);
  if (body === undefined) throw new Error(`no migration defines ${name}()`);
  return body;
}

Deno.test('the TS flag list matches the keys mcp_tool_flags() answers', () => {
  const body = definition('public.mcp_tool_flags');
  const keys = [...body.matchAll(/\('([a-z_]+)', 'mcp_\1'\)/g)].map((m) => m[1]).sort();
  assertEquals(keys, [...TOOL_FLAGS].sort());
});

Deno.test('the function reads every flag in one call', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertEquals([...index.matchAll(/rpc\('mcp_[a-z_]*(enabled|flags)'/g)].map((m) => m[0]), ["rpc('mcp_tool_flags'"]);
});

Deno.test('tools/list and every gate ask the one shared check about the token\'s own account', () => {
  assertStringIncludes(definition('public.mcp_tool_flags'), 'private.feature_flag_on_for(n.flag, auth.uid())');
  for (const f of TOOL_FLAGS) {
    assertEquals(
      definition(`private.mcp_${f}_enabled`).trim(),
      `select private.feature_flag_on_for('mcp_${f}', auth.uid());`,
      `private.mcp_${f}_enabled`,
    );
  }
  // No connector function reads the switches table itself.
  const direct = [...DEFINITIONS].filter(([name, body]) => /\.mcp_/.test(name) && body.includes('feature_flags')).map(([name]) => name);
  assertEquals(direct, []);
});

Deno.test('one handler serves a tester the gated tools and a non-tester none, whatever the order', async () => {
  const testers = new Set(['tester']);
  const sub = (token: string) => JSON.parse(atob(token.split('.')[1])).sub as string;
  const gymWrites = {} as McpDeps['gymWrites'];
  const handler = makeMcpHandler(
    testDeps({ gymWrites, readToolFlags: (token) => Promise.resolve(parseToolFlags({ gym_write: testers.has(sub(token)) })) }),
  );
  const lists = async (user: string) => {
    const token = `${btoa('{"alg":"ES256"}')}.${btoa(JSON.stringify({ sub: user, client_id: 'c1', exp: 4_000_000_000, role: 'mcp_connector' }))}.sig`
      .replace(/=/g, '');
    const res = await handler(
      new Request(TEST_RESOURCE, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json, text/event-stream',
          'MCP-Protocol-Version': '2025-06-18',
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
      }),
    );
    assertEquals(res.status, 200);
    const text = await res.text();
    const data = text.split('\n').find((l) => l.startsWith('data: '));
    const tools = JSON.parse(data ? data.slice(6) : text).result.tools as Array<{ name: string }>;
    return tools.some((t) => t.name === 'create_gym_routine');
  };
  assertEquals(await lists('tester'), true);
  assertEquals(await lists('other'), false);
  assertEquals(await lists('tester'), true);
  testers.delete('tester');
  assertEquals(await lists('tester'), false, 'taken off the list, on the same token');
});
