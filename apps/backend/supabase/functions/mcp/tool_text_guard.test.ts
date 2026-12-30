/// What the connector says must fit any assistant a runner connects, and must
/// sell nothing: directory rules (OpenAI's among them) refuse a tool whose
/// text mentions a paid tier, a price or an upgrade (decisions § 3152).
///
/// Three readings, none needing a database: every string tools/list serves
/// with every tool flag on; every line of code in this folder's sources, where
/// the refusals and notices are written; and every string in the SQL functions
/// the connector reaches, whose refusals reach the assistant word for word.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { connectorFunctions, liveFunctions, readMigrations, type SqlFunction, sqlStrings } from './test_sql.ts';
import { testDeps, TEST_RESOURCE } from './test_deps.ts';
import { TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const COMMERCE: ReadonlyArray<[string, RegExp]> = [
  ['Pro', /\bpro\b/i],
  ['premium', /\bpremium\b/i],
  ['upgrade', /\bupgrad/i],
  ['subscription', /\bsubscri/i],
  ['paywall', /\bpaywall/i],
  ['price', /\bpric(e|es|ed|ing)\b/i],
  ['paying', /\b(pay|pays|paying|paid)\b/i],
  ['a free plan', /\bfree (plan|version|account)s?\b/i],
  ['a tier', /\btiers?\b/i],
  // A time trial is a run.
  ['a trial', /(?<!\btime[ -])\btrials?\b/i],
  ['membership', /\bmemberships?\b/i],
  // Capitalised, as a plan's name: "distance plus moving time" is ordinary text.
  ['Plus', /\bPlus\b/],
  ['unlocking', /\bunlock/i],
  ['buying', /\b(buy|buys|buying|bought)\b/i],
  ['a cost', /\bcosts?\b/i],
  ['a fee', /\bfees?\b/i],
  ['billing', /\b(billing|purchase|checkout)\b/i],
  ['an amount of money', /[$€£]\s?\d|\b\d+(\.\d+)?\s?(usd|eur|gbp|dollars?|euros?)\b/i],
];

const ASSISTANT = /claude|anthropic|chatgpt|openai|\bgpt\b|grok|gemini|copilot/i;

/// A source line may name an assistant only when it matches one of these, each
/// for the reason beside it. An entry no line matches fails the suite, so the
/// list cannot outlive what it excuses.
const ASSISTANT_ALLOWED: ReadonlyArray<{ file: string; line: RegExp; why: string }> = [
  {
    file: 'index.ts',
    line: /^const DEFAULT_ALLOWED_ORIGINS = \['https:\/\/claude\.ai', 'https:\/\/claude\.com'\];$/,
    why: 'browser origins the server accepts are real host names, and no assistant reads them',
  },
];

const HERE = new URL('./', import.meta.url);

function commerceIn(text: string): string[] {
  return COMMERCE.filter(([, re]) => re.test(text)).map(([name]) => name);
}

function strings(value: unknown, out: string[] = []): string[] {
  if (typeof value === 'string') out.push(value);
  else if (Array.isArray(value)) for (const v of value) strings(v, out);
  else if (value !== null && typeof value === 'object') {
    for (const [k, v] of Object.entries(value)) {
      out.push(k);
      strings(v, out);
    }
  }
  return out;
}

const everyFlag = (on: boolean) => Object.fromEntries(TOOL_FLAGS.map((f) => [f, on])) as ToolFlags;

/// Registering a tool reads none of its dependencies, so empty ones are enough
/// to get every gated tool into tools/list. A new optional group in McpDeps is
/// added here, and to GATED_TOOLS, which fails when its tool is not served.
const GATED_DEPS: Partial<McpDeps> = {
  nutrition: {} as McpDeps['nutrition'],
  planWrites: {} as McpDeps['planWrites'],
  foodWrites: {} as McpDeps['foodWrites'],
  trainingWrites: {} as McpDeps['trainingWrites'],
  planChanges: {} as McpDeps['planChanges'],
  races: {} as McpDeps['races'],
  goals: {} as McpDeps['goals'],
  progress: {} as McpDeps['progress'],
  gymWrites: {} as McpDeps['gymWrites'],
  gymLog: {} as McpDeps['gymLog'],
  sessionLog: {} as McpDeps['sessionLog'],
  planUpkeep: {} as McpDeps['planUpkeep'],
  planEnd: {} as McpDeps['planEnd'],
  ownData: {} as McpDeps['ownData'],
  runEdits: {} as McpDeps['runEdits'],
  runDeletes: {} as McpDeps['runDeletes'],
  routineEdits: {} as McpDeps['routineEdits'],
  foodEntryRequests: {} as McpDeps['foodEntryRequests'],
  savedMeals: {} as McpDeps['savedMeals'],
  savedRoutes: {} as McpDeps['savedRoutes'],
  settings: {} as McpDeps['settings'],
  runNotes: {} as McpDeps['runNotes'],
  water: {} as McpDeps['water'],
  nutritionPlan: {} as McpDeps['nutritionPlan'],
  planDrafts: {} as McpDeps['planDrafts'],
  gear: {} as McpDeps['gear'],
};

const GATED_TOOLS = [
  'list_food_log',
  'log_food',
  'create_session_plan',
  'log_manual_run',
  'undo_manual_run',
  'save_plan_change',
  'search_race_calendar',
  'draft_race_change',
  'set_goals',
  'get_training_load',
  'create_gym_routine',
  'log_gym_workout',
  'log_session',
  'mark_planned_workout',
  'request_gym_workout_edit',
  'request_run_edit',
  'request_gym_routine_edit',
  'request_gym_routine_delete',
  'request_food_entry_edit',
  'list_saved_meals',
  'log_saved_meal',
  'list_saved_routes',
  'list_settings',
  'list_run_notes',
  'request_setting_change',
  'add_water',
  'draft_training_plan',
  'list_gear',
  'retire_gear',
];

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

async function rpc(flags: ToolFlags, method: string, params?: unknown): Promise<Record<string, unknown>> {
  const handler = makeMcpHandler(testDeps({ ...GATED_DEPS, readToolFlags: () => Promise.resolve(flags) }));
  const token = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });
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
  assertEquals(res.status, 200);
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text).result;
}

