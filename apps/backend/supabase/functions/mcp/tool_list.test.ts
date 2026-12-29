/// integrations/claude/tools.json is the list the owner copies tool names from
/// for the directory listing, so it must be what the server serves: every
/// tool, its title, its hints and the flags it needs. The script that writes
/// the file checks the rest of it without a server (`--check`).

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { buildList, criteriaProblems } from '../../../../../scripts/gen_claude_tool_list.mjs';
import { servedToolList } from './test_tool_list.ts';
import { TOOL_FLAGS } from './tool_flags.ts';

const read = async (path: string) => JSON.parse(await Deno.readTextFile(new URL(`../../../../../${path}`, import.meta.url)));

Deno.test('tools.json lists what the server serves', async () => {
  const served = await servedToolList();
  const committed = await read('integrations/claude/tools.json');
  const expected = buildList(served, await read('apps/backend/ops/prod_config.json'));
  assertEquals(
    committed,
    JSON.parse(JSON.stringify(expected)),
    'run `node scripts/gen_claude_tool_list.mjs` from the repo root and commit integrations/claude/tools.json and TOOLS.md',
  );
  assertEquals(criteriaProblems(expected.tools), []);
});

Deno.test('each tool is found under the flags it needs, and every flag gates something', async () => {
  const served = await servedToolList();
  const byName = new Map(served.map((t) => [t.name, t.flags]));
  assertEquals(byName.get('list_recent_runs'), []);
  assertEquals(byName.get('log_food'), ['food_log', 'food_write']);
  assertEquals(byName.get('set_goals'), ['goal_write']);
  const used = new Set(served.flatMap((t) => t.flags));
  for (const flag of TOOL_FLAGS) assert(used.has(flag), `no tool needs ${flag}, so the list cannot say what it turns on`);
});
