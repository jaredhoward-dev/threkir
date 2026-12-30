/// A connected app decides from a tool's hints whether to ask before running
/// it, so each hint must say what the tool really does (decisions § 3159).
///
/// Every tool served with every flag on must be in TOOL_EFFECTS
/// (test_tool_effects.ts) and carry the hints its entry calls for. The entry is
/// then held to the source, with no database: each tool is called once with
/// recording dependencies, index.ts says which SQL function each dependency
/// calls, and the migrations say which tables that function, and everything it
/// calls, writes.
///
/// What this cannot catch: a write a trigger makes, or one in SQL built as
/// text for `execute`; a write a tool makes only for arguments not in
/// ARGUMENTS; `change` entered where `delete` is true, which call for the same
/// hints; a `change` that in fact only adds rows beside a bookkeeping update;
/// and whether a repeated call changes something, beyond an `add` tool having a
/// request_id its function reads.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { QUESTION_TOOLS } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { testDeps, TEST_RESOURCE } from './test_deps.ts';
import { connectorFunctions, liveFunctions, readMigrations, type SqlFunction, tableWrites } from './test_sql.ts';
import { hintsFor, type ToolEffect, TOOL_EFFECTS } from './test_tool_effects.ts';
import { TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const ID = '3c000000-0000-4000-8000-00000000a001';
const REQUEST = 'hints-guard-1';
const NOW = Date.parse('2026-12-22T12:00:00Z');

/// The arguments each tool is called with, for tools that need any.
const ARGUMENTS: Readonly<Record<string, Record<string, unknown>>> = {
  get_run: { run_id: ID },
  get_session_plan: { plan_id: ID },
  get_workout_session: { workout_id: ID },
  get_saved_meal: { saved_meal_id: ID },
  create_gym_routine: {
    request_id: REQUEST,
    title: 'Legs',
    unit: 'kg',
    exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 60 }] }],
  },
  create_session_plan: {
    request_id: REQUEST,
    title: 'Hips',
    blocks: [{ items: [{ movement_name: 'Pigeon', kind: 'hold', duration_s: 60 }] }],
  },
  log_food: { request_id: REQUEST, entries: [{ item_name: 'Oats', is_estimate: false }] },
  log_gym_workout: {
    request_id: REQUEST,
    started_at: '2026-12-21T18:00:00Z',
    duration_s: 3000,
    unit: 'kg',
    exercises: [{ name: 'Back squat', sets: [{ reps: 5, load: 60 }] }],
  },
  log_manual_run: { request_id: REQUEST, started_at: '2026-12-21T07:30:00Z', distance_m: 5000, duration_s: 1800 },
  log_session: {
    request_id: REQUEST,
    plan_id: ID,
    started_at: '2026-12-21T18:00:00Z',
    duration_s: 900,
    steps: [{ item_id: ID, completed: 1 }],
  },
  draft_plan_change: { operations: [{ op: 'skip', workout_id: ID }] },
  draft_training_plan: {
    request_id: REQUEST,
    generate: { goal_event: 'distance_10k', race_date: '2027-03-21', days_per_week: 4, recent_5k_s: 1500 },
  },
  draft_race_change: { change: { op: 'set_goal_time', goal_time_s: 2700 } },
  save_plan_change: { draft_id: ID },
  log_saved_meal: { saved_meal_id: ID, request_id: REQUEST },
  rename_route: { runner_agreed: true, route_id: ID, name: 'River loop' },
  link_run_to_route: { runner_agreed: true, run_id: ID, route_id: ID },
  undo_plan_change: { change_id: ID },
  add_water: { request_id: REQUEST, amount: 500, unit: 'ml' },
  log_body_weight: { request_id: REQUEST, amount: 70, unit: 'kg' },
  set_nutrition_plan: { title: 'Base', target_calories: 2400 },
  correct_added_water: { addition_id: ID, amount: 250, unit: 'ml' },
  mark_planned_workout: { workout_id: ID, done: true },
  pause_training_plan: { plan_id: ID },
  resume_training_plan: { plan_id: ID },
  rename_training_plan: { plan_id: ID, current_name: 'Autumn 10k', new_name: 'Winter 10k' },
  request_plan_end: { request_id: REQUEST, plan_id: ID, end_as: 'abandoned' },
  set_goals: { request_id: REQUEST, runner_agreed: true, weekly_goal_m: 30000, expected_weekly_goal_m: null },
  add_gear: { request_id: REQUEST, runner_agreed: true, kind: 'shoe', name: 'Road pair' },
  retire_gear: { runner_agreed: true, gear_id: ID },
  tag_run_gear: { runner_agreed: true, run_id: ID, gear_id: ID },
  update_food_entry: { entry_id: ID, calories: 200 },
  update_session_plan: { plan_id: ID, updated_at: '2026-12-20T10:00:00Z', title: 'Hips' },
  delete_food_entry: { entry_id: ID },
  delete_gym_routine: { routine_id: ID },
  delete_session_plan: { plan_id: ID },
  undo_gym_workout: { workout_id: ID },
  undo_manual_run: { run_id: ID },
  request_gym_workout_edit: { request_id: REQUEST, workout_id: ID, title: 'Legs' },
  request_gym_workout_delete: { request_id: REQUEST, workout_id: ID },
  request_session_edit: { request_id: REQUEST, workout_id: ID, title: 'Hips' },
  request_session_delete: { request_id: REQUEST, workout_id: ID },
  request_water_total: { request_id: REQUEST, date: '2026-12-21', amount: 1000, unit: 'ml' },
  request_saved_meal_edit: { request_id: REQUEST, saved_meal_id: ID, name: 'Oats' },
  request_saved_meal_delete: { request_id: REQUEST, saved_meal_id: ID },
  request_run_edit: { request_id: REQUEST, run_id: ID, title: 'River loop' },
  request_setting_change: { request_id: REQUEST, setting: 'week_start_day', value: 'sunday' },
  request_run_delete: { request_id: REQUEST, run_id: ID },
  request_gym_routine_edit: { request_id: REQUEST, routine_id: ID, title: 'Legs' },
  request_gym_routine_delete: { request_id: REQUEST, routine_id: ID },
  request_food_entry_edit: { request_id: REQUEST, entry_id: ID, calories: 200 },
  request_food_entry_delete: { request_id: REQUEST, entry_id: ID },
  discard_training_plan_draft: { draft_id: ID },
};

