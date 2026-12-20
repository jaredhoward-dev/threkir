import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { EXCLUDED_RUN_SOURCES } from './lib.ts';
import { daySummary, type FoodLogRow, NUTRITION_CONSENT_ERROR } from './nutrition.ts';
import {
  ACTIVITY_FACTORS,
  computeNutritionTargets,
  dayTargets,
  GOAL_KCAL_DELTA,
  type NutritionInputs,
  SESSION_DISCIPLINE_RULES,
  targetsReply,
} from './nutrition_targets.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const WEB = '../../../../web/src/lib/';
const read = (path: string) => Deno.readTextFile(new URL(path, import.meta.url));

const INPUTS: NutritionInputs = {
  weight_kg: 60,
  height_cm: 170,
  age_years: 36,
  sex: 'female',
  activity_level: 'light',
  goal: 'maintain',
  run_distances_m: [10000],
  hidden_activities: 0,
  gym_sessions: [],
  plan_assignments: [],
};

const PLAN = {
  id: 'a1',
  plan_id: 'p1',
  start_date: '2026-12-01',
  end_date: null,
  status: 'active',
  created_at: '2026-12-01T00:00:00Z',
  target_calories: 2000,
  target_protein_g: 120,
  target_carbs_g: null,
  target_fat_g: 60,
  training_calories: 2400,
  training_carbs_g: null,
};

function food(over: Partial<FoodLogRow>): FoodLogRow {
  return {
    id: 'f',
    started_at: '2026-12-18T08:00:00Z',
    item_name: 'Oats',
    meal_slot: 'breakfast',
    calories: 500,
    protein_g: 20,
    carbs_g: 80,
    fat_g: 10,
    fiber_g: null,
    sugar_g: null,
    sodium_mg: null,
    saturated_fat_g: null,
    cholesterol_mg: null,
    is_estimate: false,
    logged_by_connector: false,
    ...over,
  };
}

/// A function's source without comments, whitespace or trailing commas.
function body(src: string, fn: string): string {
  const start = src.search(new RegExp(`function ${fn}[(<]`));
  assert(start >= 0, `${fn} not found`);
  return src.slice(start, src.indexOf('\n}', start))
    .replace(/\/\/.*$/gm, '')
    .replace(/\s+/g, '');
}

Deno.test('the copied helpers are the web\'s, body for body', async () => {
  const here = await read('nutrition_targets.ts');
  const sources: Array<[string, string[]]> = [
    ['nutrition/nutrition_targets.ts', ['sexOffset', 'mifflinStJeorBmr', 'computeNutritionTargets']],
    ['nutrition/exercise_calories.ts', ['sessionDisciplineMet', 'gymWorkoutMet', 'runCalories', 'gymCalories', 'exerciseCaloriesForDay']],
    ['nutrition/meal_plan.ts', ['finiteOrNull', 'prescribedTargets', 'assignmentGoverns', 'activeAssignmentForDate', 'newer']],
  ];
  for (const [path, fns] of sources) {
    const web = await read(WEB + path);
    for (const fn of fns) assertEquals(body(here, fn), body(web, fn), `${fn}: copy it from web ${path}`);
  }
});

