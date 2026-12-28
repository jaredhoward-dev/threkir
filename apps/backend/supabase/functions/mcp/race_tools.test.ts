import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { type DraftReply, draftResult, reasonText, saveResult, undoResult } from './plan_change_tools.ts';
import { RACE_SEARCH_MOST, RACE_TEXT_NOTICE, type RaceDeps, raceSearchResult } from './race_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';
import { TrainingWriteError } from './training_writes.ts';

const DRAFT_ID = '5b000000-0000-4000-8000-0000000000d1';
const PLAN_ID = '5b000000-0000-4000-8000-000000000001';

const draft = (o: Partial<DraftReply> = {}): DraftReply => ({
  draft_id: DRAFT_ID,
  expires_at: '2031-03-05T00:00:00Z',
  plan_id: PLAN_ID,
  verdict: 'ok',
  reasons: [],
  changes: [],
  goal: { distance_m: 10000, before_s: 3000, after_s: 2700, paces_from_recent_5k: false },
  written_by: 'runner',
  hidden_activities: 0,
  has_coach: false,
  coach_can_be_sent_it: false,
  replaces_request: false,
  ...o,
});

Deno.test('a goal time change is said first, with what happens to the paces', () => {
  const { text, body } = draftResult(draft());
  assertStringIncludes(text, '- Goal time for 10 km: 50:00 becomes 45:00. The paces of the workouts still to come follow it.');
  assertStringIncludes(text, `save draft ${DRAFT_ID} only after they say yes`);
  assertEquals(body.goal, draft().goal);
  const five = draftResult(draft({ goal: { distance_m: 42195, before_s: null, after_s: 12600, paces_from_recent_5k: true } }));
  assertStringIncludes(five.text, 'Goal time for 42.2 km: none becomes 3:30:00. The paces stay as they are');
});

Deno.test('saving and undoing say the goal time too', () => {
  const goal = draft().goal;
  const saved = saveResult({ outcome: 'saved', change_id: DRAFT_ID, plan_id: PLAN_ID, repeated: false, undone: false, changes: [], goal, written_by: 'runner', coach_told: false });
  assertStringIncludes(saved.text, '50:00 becomes 45:00');
  const sent = saveResult({ outcome: 'sent_to_coach', change_id: null, plan_id: PLAN_ID, repeated: false, undone: false, changes: [], goal, written_by: 'runner', coach_told: true });
  assertStringIncludes(sent.text, 'Sent to the coach to approve. The plan has not changed yet');
  assertEquals(sent.body.goal, goal);
  const undone = undoResult({ change_id: DRAFT_ID, plan_id: PLAN_ID, written_by: 'runner', changes: [], goal: { ...goal!, before_s: 2700, after_s: 3000 } });
  assertStringIncludes(undone.text, '45:00 becomes 50:00');
});

Deno.test('a heavy race week is worded as the runner\'s choice', () => {
  const text = reasonText({ code: 'race_week_load', level: 'confirm', week: 3, week_start: '2031-03-03' });
  assertStringIncludes(text, 'week 3 (from 2031-03-03)');
  assertStringIncludes(text, 'the runner decides');
});

Deno.test('a search quotes organisers\' text as theirs and says when more match', () => {
  const race = { name: 'Harbour "Fast" 10K', date: '2031-03-09', distance_m: 10000, place: 'Testville, VA', verified: false };
  const { text, body } = raceSearchResult({ races: [race], more_exist: true });
  assertStringIncludes(text, `- 2031-03-09: "Harbour 'Fast' 10K", 10 km, "Testville, VA" (not verified)`);
  assertStringIncludes(text, 'More races match');
  assertStringIncludes(text, RACE_TEXT_NOTICE);
  assertEquals(body.more_exist, true);
  assertStringIncludes(raceSearchResult({ races: [], more_exist: false }).text, 'does not hold every race');
});

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

async function rpc(flags: Partial<ToolFlags>, races: Partial<RaceDeps>, method: string, params?: unknown) {
  const handler = makeMcpHandler(testDeps({
    races: races as RaceDeps,
    planChanges: {} as McpDeps['planChanges'],
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, ...flags }),
  }));
  const res = await handler(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, ...(params ? { params } : {}) }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}

const tools = async (flags: Partial<ToolFlags>) => {
  const list = (await rpc(flags, {}, 'tools/list')).result.tools as Array<{ name: string; inputSchema: unknown }>;
  return new Map(list.map((t) => [t.name, JSON.stringify(t.inputSchema)]));
};

Deno.test('the search needs the race switch, and drafting needs the switch that saves as well', async () => {
  const races = ['search_race_calendar', 'draft_race_change'];
  const served = async (flags: Partial<ToolFlags>) => {
    const t = await tools(flags);
    return races.filter((n) => t.has(n));
  };
  assertEquals(await served({}), []);
  assertEquals(await served({ training_write: true }), []);
  assertEquals(await served({ race_write: true }), ['search_race_calendar']);
  assertEquals(await served({ race_write: true, training_write: true }), races);
  assertStringIncludes((await tools({ training_write: true })).get('draft_plan_change')!, 'A race is added in the app.');
  assertStringIncludes((await tools({ race_write: true, training_write: true })).get('draft_plan_change')!, 'A race is added with draft_race_change.');
});

Deno.test('a draft passes the change on as given, and a refusal comes back in words', async () => {
  const on = { race_write: true, training_write: true };
  const seen: unknown[] = [];
  const call = (deps: Partial<RaceDeps>, args: unknown) => rpc(on, deps, 'tools/call', { name: 'draft_race_change', arguments: args });
  const change = { op: 'set_goal_time', goal_time_s: 2700 };
  const ok = await call({ draft: (_t, ...a) => (seen.push(a), Promise.resolve(draft())) }, { change, plan_id: PLAN_ID });
  assertEquals(seen, [[change, PLAN_ID]]);
  assertEquals(ok.result.structuredContent.draft_id, DRAFT_ID);
  const refused = await call({ draft: () => Promise.reject(new TrainingWriteError('MCPV1', 'It has to be built again.')) }, { change });
  assertEquals(refused.result.isError, true);
  assertEquals(refused.result.content[0].text, 'Nothing was drafted: It has to be built again.');
  const extra = await call({ draft: () => Promise.reject(new Error('reached')) }, { change: { ...change, pace_sec_per_km: 200 } });
  assertStringIncludes(JSON.stringify(extra), 'change.pace_sec_per_km');
});

Deno.test('a search passes only what was asked for, within the cap', async () => {
  const seen: unknown[] = [];
  const call = (args: unknown) =>
    rpc({ race_write: true }, { search: (_t, s) => (seen.push(s), Promise.resolve({ races: [], more_exist: false })) }, 'tools/call', {
      name: 'search_race_calendar',
      arguments: args,
    });
  await call({ place: 'VA', distance: '10k' });
  assertEquals(seen, [{ place: 'VA', distance: '10k' }]);
  const over = await call({ limit: RACE_SEARCH_MOST + 1 });
  assert(over.error !== undefined || over.result.isError === true);
  assertEquals(seen.length, 1);
});