/// Rows for the reads that stop early on nothing, so each read tool runs to
/// its end and every read it makes is recorded.
const RUN = {
  id: ID,
  started_at: '2026-12-21T07:30:00Z',
  activity_type: 'run',
  distance_m: 5000,
  duration_s: 1800,
  elevation_gain_m: null,
  is_dnf: false,
  source: 'app',
};
const PLAN = {
  id: ID,
  title: 'Hips',
  discipline: null,
  equipment: null,
  wait_between_steps: true,
  updated_at: '2026-12-20T10:00:00Z',
  created_at: '2026-12-20T10:00:00Z',
  last_followed_at: null,
  times_followed: 0,
  is_public: false,
  club_id: null,
  from_club_template: false,
  blocks: [],
  items: [],
};
const SESSION = {
  id: ID,
  started_at: '2026-12-21T07:30:00Z',
  title: 'Hips',
  duration_s: 600,
  plan_id: ID,
  adherence: null,
  step_results: null,
  checkin: null,
};
const READS: Readonly<Record<string, unknown>> = {
  getRun: RUN,
  listRecentRuns: [RUN],
  getSessionPlan: PLAN,
  getWorkoutSession: SESSION,
  listWorkoutSessions: [SESSION],
  'nutrition.readHealthConsent': true,
  'nutrition.listFoodLog': [],
  'nutrition.readNutritionTargets': {
    date: '2026-12-22',
    time_zone: 'UTC',
    source: null,
    targets: null,
    unknown: [],
    hidden_activities: 0,
    entry_count: 0,
    estimated_entries: 0,
  },
  'nutrition.readWaterIntake': null,
  'nutritionPlan.read': { date: '2026-12-22', following: false, plan: null, following_since: null, written_by_runner: null },
  'progress.trainingLoad': {
    time_zone: null,
    now: null,
    weeks_before: [],
    uses_heart_rate: false,
    gym_included: true,
    returning_after_a_break: false,
    activities_left_out: false,
  },
  'progress.badges': {
    time_zone: null,
    current_streak_days: 0,
    best_streak_days: 0,
    badges: [],
    withheld_badges: 0,
    activities_left_out: false,
  },
  'progress.challenges': { time_zone: null, challenges: [] },
  'trainingWrites.undoableRuns': new Set<string>(),
  'gymLog.undoableWorkouts': new Set<string>(),
  'ownData.waitingChanges': [],
  'savedMeals.list': { saved_meals: [], truncated: false },
  'savedMeals.get': { saved_meal_id: ID, kind: 'meal', per_serving: {}, missing: [], food_list: [] },
  'races.search': { races: [], more_exist: false },
  'savedRoutes.list': { routes: [], truncated: false },
  'settings.list': { settings: [] },
  'runNotes.list': { runs: [], held_back: 0, more: false },
  'gear.list': [],
  'goals.read': { weekly_goal_m: null, run_goals: {}, week_start_day: null, time_zone: null, plans: [] },
};

