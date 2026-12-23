import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { generatePlan } from './plan_generator.ts';
import { makeMcpHandler } from './handler.ts';
import {
  GOAL_EVENTS,
  type GenerateInput,
  generateForRace,
  PLAN_MIN_WEEKS,
  PLAN_OVERLAPS,
  type PlanDraftDeps,
  planDraftResult,
  planToolErrorText,
  type WholePlanDraftReply,
  wholePlanReasonText,
} from './plan_tools.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { TrainingWriteError } from './training_writes.ts';

const MIGRATION = new URL('../../migrations/20280312100000_whole_plan_drafts.sql', import.meta.url);
const REVIEW_FIXES = new URL('../../migrations/20280405100000_whole_plan_cap_and_heart_rate.sql', import.meta.url);
const DRAFT_ID = '3f000000-0000-4000-8000-0000000000e1';
const NOW = Date.parse('2031-01-05T12:00:00Z');

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const reply = (o: Partial<WholePlanDraftReply> = {}): WholePlanDraftReply => ({
  draft_id: DRAFT_ID,
  expires_at: '2031-01-12T12:00:00Z',
  verdict: 'ok',
  reasons: [],
  replaces: [],
  hidden_activities: 0,
  weeks: [{ week: 1, starts: '2031-01-06', phase: 'base', planned_m: 12000 }],
  repeated: false,
  ...o,
});

function setup(o: { enabled?: boolean; answer?: WholePlanDraftReply | Error } = {}) {
  const calls: { fn: string; args: unknown[] }[] = [];
  const planDrafts: PlanDraftDeps = {
    draft: (token, plan, weeks, overlap, requestId) => {
      calls.push({ fn: 'draft', args: [token, plan, weeks, overlap, requestId] });
      return o.answer instanceof Error ? Promise.reject(o.answer) : Promise.resolve(o.answer ?? reply());
    },
    discard: (token, id) => {
      calls.push({ fn: 'discard', args: [token, id] });
      return Promise.resolve({ draft_id: id, status: 'discarded' });
    },
  };
  const deps = testDeps({
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, training_write: o.enabled ?? true }),
    planDrafts,
    now: () => NOW,
  });
  return { handler: makeMcpHandler(deps), calls };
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

const GENERATE: GenerateInput = { goal_event: 'distance_5k', race_date: '2031-03-09', days_per_week: 3, beginner_walk_run: true };

Deno.test('the two tools exist only while mcp_training_write is on, and none starts a plan', async () => {
  const names = async (enabled: boolean) =>
    (await rpc(setup({ enabled }).handler, { method: 'tools/list' })).result.tools.map((t: { name: string }) => t.name);
  const ours = (n: string[]) => n.filter((x) => x.endsWith('training_plan_draft') || x === 'draft_training_plan').sort();
  assertEquals(ours(await names(true)), ['discard_training_plan_draft', 'draft_training_plan']);
  assertEquals(ours(await names(false)), []);
  for (const n of await names(true)) assert(!/start|activate/.test(n), n);
});

