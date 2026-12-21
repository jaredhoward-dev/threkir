import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { NUTRITION_CONSENT_ERROR } from './nutrition.ts';
import { type NutritionTargetsRow, targetsReply } from './nutrition_targets.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const BUDGET = { target: 2442, eaten_at_least: 500, left: 1942, left_at_most: 1942, entries_missing: 0 };

const ROW: NutritionTargetsRow = {
  date: '2026-12-18',
  time_zone: 'America/New_York',
  source: 'body_metrics',
  targets: {
    calories: BUDGET,
    protein_g: { target: 108, eaten_at_least: 20, left: null, left_at_most: 88, entries_missing: 1 },
    carbs_g: { target: 320, eaten_at_least: 80, left: 240, left_at_most: 240, entries_missing: 0 },
    fat_g: { target: 81, eaten_at_least: 9, left: 72, left_at_most: 72, entries_missing: 0 },
  },
  unknown: [{ value: 'protein_g.left', reason: 'entries_without_value', entries: 1 }],
  hidden_activities: 0,
  entry_count: 2,
  estimated_entries: 1,
};

Deno.test('the reply is the database\'s answer with notes on what is unknown', () => {
  const r = targetsReply(ROW);
  assertEquals(r.targets, ROW.targets);
  assertEquals(r.notes.length, 2);
  assertStringIncludes(r.notes[0], '"left_at_most"');
  assertStringIncludes(r.notes[1], 'estimates');
});

Deno.test('no targets names what is missing and forbids inventing one', () => {
  const r = targetsReply({
    ...ROW,
    source: null,
    targets: null,
    unknown: [{ value: 'targets', reason: 'weight' }, { value: 'targets', reason: 'date_of_birth' }],
  });
  assertStringIncludes(r.notes[0], 'their weight, their date of birth');
  assertStringIncludes(r.notes[0], 'Do not make a target up');
});

Deno.test('hidden activities are named only where they understate the target', () => {
  const hidden = targetsReply({ ...ROW, hidden_activities: 2 });
  assertStringIncludes(hidden.notes.join(' '), 'This target leaves out 2 activities');
  assertEquals(hidden.leaves_out_hidden_activities, true);
  assertEquals(targetsReply(ROW).leaves_out_hidden_activities, false);
  const planned = targetsReply({ ...ROW, source: 'nutrition_plan', hidden_activities: 2 });
  assert(!planned.notes.join(' ').includes('leaves out'));
  assertEquals(planned.leaves_out_hidden_activities, false);
});

Deno.test('a macro the plan does not set is said to be unset, not zero', () => {
  const r = targetsReply({
    ...ROW,
    source: 'nutrition_plan',
    targets: { ...ROW.targets!, carbs_g: null },
    unknown: [{ value: 'carbs_g.target', reason: 'not_in_nutrition_plan' }],
  });
  assertStringIncludes(r.notes.join(' '), 'sets no target');
});

const NOW = Date.parse('2026-12-18T12:00:00Z');
const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256' })}.${enc({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;
const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';

async function call(
  args: Record<string, unknown>,
  o: { consent?: boolean; row?: NutritionTargetsRow | null; water?: { drunk_ml: number | null } | null } = {},
) {
  const reads: unknown[] = [];
  const none = () => Promise.resolve([]);
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    listRecentRuns: none,
    hiddenRunCounts: none,
    markedDoneWorkouts: none,
    handEnteredRuns: () => Promise.resolve(new Set<string>()),
    getRun: () => Promise.resolve(null),
    getRunLaps: none,
    readTrainingPrefs: () => Promise.resolve({ week_start_day: 'monday', time_zone: 'America/New_York' }),
    listPlans: none,
    listPlanWorkouts: none,
    listPersonalRecords: none,
    listWorkoutSessions: none,
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: none,
    getSessionPlan: () => Promise.resolve(null),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, food_log: true }),
    nutrition: {
      readHealthConsent: () => Promise.resolve(o.consent ?? true),
      listFoodLog: none,
      readNutritionTargets: (token, day) => {
        reads.push([token, day]);
        return Promise.resolve(o.row === undefined ? ROW : o.row);
      },
      readWaterIntake: (token, day) => {
        reads.push(['water', token, day]);
        return Promise.resolve(o.water === undefined ? { drunk_ml: 750 } : o.water);
      },
    },
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    now: () => NOW,
  };
  const res = await makeMcpHandler(deps)(
    new Request(RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'get_nutrition_targets', arguments: args } }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return { result: JSON.parse(data ? data.slice(6) : text).result, reads };
}

Deno.test('get_nutrition_targets asks the database for the runner\'s own day and passes only its answer on', async () => {
  const { result, reads } = await call({});
  assertEquals(reads, [[TOKEN, '2026-12-18'], ['water', TOKEN, '2026-12-18']]);
  assertEquals(result.structuredContent.targets.calories, BUDGET);
  assertEquals(result.structuredContent.water, { drunk_ml: 750 });
  assert(!/weight_kg|height_cm|age_years|"sex"/.test(JSON.stringify(result)), 'no body metric in the reply');
  assert(!(await call({ date: '2026-12-19' })).result.isError, 'tomorrow is allowed');
  for (const date of ['2026-12-20', '2026-02-30']) {
    const bad = await call({ date });
    assertEquals([bad.result.isError, bad.reads], [true, []]);
  }
});

Deno.test('without health-data consent get_nutrition_targets reads nothing, and a withheld answer says why', async () => {
  const { result, reads } = await call({}, { consent: false });
  assertEquals([result.isError, result.content[0].text, reads], [true, NUTRITION_CONSENT_ERROR, []]);
  const withheld = await call({}, { row: null });
  assertEquals([withheld.result.isError, withheld.result.content[0].text], [true, NUTRITION_CONSENT_ERROR]);
});

Deno.test('water comes back beside the targets, null when none was logged or the database withholds it', async () => {
  assertEquals((await call({}, { water: { drunk_ml: null } })).result.structuredContent.water, { drunk_ml: null });
  assertEquals((await call({}, { water: null })).result.structuredContent.water, { drunk_ml: null });
  const { result, reads } = await call({}, { row: null });
  assertEquals([result.isError, reads.length], [true, 1]);
});

Deno.test('the read goes to mcp_nutrition_targets with the day only, never a window', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assertStringIncludes(index, "rpc('mcp_nutrition_targets', { p_day: day })");
  assertStringIncludes(index, "rpc('mcp_water_intake', { p_day: day })");
  assert(!index.includes('mcp_nutrition_inputs'));
});