type Tool = {
  name: string;
  title?: string;
  annotations?: Record<string, unknown>;
  description?: string;
  inputSchema: { properties?: Record<string, unknown> };
};

/// `group.method`, or `method` alone, for each dependency index.ts gives the
/// handler, with the SQL functions it calls and whether it writes a table itself.
function dependencies(index: string): Map<string, { functions: string[]; writesTable: boolean }> {
  const out = new Map<string, { functions: string[]; writesTable: boolean }>();
  let group = '';
  let current: { functions: string[]; writesTable: boolean } | null = null;
  const body = index.slice(index.indexOf('makeMcpHandler({'));
  for (const m of body.matchAll(
    /^ {2}(?<group>\w+): \{$|^(?<end> {2}\},)$|^(?<pad> {2}| {4})(?<method>\w+): (?:async )?\(|\.rpc\(\s*'(?<rpc>\w+)'|(?<write>\.(?:insert|update|upsert|delete)\()/gm,
  )) {
    const g = m.groups!;
    if (g.group) group = `${g.group}.`;
    else if (g.end) group = '';
    else if (g.method) {
      current = { functions: [], writesTable: false };
      out.set((g.pad.length === 4 ? group : '') + g.method, current);
    } else if (g.rpc) current?.functions.push(g.rpc);
    else if (current) current.writesTable = true;
  }
  return out;
}

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

/// A server with every flag on whose dependencies note that they were called.
/// One with an answer in READS or testDeps gives it; any other is a write, and
/// throws once noted.
function recordingServer(names: Iterable<string>) {
  const called = new Set<string>();
  const answers = testDeps() as unknown as Record<string, unknown>;
  const note = (name: string, fallback: unknown) => (...args: unknown[]) => {
    called.add(name);
    if (name in READS) return Promise.resolve(READS[name]);
    if (typeof fallback === 'function') return fallback(...args);
    return Promise.reject(new Error(`${name} was reached`));
  };
  const over: Record<string, unknown> = {};
  for (const name of names) {
    const [group, method] = name.split('.');
    if (method === undefined) over[group] = note(name, answers[group]);
    else {
      over[group] ??= {};
      (over[group] as Record<string, unknown>)[method] = note(name, (answers[group] as Record<string, unknown>)?.[method]);
    }
  }
  const handler = makeMcpHandler(
    testDeps({
      ...(over as Partial<McpDeps>),
      now: () => NOW,
      readToolFlags: () => Promise.resolve(Object.fromEntries(TOOL_FLAGS.map((f) => [f, true])) as ToolFlags),
      // The connector's own plumbing around every call, not what a tool does.
      spendToolCall: () => Promise.resolve({ allowed: true }),
      recordToolCall: () => Promise.resolve(),
      reportFailure: () => Promise.resolve(),
      readAgeState: undefined,
    }),
  );
  const token = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });
  // deno-lint-ignore no-explicit-any
  const rpc = async (method: string, params?: unknown): Promise<any> => {
    const res = await handler(
      new Request(TEST_RESOURCE, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json, text/event-stream',
          'MCP-Protocol-Version': '2025-06-18',
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, ...(params ? { params } : {}) }),
      }),
    );
    const text = await res.text();
    const data = text.split('\n').find((l) => l.startsWith('data: '));
    return JSON.parse(data ? data.slice(6) : text);
  };
  return {
    list: async () => (await rpc('tools/list')).result.tools as Tool[],
    call: async (name: string) => {
      called.clear();
      const body = await rpc('tools/call', { name, arguments: ARGUMENTS[name] ?? {} });
      const failed = body.error !== undefined || body.result.isError === true;
      return { failed, reply: JSON.stringify(body).slice(0, 300), called: [...called] };
    },
  };
}

const readIndex = () => Deno.readTextFile(new URL('./index.ts', import.meta.url));

Deno.test('every tool served with every flag on is in TOOL_EFFECTS, with the hints its entry calls for', async () => {
  const tools = await recordingServer(dependencies(await readIndex()).keys()).list();
  assertEquals(
    tools.map((t) => t.name).sort(),
    Object.keys(TOOL_EFFECTS).sort(),
    'a new tool needs an entry in test_tool_effects.ts saying what it does; an entry for a tool no longer served goes',
  );
  for (const t of tools) {
    assertEquals(t.annotations, hintsFor(TOOL_EFFECTS[t.name]), t.name);
    assert(t.title, `${t.name} has no title`);
  }
});

