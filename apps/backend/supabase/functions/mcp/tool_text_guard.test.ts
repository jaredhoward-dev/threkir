/// What the connector says must fit any assistant a runner connects, and must
/// sell nothing: directory rules (OpenAI's among them) refuse a tool whose
/// text mentions a paid tier, a price or an upgrade (decisions § 3152).
///
/// Three readings, none needing a database: every string tools/list serves
/// with every tool flag on; every line of code in this folder's sources, where
/// the refusals and notices are written; and the messages the connector's
/// migrations raise, which reach the assistant word for word.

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
  ['paid plan', /\b(paid|free) (plan|tier|trial|version|account)s?\b/i],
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

Deno.test('no message a connector migration raises sells anything', async () => {
  const dir = new URL('../../migrations/', import.meta.url);
  const problems: string[] = [];
  let messages = 0;
  for await (const entry of Deno.readDir(dir)) {
    if (!entry.isFile || !/_mcp_.*\.sql$/.test(entry.name)) continue;
    const sql = await Deno.readTextFile(new URL(entry.name, dir));
    for (const m of sql.matchAll(/raise exception\s+'((?:[^']|'')*)'/gi)) {
      messages++;
      for (const term of commerceIn(m[1])) problems.push(`${entry.name} mentions ${term}: ${m[1].slice(0, 80)}`);
    }
  }
  assert(messages > 20, `read only ${messages} raised messages`);
  assertEquals(problems, []);
});

Deno.test('the guard catches what it is for', () => {
  for (const text of ['Needs Threkir Pro.', 'Upgrade to log more.', 'Only $5 a month', 'a paid plan', 'your subscription']) {
    assert(commerceIn(text).length > 0, text);
  }
  for (const text of ['Protein in grams', 'a process', 'the free text', 'at most 50 plans a day', 'progress']) {
    assertEquals(commerceIn(text), [], text);
  }
  for (const text of ['Claude cannot see', 'in ChatGPT', 'made_by_claude']) assert(ASSISTANT.test(text), text);
});
