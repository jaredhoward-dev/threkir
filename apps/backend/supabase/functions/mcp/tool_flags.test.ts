import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { NO_TOOL_FLAGS, parseToolFlags, TOOL_FLAGS, toolFlagsKey } from './tool_flags.ts';

Deno.test('every known flag is off when the body is not an object', () => {
  for (const body of [null, undefined, 'true', true, 1, [], [true]]) {
    assertEquals(parseToolFlags(body), { food_log: false, food_write: false, goal_write: false, gym_write: false, plan_write: false, training_write: false });
  }
  assertEquals(NO_TOOL_FLAGS, { food_log: false, food_write: false, goal_write: false, gym_write: false, plan_write: false, training_write: false });
});

Deno.test('only a literal true under a known key turns a flag on, and unknown keys are dropped', () => {
  assertEquals(
    parseToolFlags({ food_log: true, plan_write: 'true', other_gate: true }),
    { food_log: true, food_write: false, goal_write: false, gym_write: false, plan_write: false, training_write: false },
  );
  assertEquals(parseToolFlags({ plan_write: true }), { food_log: false, food_write: false, goal_write: false, gym_write: false, plan_write: true, training_write: false });
  assertEquals(parseToolFlags({ food_log: 1, plan_write: null }), { food_log: false, food_write: false, goal_write: false, gym_write: false, plan_write: false, training_write: false });
});

Deno.test('the variant key tells every combination apart', () => {
  const keys = new Set<string>();
  for (let mask = 0; mask < 1 << TOOL_FLAGS.length; mask++) {
    const flags = Object.fromEntries(TOOL_FLAGS.map((f, i) => [f, (mask & (1 << i)) !== 0]));
    keys.add(toolFlagsKey(parseToolFlags(flags)));
  }
  assertEquals(keys.size, 1 << TOOL_FLAGS.length);
});

const DEFINITION = 'create or replace function public.mcp_tool_flags()';

/// The newest migration that (re)defines the function, since a new gate
/// redefines it with one more row.
async function latestDefinition(): Promise<string> {
  const dir = new URL('../../migrations/', import.meta.url);
  const names = [];
  for await (const e of Deno.readDir(dir)) if (e.isFile && e.name.endsWith('.sql')) names.push(e.name);
  for (const name of names.sort().reverse()) {
    const sql = await Deno.readTextFile(new URL(name, dir));
    const at = sql.indexOf(DEFINITION);
    if (at >= 0) return sql.slice(at, sql.indexOf('$$;', at));
  }
  throw new Error('no migration defines public.mcp_tool_flags()');
}

Deno.test('the TS flag list matches the keys mcp_tool_flags() answers', async () => {
  const body = await latestDefinition();
  const keys = [...body.matchAll(/\('([a-z_]+)', 'mcp_\1'\)/g)].map((m) => m[1]).sort();
  assertEquals(keys, [...TOOL_FLAGS].sort());
});

Deno.test('the function reads every flag in one call', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertEquals([...index.matchAll(/rpc\('mcp_[a-z_]*(enabled|flags)'/g)].map((m) => m[0]), ["rpc('mcp_tool_flags'"]);
});