/// How a request tool's entry and text disagree with whether the runner can
/// answer it in the chat (QUESTION_TOOLS, issue #1684 P0.4, decisions § 3568).
function questionProblems(
  tools: ReadonlyArray<Pick<Tool, 'name' | 'annotations' | 'description'>>,
  effects: Readonly<Record<string, ToolEffect>>,
  asking: readonly string[],
): string[] {
  const problems: string[] = [];
  for (const name of asking) {
    const tool = tools.find((t) => t.name === name);
    if (!tool) {
      problems.push(`${name} is in QUESTION_TOOLS but is not served`);
      continue;
    }
    const outcome = name.endsWith('_delete') ? 'delete' : 'change';
    if (effects[name]?.runner_may_answer_in_call !== outcome) {
      problems.push(`${name} is in QUESTION_TOOLS, so its entry needs runner_may_answer_in_call: '${outcome}'`);
    }
    if (tool.annotations?.destructiveHint !== true) {
      problems.push(`${name} can ${outcome} within the call once the runner says yes in the chat, so it needs destructiveHint: true`);
    }
    const text = tool.description ?? '';
    if (!text.includes(ANSWERED_BY_THE_RUNNER) || !/its own question to the runner in this chat/.test(text)) {
      problems.push(`${name} must say that it changes something only after the runner approves, in Threkir or on Threkir's question in the chat`);
    }
    if (/This only asks|Nothing changes when you call it/.test(text)) {
      problems.push(`${name} says it only asks, which is false once the runner can answer in the chat`);
    }
  }
  for (const [name, effect] of Object.entries(effects)) {
    if (effect.runner_may_answer_in_call !== undefined && !asking.includes(name)) {
      problems.push(`${name} is entered as answerable in the call, but it is not in QUESTION_TOOLS`);
    }
  }
  return problems;
}

Deno.test('a request tool the runner can answer in the chat is labelled as able to change or delete', async () => {
  const tools = await recordingServer(dependencies(await readIndex()).keys()).list();
  assertEquals(questionProblems(tools, TOOL_EFFECTS, QUESTION_TOOLS), []);
});

Deno.test('a request tool that joins QUESTION_TOOLS with an only-asks label is caught', () => {
  const asks: ToolEffect = { does: 'add', repeatable: true, adds_only_because: 'it replaces its own request' };
  assertEquals(hintsFor(asks).destructiveHint, false);
  assertEquals(hintsFor({ ...asks, runner_may_answer_in_call: 'change' }).destructiveHint, true);
  const onlyAsks = {
    name: 'request_run_delete',
    annotations: hintsFor(asks),
    description: 'This only asks. Nothing changes when you call it.',
  };
  assertEquals(questionProblems([onlyAsks], { request_run_delete: asks }, ['request_run_delete']), [
    "request_run_delete is in QUESTION_TOOLS, so its entry needs runner_may_answer_in_call: 'delete'",
    'request_run_delete can delete within the call once the runner says yes in the chat, so it needs destructiveHint: true',
    "request_run_delete must say that it changes something only after the runner approves, in Threkir or on Threkir's question in the chat",
    'request_run_delete says it only asks, which is false once the runner can answer in the chat',
  ]);
  assertEquals(questionProblems([], {}, ['request_run_edit']), ['request_run_edit is in QUESTION_TOOLS but is not served']);
  assertEquals(
    questionProblems([], { request_run_edit: { ...asks, runner_may_answer_in_call: 'change' } }, []),
    ['request_run_edit is entered as answerable in the call, but it is not in QUESTION_TOOLS'],
  );
});

/// How an entry disagrees with the functions its tool reaches.
function effectProblems(
  name: string,
  effect: (typeof TOOL_EFFECTS)[string],
  reached: Map<string, SqlFunction[]>,
  entryPoints: string[],
): string[] {
  const problems: string[] = [];
  const writes = [...reached].flatMap(([fn, defs]) =>
    defs.flatMap(({ text }) => tableWrites(text).map((w) => ({ ...w, by: fn })))
  );
  if (effect.does === 'read') {
    for (const w of writes) problems.push(`${name} is entered as a read, but ${w.by} can ${w.verb} ${w.table}`);
    // Postgres itself refuses a write in a function declared stable.
    for (const fn of entryPoints) {
      for (const { text } of reached.get(fn) ?? []) {
        if (!/\b(stable|immutable)\b/i.test(text.split(/\bas\s+\$/i)[0])) {
          problems.push(`${name} is entered as a read, but ${fn} is not declared stable`);
        }
      }
    }
    return problems;
  }
  // The runner's own data: not the connector's private bookkeeping, nor the
  // counters behind the daily limits.
  const theirs = writes.filter((w) => w.table.startsWith('public.') && w.table !== 'public.rate_limits');
  if (theirs.length === 0) return [`${name} is entered as ${effect.does}, but it writes none of the runner's data`];
  const overwrites = theirs.filter((w) => w.verb !== 'insert');
  if (effect.does === 'add') {
    if (overwrites.length > 0 && !effect.adds_only_because) {
      const w = overwrites[0];
      problems.push(`${name} is entered as only adding, but ${w.by} can ${w.verb} ${w.table}`);
    }
    if (overwrites.length === 0 && effect.adds_only_because) {
      problems.push(`${name} reaches no update or delete, so its adds_only_because excuses nothing`);
    }
  } else if (overwrites.length === 0) {
    problems.push(`${name} is entered as ${effect.does}, but it only adds rows`);
  }
  return problems;
}