Deno.test('the description sends the runner to the app to start the plan', async () => {
  const list = (await rpc(setup().handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  const d = list.find((t) => t.name === 'draft_training_plan')?.description ?? '';
  assertStringIncludes(d, 'Show the runner the weeks and every warning');
  assertStringIncludes(d, 'tap "Start plan"');
  assertStringIncludes(d, 'you cannot start it');
});

Deno.test('generate runs the app generator and ends the plan on the race day', () => {
  const { plan, weeks } = generateForRace(
    { goal_event: 'distance_10k', race_date: '2031-03-09', days_per_week: 4, recent_5k_s: 1500, race_name: 'Spring 10K' },
    NOW,
  );
  assertEquals(plan.end_date, '2031-03-09');
  assert(plan.start_date >= '2031-01-06' && plan.start_date <= '2031-01-19', plan.start_date);
  assertEquals(weeks.length, 8);
  const all = weeks.flatMap((w) => w.workouts);
  const race = all.find((w) => w.kind === 'race');
  assertEquals(race?.scheduled_date, '2031-03-09');
  assertEquals(race?.race_name, 'Spring 10K');
  assertEquals(race?.race_priority, 'A');
  assertEquals(plan.name, 'Spring 10K');
  assert(all.every((w) => w.scheduled_date >= plan.start_date && w.scheduled_date <= plan.end_date));
});

Deno.test('someone who has never run gets the walk-run plan, ending by the race day', () => {
  const { plan, weeks } = generateForRace(GENERATE, NOW);
  assertEquals(plan.end_date, '2031-03-09');
  assert(plan.start_date >= '2031-01-06', plan.start_date);
  const all = weeks.flatMap((w) => w.workouts);
  assertEquals(all.filter((w) => w.kind !== 'rest').map((w) => w.scheduled_date).sort().at(-1), '2031-03-09');
  assert(all.every((w) => w.kind === 'walk_run' || w.kind === 'rest' || w.kind === 'race'), 'a beginner plan is walk-run');
  assert(all.every((w) => w.scheduled_date >= plan.start_date && w.scheduled_date <= plan.end_date));
});

Deno.test('a close race gets fewer weeks, and one too close is refused', () => {
  const close = generateForRace({ goal_event: 'distance_half', race_date: '2031-02-08', days_per_week: 4, recent_5k_s: 1500 }, NOW);
  assert(close.weeks.length < 12 && close.weeks.length >= PLAN_MIN_WEEKS, String(close.weeks.length));
  assert(close.plan.start_date >= '2031-01-06', close.plan.start_date);
  assertEquals(close.weeks.flatMap((w) => w.workouts).find((w) => w.kind === 'race')?.scheduled_date, '2031-02-08');
  let refused = '';
  try {
    generateForRace({ goal_event: 'distance_10k', race_date: '2031-01-20', days_per_week: 4 }, NOW);
  } catch (e) {
    refused = (e as Error).message;
  }
  assertStringIncludes(refused, `at least ${PLAN_MIN_WEEKS} weeks`);
});

Deno.test('the connector\'s generator marks the first of two long days as the app\'s does', async () => {
  const fixture = JSON.parse(await Deno.readTextFile(new URL('../../../../../fixtures/plan_back_to_back_cases.json', import.meta.url)));
  for (const { name, input, first_days } of fixture.cases) {
    const days = generatePlan({
      goalEvent: input.goal_event,
      goalDistanceM: input.goal_distance_m,
      startDate: fixture.start_date,
      daysPerWeek: input.days_per_week,
      recent5kSec: input.recent_5k_sec,
      age: input.age,
      beginnerWalkRun: input.beginner_walk_run,
    }).weeks.flatMap((w) => w.workouts);
    assertEquals(days.flatMap((d, i) => (d.advice === 'back_to_back' ? [i] : [])), first_days, name);
  }
});

Deno.test('an ultra draft reaches the database with the key, and the schema takes it back', async () => {
  const { weeks } = generateForRace({ goal_event: 'custom', goal_distance_m: 100000, race_date: '2031-08-31', days_per_week: 5, recent_5k_s: 1500 }, NOW);
  assert(weeks.flatMap((w) => w.workouts).some((w) => w.advice === 'back_to_back'));
  const { handler, calls } = setup();
  const workouts = [
    { scheduled_date: '2031-01-11', kind: 'long', target_distance_m: 5000, advice: 'back_to_back' },
    { scheduled_date: '2031-01-12', kind: 'long', target_distance_m: 5000 },
  ];
  await call(handler, 'draft_training_plan', {
    request_id: 'req-12345678',
    plan: { name: 'Mine', goal_event: 'distance_10k', goal_distance_m: 10000, start_date: '2031-01-06', end_date: '2031-01-12', days_per_week: 3 },
    weeks: [{ week_index: 0, workouts }],
  });
  assertEquals((calls[0].args[2] as { workouts: unknown[] }[])[0].workouts, workouts);
});

Deno.test('a generated draft passes the generated plan, the request id and the overlap through', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'draft_training_plan', { request_id: 'req-12345678', generate: GENERATE, overlap: 'replace' });
  assertEquals(res.result.isError, undefined);
  const [token, plan, weeks, overlap, requestId] = calls[0].args as [string, { end_date: string }, unknown[], string, string];
  assertEquals(token, TOKEN);
  assertEquals(plan.end_date, '2031-03-09');
  assert(weeks.length >= PLAN_MIN_WEEKS);
  assertEquals(overlap, 'replace');
  assertEquals(requestId, 'req-12345678');
  assertStringIncludes(res.result.content[0].text, 'tap "Start plan"');
  assertEquals(res.result.structuredContent.generated.plan.end_date, '2031-03-09');
});

Deno.test('Claude\'s own plan is sent as it is; both or neither is refused before the database', async () => {
  const own = {
    plan: { name: 'Mine', goal_event: 'distance_10k', goal_distance_m: 10000, start_date: '2031-01-06', end_date: '2031-01-12', days_per_week: 3 },
    weeks: [{ week_index: 0, workouts: [{ scheduled_date: '2031-01-07', kind: 'easy', target_distance_m: 5000 }] }],
  };
  const { handler, calls } = setup();
  await call(handler, 'draft_training_plan', { request_id: 'req-12345678', ...own });
  assertEquals(calls[0].args[1], own.plan);
  assertEquals(calls[0].args[3], 'refuse');

  const both = await call(handler, 'draft_training_plan', { request_id: 'req-12345678', generate: GENERATE, ...own });
  assertStringIncludes(both.result.content[0].text, 'not both');
  const neither = await call(handler, 'draft_training_plan', { request_id: 'req-12345678' });
  assertStringIncludes(neither.result.content[0].text, 'Send generate, or plan and weeks');
  const hr = await call(handler, 'draft_training_plan', {
    request_id: 'req-12345678',
    plan: own.plan,
    weeks: [{ week_index: 0, workouts: [{ scheduled_date: '2031-01-07', kind: 'easy', target_hr_max_bpm: 150 }] }],
  });
  assert(hr.error !== undefined || hr.result.isError === true, 'a heart-rate target is refused by the schema');
  const noId = await call(handler, 'draft_training_plan', { generate: GENERATE });
  assert(noId.error !== undefined || noId.result.isError === true, 'request_id is required');
  assertEquals(calls.length, 1);
});

