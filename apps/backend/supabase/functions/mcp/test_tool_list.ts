/// Every tool the connector can serve, read from the server itself: what
/// tools/list answers with every flag on, and which flags each tool needs,
/// found by turning one flag off at a time. `scripts/gen_claude_tool_list.mjs`
/// runs this file to write `integrations/claude/tools.json`, and
/// tool_list.test.ts holds that file to it.
///
/// Run: `deno run --no-check --allow-read --allow-env test_tool_list.ts`

import { makeMcpHandler, type McpDeps } from './handler.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { TOOL_FLAGS, type ToolFlag, type ToolFlags } from './tool_flags.ts';

export type ListedTool = {
  name: string;
  title: string | null;
  description: string;
  annotations: Record<string, unknown>;
  /// Every flag that must be on for the tool to be served; none means always.
  flags: ToolFlag[];
};

type Served = { name: string; title?: string; description?: string; annotations?: Record<string, unknown> };

/// Stands in for a dependency group: registering a tool only needs it to be
/// there, and listing never calls it.
function present(): unknown {
  const fn = () => Promise.resolve(undefined);
  return new Proxy(fn, { get: (_t, key) => (key === 'then' ? undefined : present()) });
}

/// The handler's own settings, which must stay unset rather than be stood in for.
const UNSET = new Set(['now', 'readAgeState', 'reportFailure']);

function everyDependency(): McpDeps {
  const base = testDeps() as unknown as Record<string | symbol, unknown>;
  return new Proxy(base, {
    get: (target, key) => (key in target ? target[key] : typeof key === 'symbol' || UNSET.has(key) ? undefined : present()),
  }) as unknown as McpDeps;
}

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

async function served(flags: ToolFlags): Promise<Served[]> {
  const deps = everyDependency();
  const handler = makeMcpHandler(
    new Proxy(deps, {
      get: (target, key) => (key === 'readToolFlags' ? () => Promise.resolve(flags) : Reflect.get(target, key)),
    }),
  );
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
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  const body = JSON.parse(data ? data.slice(6) : text);
  if (!Array.isArray(body?.result?.tools)) throw new Error(`tools/list did not answer with tools: ${text.slice(0, 300)}`);
  return body.result.tools;
}

const flagsWith = (on: (flag: ToolFlag) => boolean) => Object.fromEntries(TOOL_FLAGS.map((f) => [f, on(f)])) as ToolFlags;

export async function servedToolList(): Promise<ListedTool[]> {
  const all = await served(flagsWith(() => true));
  const needs = new Map<string, ToolFlag[]>(all.map((t) => [t.name, []]));
  for (const flag of TOOL_FLAGS) {
    const without = new Set((await served(flagsWith((f) => f !== flag))).map((t) => t.name));
    for (const t of all) if (!without.has(t.name)) needs.get(t.name)!.push(flag);
  }
  // Turning one flag off finds "all of these"; a tool served under either of
  // two flags would look like it needs neither, so each answer is held to a
  // server with only those flags on.
  const servedUnder = new Map<string, Set<string>>();
  for (const t of all) {
    const flags = needs.get(t.name)!;
    const key = flags.join(',');
    if (!servedUnder.has(key)) {
      servedUnder.set(key, new Set((await served(flagsWith((f) => flags.includes(f)))).map((s) => s.name)));
    }
    if (!servedUnder.get(key)!.has(t.name)) {
      throw new Error(`${t.name} is not served with only [${key}] on: its flags are not a plain "all of these"`);
    }
  }
  return all
    .map((t) => ({
      name: t.name,
      title: t.title ?? null,
      description: t.description ?? '',
      annotations: t.annotations ?? {},
      flags: needs.get(t.name)!,
    }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

if (import.meta.main) console.log(JSON.stringify(await servedToolList()));