Deno.test('the copied constants are the web\'s', async () => {
  const here = await read('nutrition_targets.ts');
  const targets = await read(`${WEB}nutrition/nutrition_targets.ts`);
  const exercise = await read(`${WEB}nutrition/exercise_calories.ts`);
  const limits = await read(`${WEB}core/column_limits.ts`);
  const constant = (src: string, name: string) => new RegExp(`const ${name}\\s*=\\s*([\\d.]+);`).exec(src)?.[1];
  for (const [src, names] of [
    [targets, ['PROTEIN_G_PER_KG', 'FAT_KCAL_FRACTION', 'MIN_CALORIE_TARGET', 'MAX_AGE_YEARS', 'KCAL_PER_G_PROTEIN', 'KCAL_PER_G_CARB', 'KCAL_PER_G_FAT']],
    [exercise, ['KCAL_PER_KG_PER_KM', 'GYM_MET', 'SESSION_DEFAULT_MET']],
  ] as const) {
    for (const name of names) {
      assert(constant(src, name), `${name} not found on web`);
      assertEquals(constant(here, name), constant(src, name), name);
    }
  }
  const factors = Object.fromEntries([...targets.matchAll(/key: '(\w+)'.*factor: ([\d.]+)/g)].map((m) => [m[1], Number(m[2])]));
  assertEquals(ACTIVITY_FACTORS as Record<string, number>, factors);
  const deltas = /GOAL_KCAL_DELTA[^{]*\{([^}]*)\}/.exec(targets)![1];
  assertEquals(
    GOAL_KCAL_DELTA as Record<string, number>,
    Object.fromEntries([...deltas.matchAll(/(\w+): (-?\d+)/g)].map((m) => [m[1], Number(m[2])])),
  );
  const ruleText = exercise.slice(exercise.indexOf('SESSION_DISCIPLINE_RULES: '), exercise.indexOf('function disciplineKey'));
  const rules = [...ruleText.matchAll(/met: ([\d.]+),\s*keywords: \[([^\]]*)\]/g)]
    .map((m) => ({ met: Number(m[1]), keywords: [...m[2].matchAll(/'([^']*)'/g)].map((k) => k[1]) }));
  assertEquals(SESSION_DISCIPLINE_RULES, rules);
  for (const [column, max] of [['body_metrics.weight_kg', '500'], ['user_profiles.height_cm', '300']]) {
    assert(new RegExp(`'${column}': ${max}\\b`).test(limits), `${column} CHECK maximum moved on web`);
    assertStringIncludes(here, `'${column}': ${max}`);
  }
});

Deno.test('the inputs function leaves out exactly the excluded run sources', async () => {
  const sql = await read('../../migrations/20280305100000_mcp_food_corrections.sql');
  const lists = [...sql.matchAll(/source (?:not )?in \(([^)]*)\)/g)].map((m) => [...m[1].matchAll(/'(\w+)'/g)].map((s) => s[1]));
  assertEquals(lists, [[...EXCLUDED_RUN_SOURCES], [...EXCLUDED_RUN_SOURCES]]);
});

Deno.test('targets are base plus exercise from body metrics, and the plan\'s when one covers the day', () => {
  // 10*60 + 6.25*170 - 5*36 - 161 = 1321.5; x 1.375 = 1817 -> 1820; 10 km at 60 kg = 622.
  assertEquals(dayTargets(INPUTS, '2026-12-18'), {
    source: 'body_metrics',
    amounts: { calories: 2442, protein_g: 108, carbs_g: 320, fat_g: 81 },
    exercise_calories: 622,
  });
  const planned = { ...INPUTS, plan_assignments: [PLAN] };
  assertEquals(dayTargets(planned, '2026-12-18')?.amounts, { calories: 2400, protein_g: 120, carbs_g: null, fat_g: 60 });
  assertEquals(dayTargets({ ...planned, run_distances_m: [] }, '2026-12-18')?.amounts.calories, 2000);
  assertEquals(dayTargets({ ...planned, run_distances_m: [], hidden_activities: 1 }, '2026-12-18')?.amounts.calories, 2400, 'a hidden run still makes it a training day');
  assertEquals(dayTargets(planned, '2026-11-30')?.source, 'body_metrics', 'a plan governs no day before it starts');
});

Deno.test('a missing body metric is no target, never a made-up one', () => {
  for (const gap of [{ weight_kg: null }, { height_cm: null }, { age_years: null }]) {
    assertEquals(dayTargets({ ...INPUTS, ...gap }, '2026-12-18'), null);
  }
  assertEquals(computeNutritionTargets({ weightKg: null, heightCm: 1, ageYears: 1, sex: null, activityLevel: 'light', goal: 'lose' }), null);
  const reply = targetsReply({ ...INPUTS, weight_kg: null }, daySummary('2026-12-18', []), 'UTC');
  assertEquals([reply.targets, reply.source], [null, null]);
  assertStringIncludes(reply.notes[0], 'Do not make a target up');
});

Deno.test('what is left is exact only when every entry carries the value', () => {
  const exact = targetsReply(INPUTS, daySummary('2026-12-18', [food({})]), 'UTC');
  assertEquals(exact.targets?.protein_g, { target: 108, eaten_at_least: 20, left: 88, left_at_most: 88, entries_missing: 0 });
  assertEquals(exact.notes, []);
  const partial = targetsReply(INPUTS, daySummary('2026-12-18', [food({}), food({ protein_g: null, is_estimate: true })]), 'UTC');
  assertEquals(partial.targets?.protein_g, { target: 108, eaten_at_least: 20, left: null, left_at_most: 88, entries_missing: 1 });
  assertEquals(partial.targets?.calories?.left, 1442);
  assertEquals(partial.notes.length, 2);
  const over = targetsReply(INPUTS, daySummary('2026-12-18', [food({ fat_g: 90 })]), 'UTC');
  assertEquals(over.targets?.fat_g?.left, -9);
});

Deno.test('hidden activities are counted and the understated target is named', () => {
  const reply = targetsReply({ ...INPUTS, hidden_activities: 2 }, daySummary('2026-12-18', []), 'UTC');
  assertEquals(reply.hidden_activities, 2);
  assertStringIncludes(reply.notes.join(' '), '2 activities that day');
});

const NOW = Date.parse('2026-12-18T12:00:00Z');
const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256' })}.${enc({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;
const RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';

async function call(args: Record<string, unknown>, o: { consent?: boolean } = {}) {
  const reads: unknown[] = [];
  const none = () => Promise.resolve([]);
  const deps: McpDeps = {
    enabled: true,
    resource: RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    listRecentRuns: none,
    readTrainingPrefs: () => Promise.resolve({ week_start_day: 'monday', time_zone: 'America/New_York' }),
    listActivePlans: none,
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
      listFoodLog: () => Promise.resolve([food({})]),
      readNutritionInputs: (token, day, opts) => {
        reads.push([token, day, opts]);
        return Promise.resolve(INPUTS);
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

Deno.test('get_nutrition_targets reads the runner\'s own day and refuses a bad or distant one', async () => {
  const { result, reads } = await call({});
  assertEquals(reads, [[TOKEN, '2026-12-18', { fromIso: '2026-12-18T05:00:00.000Z', toExclusiveIso: '2026-12-19T05:00:00.000Z' }]]);
  assertEquals(result.structuredContent.targets.calories.left, 1942);
  assert(!(await call({ date: '2026-12-19' })).result.isError, 'tomorrow is allowed');
  for (const date of ['2026-12-20', '2026-02-30']) {
    const bad = await call({ date });
    assertEquals([bad.result.isError, bad.reads], [true, []]);
  }
});

Deno.test('without health-data consent get_nutrition_targets reads nothing', async () => {
  const { result, reads } = await call({}, { consent: false });
  assertEquals([result.isError, result.content[0].text, reads], [true, NUTRITION_CONSENT_ERROR, []]);
});