Deno.test('with every flag on, nothing tools/list or initialize serves names an assistant or sells anything', async () => {
  const off = await rpc(everyFlag(false), 'tools/list');
  const on = await rpc(everyFlag(true), 'tools/list');
  const tools = on.tools as Array<{ name: string }>;
  const names = new Set(tools.map((t) => t.name));
  const offNames = new Set((off.tools as Array<{ name: string }>).map((t) => t.name));
  for (const name of GATED_TOOLS) {
    assert(names.has(name), `${name} was not served, so its group went unread`);
    assert(!offNames.has(name), `${name} is served with every flag off, so it shows no gated group was read`);
  }
  const hello = await rpc(everyFlag(true), 'initialize', {
    protocolVersion: '2025-06-18',
    capabilities: {},
    clientInfo: { name: 'guard', version: '1' },
  });
  const problems: string[] = [];
  for (const [where, value] of [...tools.map((t) => [t.name, t] as const), ['initialize', hello] as const]) {
    for (const s of strings(value)) {
      const named = s.match(ASSISTANT);
      if (named) problems.push(`${where} names "${named[0]}": ${s.slice(0, 80)}`);
      for (const term of commerceIn(s)) problems.push(`${where} mentions ${term}: ${s.slice(0, 80)}`);
    }
  }
  assertEquals(problems, []);
});

Deno.test('no line of connector code names an assistant outside the allowlist, or sells anything', async () => {
  const problems: string[] = [];
  const used = new Set<number>();
  let files = 0;
  for await (const entry of Deno.readDir(HERE)) {
    if (!entry.isFile || !entry.name.endsWith('.ts') || entry.name.endsWith('.test.ts')) continue;
    files++;
    const lines = (await Deno.readTextFile(new URL(entry.name, HERE))).split('\n');
    lines.forEach((raw, i) => {
      const line = raw.trim();
      if (line.startsWith('//')) return;
      const at = `${entry.name}:${i + 1}`;
      for (const term of commerceIn(line)) problems.push(`${at} mentions ${term}`);
      const named = line.match(ASSISTANT);
      if (!named) return;
      const allowed = ASSISTANT_ALLOWED.findIndex((a) => a.file === entry.name && a.line.test(line));
      if (allowed < 0) problems.push(`${at} names "${named[0]}"`);
      else used.add(allowed);
    });
  }
  assert(files > 20, `read only ${files} source files`);
  ASSISTANT_ALLOWED.forEach((a, i) => {
    if (!used.has(i)) problems.push(`allowlist entry for ${a.file} matches no line any more (${a.why})`);
  });
  assertEquals(problems, []);
});

// A word matcher whose strings are patterns, never shown: "Schläge pro Minute"
// is German for beats a minute.
const PATTERNS_ONLY = 'private.mcp_mentions_heart_rate';

// A format() template whose `%1$I` positions read as an amount of money. It
// builds an insert and no reply holds it; reached through the approval
// public.mcp_answer_change_request shares with the app (decisions § 3563).
const FORMAT_ONLY = 'private.insert_saved_rows';

