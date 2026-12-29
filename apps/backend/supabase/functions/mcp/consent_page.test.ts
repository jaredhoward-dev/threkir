/// What an older consent page lets each tool do (issue #1684 P0.6, decisions
/// § 3189, and § 3571 for page 5). mcp_consent_page_test.sql pins the database's half.

import { assert, assertEquals, assertStringIncludes, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { PAGE_REFUSAL, PAGE_UNREAD, pageRefusal, parseConsentPage, partialNote, TOOL_PAGES } from './consent_page.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import { testDeps, TEST_RESOURCE } from './test_deps.ts';
import { TOOL_EFFECTS } from './test_tool_effects.ts';

const b64 = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${b64({ alg: 'ES256' })}.${
  b64({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' })
}.sig`;

// deno-lint-ignore no-explicit-any
async function call(deps: Partial<McpDeps>, name: string): Promise<any> {
  const res = await makeMcpHandler(testDeps(deps))(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${TOKEN}`,
        'content-type': 'application/json',
        accept: 'application/json, text/event-stream',
        'mcp-protocol-version': '2025-06-18',
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: {} } }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text).result;
}

Deno.test('every tool says which page first listed it, and nothing else does', () => {
  assertEquals(Object.keys(TOOL_PAGES).sort(), Object.keys(TOOL_EFFECTS).sort());
});

Deno.test('a tool the page did not list is refused before it reads, and the call is recorded as refused', async () => {
  const outcomes: string[] = [];
  let read = 0;
  const result = await call({
    readConsentPage: () => Promise.resolve(1),
    recordToolCall: (_t, c) => {
      outcomes.push(`${c.tool} ${c.outcome}`);
      return Promise.resolve();
    },
    gym: {
      readTrainingPrefs: () => Promise.resolve(null),
      listGymWorkouts: () => {
        read++;
        return Promise.resolve([]);
      },
      listGymRoutines: () => Promise.resolve([]),
    },
  }, 'list_gym_workouts');
  assertEquals([result.isError, result.content[0].text], [true, PAGE_REFUSAL]);
  assertStringIncludes(PAGE_REFUSAL, 'chooses Allow on the Threkir page');
  assertEquals([read, outcomes], [0, ['list_gym_workouts refused']]);
});

Deno.test('on the newer page the same tool answers, with no note', async () => {
  const result = await call({ readConsentPage: () => Promise.resolve(2) }, 'list_gym_workouts');
  assertEquals([result.isError, JSON.stringify(result).includes('not_shared')], [undefined, false]);
});

Deno.test('a tool the old page listed in part answers and names what is missing', async () => {
  const result = await call({ readConsentPage: () => Promise.resolve(1) }, 'list_recent_runs');
  assertEquals(result.isError, undefined);
  assertStringIncludes(result.structuredContent.not_shared, 'hidden_activity_count');
  assertStringIncludes(result.content.at(-1).text, 'means not shared, not none');
});

Deno.test('the page is read per request, so approving again works at once', async () => {
  let page = 1;
  const deps = { readConsentPage: () => Promise.resolve(page) };
  assertEquals((await call(deps, 'list_gym_routines')).isError, true);
  page = 2;
  assertEquals((await call(deps, 'list_gym_routines')).isError, undefined);
});

Deno.test('an unread page refuses what only a newer page listed, without blaming the runner\'s approval', async () => {
  const failing = { readConsentPage: () => Promise.reject(new Error('PGRST202')) };
  const refused = await call(failing, 'list_gym_workouts');
  assertEquals([refused.isError, refused.content[0].text], [true, PAGE_UNREAD]);
  assertEquals((await call(failing, 'list_session_plans')).isError, undefined);
  assertStringIncludes(partialNote('get_run', undefined)!, 'could not check');
});

Deno.test('an unregistered tool is refused on every page, and only a whole version is read', () => {
  assertEquals([1, 2, 99].map((p) => pageRefusal('future_tool', p)), [PAGE_REFUSAL, PAGE_REFUSAL, PAGE_REFUSAL]);
  assertEquals(parseConsentPage(3), 3);
  for (const bad of [null, '2', 0, 1.5, true, {}]) assertThrows(() => parseConsentPage(bad));
});

Deno.test('index.ts reads the page as the token', async () => {
  assert((await Deno.readTextFile(new URL('index.ts', import.meta.url))).includes(".rpc('mcp_consent_page')"));
});

/// The newest body of a function across the migrations, as the database ends up with it.
async function newestBody(name: string): Promise<string> {
  const dir = new URL('../../migrations/', import.meta.url);
  const files: string[] = [];
  for await (const f of Deno.readDir(dir)) if (f.name.endsWith('.sql')) files.push(f.name);
  let body = '';
  for (const f of files.sort()) {
    const sql = await Deno.readTextFile(new URL(f, dir));
    const at = sql.lastIndexOf(`create or replace function ${name}(`);
    if (at >= 0) body = sql.slice(at, sql.indexOf('\n$$;', at));
  }
  return body;
}

Deno.test('page 5 adds the question in the chat and moves nothing a page 4 app had (decisions § 3571)', async () => {
  assert(/as \$\$\s*select 5;?\s*$/.test(await newestBody('private.mcp_newest_consent_page')));
  const listing = await newestBody('private.mcp_first_page_listing');
  const pages = Object.fromEntries([...listing.matchAll(/when '([a-z_]+)' then (\d+)/g)].map((m) => [m[1], Number(m[2])]));
  assertEquals(Object.entries(pages).filter(([, page]) => page > 4), [['chat_question', 5]]);
  assertEquals([pages.run_notes, pages.manual_run_undo, pages.own_data_write], [4, 4, 3]);
  assertStringIncludes(await newestBody('private.mcp_chat_question_enabled'), "private.mcp_page_lists('chat_question')");
  // No tool is page 5's alone: a page 4 app is refused no tool it had.
  assertEquals(Object.values(TOOL_PAGES).filter((page) => page > 4), []);
  assertEquals([4, 5].map((page) => pageRefusal('list_run_notes', page)), [null, null]);
});
