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
  {
    file: 'gym_tools.ts',
    line: /^(made_by_claude: boolean;|made_by_connected_app: r\.made_by_claude,)$/,
    why: 'the column public.mcp_list_gym_routines returns; the tool serves it as made_by_connected_app',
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

const ALL_FLAGS = Object.fromEntries(TOOL_FLAGS.map((f) => [f, true])) as ToolFlags;

/// Registering a tool reads none of its dependencies, so empty ones are enough
/// to get every gated tool into tools/list. A new optional group in McpDeps is
/// added here, and to GATED_TOOLS, which fails when its tool is not served.
const GATED_DEPS: Partial<McpDeps> = {
  nutrition: {} as McpDeps['nutrition'],
  planWrites: {} as McpDeps['planWrites'],
  foodWrites: {} as McpDeps['foodWrites'],
  trainingWrites: {} as McpDeps['trainingWrites'],
  planChanges: {} as McpDeps['planChanges'],
  goals: {} as McpDeps['goals'],
  gymWrites: {} as McpDeps['gymWrites'],
  planDrafts: {} as McpDeps['planDrafts'],
};

const GATED_TOOLS = [
  'list_food_log',
  'log_food',
  'create_session_plan',
  'log_manual_run',
  'save_plan_change',
  'set_goals',
  'create_gym_routine',
  'draft_training_plan',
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
  const off = await rpc(Object.fromEntries(TOOL_FLAGS.map((f) => [f, false])) as ToolFlags, 'tools/list');
  const on = await rpc(ALL_FLAGS, 'tools/list');
  const tools = on.tools as Array<{ name: string }>;
  const names = new Set(tools.map((t) => t.name));
  const offNames = new Set((off.tools as Array<{ name: string }>).map((t) => t.name));
  for (const name of GATED_TOOLS) {
    assert(names.has(name), `${name} was not served, so its group went unread`);
    assert(!offNames.has(name), `${name} is served with every flag off, so it shows no gated group was read`);
  }
  const hello = await rpc(ALL_FLAGS, 'initialize', {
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

const SQL_TOKEN =
  /(?<comment>--[^\n]*|\/\*[\s\S]*?\*\/)|(?<string>'(?:[^']|'')*')|(?<dollar>\$(?<tag>\w*)\$[\s\S]*?\$\k<tag>\$)|"[^"]*"|\w+|\s+|[\s\S]/g;

/// Each `;`-ended statement of a migration without its comments. A function
/// body is one dollar-quoted token, so a `;` inside it ends nothing.
function statements(sql: string): string[] {
  const out: string[] = [];
  let current = '';
  for (const m of sql.matchAll(SQL_TOKEN)) {
    if (m[0] === ';') {
      out.push(current.trim());
      current = '';
    } else current += m.groups!.comment ? ' ' : m[0];
  }
  out.push(current.trim());
  return out;
}

/// The number of arguments in the parenthesised list `text` opens with, which
/// tells overloads apart.
function arity(text: string): number {
  let depth = 0;
  let commas = 0;
  let any = false;
  for (const m of text.matchAll(SQL_TOKEN)) {
    if (m[0] === '(') depth++;
    else if (m[0] === ')') {
      if (--depth === 0) break;
    } else if (m[0] === ',' && depth === 1) commas++;
    else if (depth > 0 && m[0].trim() !== '') any = true;
  }
  return any ? commas + 1 : 0;
}

type SqlFunction = { file: string; text: string };

/// Every function the migrations leave in the database, by name and then by
/// argument count: a later create replaces an earlier one and a drop removes
/// it, so text a newer migration has replaced is never read.
function liveFunctions(files: Array<{ name: string; sql: string }>): Map<string, Map<number, SqlFunction>> {
  const live = new Map<string, Map<number, SqlFunction>>();
  const qualified = (name: string) => (name.includes('.') ? name : `public.${name}`).toLowerCase();
  for (const { name: file, sql } of files) {
    for (const text of statements(sql)) {
      const created = text.match(/^create\s+(?:or\s+replace\s+)?function\s+([\w.]+)\s*(?=\()/i);
      if (created) {
        const name = qualified(created[1]);
        if (!live.has(name)) live.set(name, new Map());
        live.get(name)!.set(arity(text.slice(created[0].length)), { file, text });
        continue;
      }
      if (!/^drop\s+function\b/i.test(text)) continue;
      for (const m of text.replace(/^drop\s+function\s+(if\s+exists\s+)?/i, '').matchAll(/([\w.]+)\s*(\([^)]*\))/g)) {
        live.get(qualified(m[1]))?.delete(arity(m[2]));
      }
    }
  }
  return live;
}

/// The connector's functions wherever they are defined: each one the Edge
/// Function calls or that carries the mcp_ prefix, and every function those
/// call in turn, since a helper's refusal reaches the assistant the same way.
function connectorFunctions(
  live: Map<string, Map<number, SqlFunction>>,
  called: Iterable<string>,
): Map<string, SqlFunction[]> {
  const reached = new Map<string, SqlFunction[]>();
  const queue = [...called].map((n) => `public.${n}`);
  for (const name of live.keys()) if (/\.mcp_/.test(name)) queue.push(name);
  while (queue.length > 0) {
    const name = queue.pop()!;
    const defs = [...(live.get(name)?.values() ?? [])];
    if (reached.has(name) || defs.length === 0) continue;
    reached.set(name, defs);
    for (const { text } of defs) {
      for (const m of text.matchAll(/\b((?:public|private)\.\w+)\s*\(/gi)) queue.push(m[1].toLowerCase());
    }
  }
  return reached;
}

/// Every string literal in a function, its body's comments left out. A refusal
/// is a literal however it is raised: `raise exception '…'`, `using message =`,
/// or a text column the Edge Function raises itself (mcp_log_manual_run).
function sqlStrings(text: string): string[] {
  const out: string[] = [];
  for (const m of text.matchAll(SQL_TOKEN)) {
    const { string, dollar, tag } = m.groups!;
    if (string) out.push(string.slice(1, -1).replaceAll("''", "'"));
    else if (dollar) out.push(...sqlStrings(dollar.slice(tag.length + 2, -(tag.length + 2))));
  }
  return out;
}

function sqlProblems(functions: Map<string, SqlFunction[]>): string[] {
  const problems: string[] = [];
  for (const [name, defs] of functions) {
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
  const dir = new URL('../../migrations/', import.meta.url);
  const names: string[] = [];
  for await (const entry of Deno.readDir(dir)) if (entry.isFile && entry.name.endsWith('.sql')) names.push(entry.name);
  const files = [];
  for (const name of names.sort()) files.push({ name, sql: await Deno.readTextFile(new URL(name, dir)) });
  const live = liveFunctions(files);

  const index = await Deno.readTextFile(new URL('index.ts', HERE));
  const called = new Set([...index.matchAll(/\.rpc\(\s*'(\w+)'/g)].map((m) => m[1]));
  assert(called.size > 30, `found only ${called.size} functions the connector calls`);
  for (const name of called) assert(live.get(`public.${name}`)?.size, `${name} is called but no migration defines it`);

  const functions = connectorFunctions(live, called);
  // A helper with no mcp_ prefix, in a migration whose name has none either.
  assert(functions.has('private.plan_change_fields'), 'the functions a connector function calls went unread');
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