Deno.test('what each tool is entered as doing is what the SQL functions it reaches do', async () => {
  const deps = dependencies(await readIndex());
  const live = liveFunctions(await readMigrations());
  const server = recordingServer(deps.keys());
  const problems: string[] = [];
  for (const tool of await server.list()) {
    const effect = TOOL_EFFECTS[tool.name];
    if (!effect) continue;
    const { failed, reply, called } = await server.call(tool.name);
    // A read that stopped early may have a call left to make.
    if (effect.does === 'read' && failed) problems.push(`${tool.name} did not run to its end: ${reply}`);
    if (called.length === 0) problems.push(`${tool.name} reached no dependency: ${reply}`);
    for (const dep of called) {
      if (deps.get(dep)!.writesTable) problems.push(`${tool.name} writes a table directly through ${dep}`);
    }
    const functions = called.flatMap((dep) => deps.get(dep)!.functions);
    const reached = connectorFunctions(live, functions, { prefix: false });
    for (const fn of functions) if (!reached.has(`public.${fn}`)) problems.push(`no migration defines ${fn}`);
    problems.push(...effectProblems(tool.name, effect, reached, functions.map((f) => `public.${f}`)));
    if (reached.has('private.put_in_trash') !== (effect.restorable === true)) {
      problems.push(`${tool.name} is entered as ${effect.restorable ? '' : 'not '}restorable, but its function says otherwise`);
    }
    if (/restorable_until/.test(tool.description ?? '') !== (effect.restorable === true)) {
      problems.push(`${tool.name} must tell the runner whether it can be restored only when it is entered as restorable`);
    }
    if (effect.does === 'add' && effect.repeatable) {
      const sql = functions.flatMap((f) => reached.get(`public.${f}`) ?? []).some(({ text }) => /'request_id'|\bp_request_id\b/.test(text));
      if (!tool.inputSchema.properties?.request_id || !sql) {
        problems.push(`${tool.name} is entered as repeatable, but nothing tells a repeat from a second add`);
      }
    }
  }
  assertEquals(problems, []);
});

Deno.test('a wrong entry is caught for what its function does', () => {
  const fn = (volatility: string, body: string) =>
    connectorFunctions(
      liveFunctions([{
        name: '1.sql',
        sql: `create function public.f() returns void language plpgsql ${volatility} as $$ begin ${body} end; $$;` +
          'create function private.helper() returns void language sql as $$ delete from runs where false; $$;',
      }]),
      ['f'],
      { prefix: false },
    );
  const problems = (does: 'read' | 'add' | 'change', body: string, volatility = '') =>
    effectProblems('t', { does, repeatable: true }, fn(volatility, body), ['public.f']);

  assertEquals(problems('read', 'perform 1;', 'stable'), []);
  assertEquals(problems('read', 'perform 1;'), ['t is entered as a read, but public.f is not declared stable']);
  assertEquals(problems('read', 'perform private.helper();', 'stable'), [
    't is entered as a read, but private.helper can delete public.runs',
  ]);
  assertEquals(problems('add', 'insert into public.runs (id) values (1);'), []);
  assertEquals(problems('add', 'update only public.runs r set id = 1;'), [
    't is entered as only adding, but public.f can update public.runs',
  ]);
  assertEquals(problems('add', 'insert into runs (id) values (1) on conflict (id) do update set id = 2;'), [
    't is entered as only adding, but public.f can update public.runs',
  ]);
  assertEquals(problems('change', 'insert into public.runs (id) values (1); delete from private.log;'), [
    't is entered as change, but it only adds rows',
  ]);
  assertEquals(problems('change', "perform 1 from runs for update; raise notice 'delete from runs'; -- update runs set id = 1\n"), [
    "t is entered as change, but it writes none of the runner's data",
  ]);
});