Deno.test('a refused plan says nothing was drafted, and every warning is said', () => {
  const refused = planDraftResult(
    reply({ draft_id: null, verdict: 'refused', reasons: [{ code: 'week_load_high', level: 'refused', week: 3, week_start: '2031-01-20' }] }),
    null,
  );
  assertStringIncludes(refused.text, 'Refused: nothing was drafted');
  assertStringIncludes(refused.text, 'Week 3 (from 2031-01-20)');
  const replacing = planDraftResult(
    reply({
      verdict: 'confirm',
      reasons: [{ code: 'replaces_plan', level: 'confirm', name: 'Old block', from: '2030-12-01', to: '2031-02-01', coach: true }],
      hidden_activities: 2,
    }),
    null,
  );
  assertStringIncludes(replacing.text, 'ends the runner\'s plan "Old block"');
  assertStringIncludes(replacing.text, 'goes to the coach first');
  assertStringIncludes(replacing.text, '2 recent activities that connected apps cannot see');
  assertStringIncludes(replacing.text, 'Nothing has started');
});

Deno.test('a plan name withheld for heart rate is never shown', () => {
  const text = wholePlanReasonText({ code: 'replaces_plan', level: 'confirm', name: null, name_withheld: true, from: '2031-01-01', to: '2031-02-01' });
  assertStringIncludes(text, 'plan "(name withheld: it mentions heart rate)"');
});

Deno.test('a database refusal becomes a tool error; anything else is not dressed up', () => {
  assertStringIncludes(
    planToolErrorText(new TrainingWriteError('MCPV1', 'The plan ends before today.'), 'draft_training_plan') ?? '',
    'Nothing was drafted: The plan ends before today.',
  );
  assertEquals(planToolErrorText(new Error('boom'), 'draft_training_plan'), null);
});

Deno.test('every reason the whole-plan grader adds has its own text, and the enums match the database', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  const latest = await Deno.readTextFile(REVIEW_FIXES);
  const grader = latest.slice(latest.indexOf('function private.grade_whole_plan'), latest.indexOf('function public.create_training_plan'));
  const codes = new Set([...grader.matchAll(/'code', '([a-z_]+)'/g)].map((m) => m[1]));
  for (const m of grader.matchAll(/then '([a-z_]+)' else '([a-z_]+)'/g)) [m[1], m[2]].forEach((c) => codes.add(c));
  assertEquals([...codes].sort(), ['overlaps_plan', 'replaces_plan', 'trim_impossible', 'trims_plan', 'untargeted_workout', 'week_over_cap']);
  for (const code of codes) assert(!wholePlanReasonText({ code, level: 'confirm' }).includes('no text for'), code);
  assertStringIncludes(sql, `not in (${GOAL_EVENTS.map((k) => `'${k}'`).join(', ')})`);
  assertStringIncludes(sql, `overlap in (${PLAN_OVERLAPS.map((k) => `'${k}'`).join(', ')})`);
});

Deno.test('the connector cannot start a plan: the start function is not granted to its role', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  assert(!index.includes('start_drafted_plan'));
  assertStringIncludes(sql, 'grant execute on function public.start_drafted_plan(uuid, boolean, boolean) to authenticated;');
  assert(!/start_drafted_plan[^;]*to[^;]*mcp_connector/.test(sql));
  for (const table of ['training_plans', 'plan_weeks', 'plan_workouts', 'training_plan_drafts']) {
    assert(!new RegExp(`from\\('${table}'\\)\\s*\\.(insert|update|upsert|delete)`).test(index), `${table} written directly`);
  }
});

Deno.test('mcp/plan_generator.ts is byte-identical to the web generator', async () => {
  const here = await Deno.readTextFile(new URL('plan_generator.ts', import.meta.url));
  const web = await Deno.readTextFile(new URL('../../../../web/src/lib/training/training.ts', import.meta.url));
  assertEquals(here, web, 'copy apps/web/src/lib/training/training.ts over supabase/functions/mcp/plan_generator.ts');
});