function sqlProblems(functions: Map<string, SqlFunction[]>): string[] {
  const problems: string[] = [];
  for (const [name, defs] of functions) {
    if (name === PATTERNS_ONLY || name === FORMAT_ONLY) continue;
    for (const { file, text } of defs) {
      for (const s of sqlStrings(text)) {
        const named = s.match(ASSISTANT);
        if (named) problems.push(`${name} (${file}) names "${named[0]}": ${s.slice(0, 80)}`);
        for (const term of commerceIn(s)) problems.push(`${name} (${file}) mentions ${term}: ${s.slice(0, 80)}`);
      }
    }
  }
  return problems;
}

Deno.test('no text in a connector SQL function, as last defined, names an assistant or sells anything', async () => {
  const live = liveFunctions(await readMigrations());

  const index = await Deno.readTextFile(new URL('index.ts', HERE));
  const called = new Set([...index.matchAll(/\.rpc\(\s*'(\w+)'/g)].map((m) => m[1]));
  assert(called.size > 30, `found only ${called.size} functions the connector calls`);
  for (const name of called) assert(live.get(`public.${name}`)?.size, `${name} is called but no migration defines it`);

  const functions = connectorFunctions(live, called);
  // A helper with no mcp_ prefix, in a migration whose name has none either.
  assert(functions.has('private.plan_change_fields'), 'the functions a connector function calls went unread');
  assert(functions.has(PATTERNS_ONLY), `${PATTERNS_ONLY} is gone: drop its exemption`);
  assert(functions.has(FORMAT_ONLY), `${FORMAT_ONLY} is no longer reached: drop its exemption`);
  assertEquals(sqlProblems(functions), []);
});

Deno.test('the SQL reading follows calls, replacements and every way of raising', () => {
  const problems = (...sqls: string[]) =>
    sqlProblems(connectorFunctions(liveFunctions(sqls.map((sql, i) => ({ name: `${i}.sql`, sql }))), ['connector_entry']));
  const fn = (name: string, body: string) =>
    `create or replace function ${name}(p text default 'a, b') returns void language plpgsql as $$ begin ${body} end; $$;`;
  const named = fn('public.mcp_a', "raise exception 'Ask Claude; it''s off.' using errcode = 'MCPF1';");
  const clean = fn('public.mcp_a', "raise exception 'Ask a connected app.';");

  assertEquals(problems(named).length, 1);
  assertEquals(problems(named, clean), [], 'a replaced definition is not read');
  assertEquals(problems(clean, named).length, 1, 'the latest definition is');
  assertEquals(problems(named, 'drop function if exists public.mcp_a(text);'), [], 'nor a dropped one');
  assertEquals(problems(named, 'drop function public.mcp_a(text, uuid);').length, 1, 'dropping another overload leaves it');
  assertEquals(problems(fn('public.mcp_a', "raise exception using errcode = 'MCPF1', message = 'Upgrade first.';")).length, 1);
  assertEquals(problems(fn('public.mcp_a', "return query select 'In ChatGPT'::text;")).length, 1);
  assertEquals(problems(fn('public.mcp_a', "-- Claude's own\n null; /* Pro */")), [], 'comments are not text');
  assertEquals(problems(fn('private.helper', "raise exception 'Claude';")), [], 'nothing of the connector calls it');
  assertEquals(
    problems(fn('private.helper', "raise exception 'Claude';"), fn('connector_entry', 'perform private.helper(p);')).length,
    1,
  );
});

Deno.test('the guard catches what it is for', () => {
  const sells: Record<string, string> = {
    'Needs Threkir Pro.': 'Pro',
    'A premium tool': 'premium',
    'Upgrade to log more.': 'upgrade',
    'your subscription': 'subscription',
    'behind the paywall': 'paywall',
    'the price of a plan': 'price',
    'for paid accounts': 'paying',
    'on the free plan': 'a free plan',
    'on a higher tier': 'a tier',
    'Start a trial': 'a trial',
    'with a membership': 'membership',
    'Needs Threkir Plus.': 'Plus',
    'to unlock this tool': 'unlocking',
    'Buy more calls': 'buying',
    'at no extra cost': 'a cost',
    'for a small fee': 'a fee',
    'the billing page': 'billing',
    'Only $5 a month': 'an amount of money',
  };
  for (const [text, term] of Object.entries(sells)) assertEquals(commerceIn(text), [term], text);
  assertEquals(new Set(Object.values(sells)), new Set(COMMERCE.map(([name]) => name)), 'a word with no example');
  for (const text of ['Protein in grams', 'a process', 'the free text', 'at most 50 plans a day', 'progress', 'a 5K time trial', 'distance plus moving time', 'feed', 'a frontier']) {
    assertEquals(commerceIn(text), [], text);
  }
  for (const text of ['Claude cannot see', 'in ChatGPT', 'made_by_claude']) assert(ASSISTANT.test(text), text);
});
