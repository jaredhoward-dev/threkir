import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { GymWriteError } from './gym_tools.ts';
import { makeMcpHandler } from './handler.ts';
import { RUN_NOTE_MAX, RUN_NOTES_TEXT_NOTICE, type RunNotesDeps, type RunNotesRow, runNotesView } from './run_notes_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';

const MIGRATION = new URL('../../migrations/20280727100000_mcp_run_notes.sql', import.meta.url);
const NOT_ALLOWED =
  'The runner has not allowed this app to read the titles and notes of their runs. Only they can change that, in Threkir under Settings, Integrations, Connected apps.';
const SWITCHED_OFF = 'Run titles and notes are not switched on for connected apps.';

const STORED: RunNotesRow = {
  runs: [
    {
      run_id: '7f000000-0000-4000-8000-0000000000c2',
      started_at: '2028-07-02T08:00:00+00:00',
      title: 'Tempo',
      title_held_back: false,
      notes: null,
      notes_held_back: true,
      notes_cut_short: false,
    },
    {
      run_id: '7f000000-0000-4000-8000-0000000000c1',
      started_at: '2028-07-01T08:00:00+00:00',
      title: 'River loop',
      title_held_back: false,
      notes: 'Legs felt heavy after the flight',
      notes_held_back: false,
      notes_cut_short: false,
    },
  ],
  held_back: 1,
  more: false,
};
/// What a title or note would look like anywhere in a reply.
const WORDS = /Tempo|River loop|Legs felt|152 bpm|heavy/;

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; row?: unknown; page?: number } = {}) {
  const calls: Array<{ token: string; limit: number; before: string | null }> = [];
  const runNotes: RunNotesDeps = {
    list: (token, limit, before) => {
      calls.push({ token, limit, before });
      return o.fail ? Promise.reject(o.fail) : Promise.resolve((o.row ?? STORED) as RunNotesRow);
    },
  };
  const handler = makeMcpHandler(
    testDeps({
      runNotes,
      readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, ...(o.flags ?? { run_notes: true }) }),
      ...(o.page === undefined ? {} : { readConsentPage: () => Promise.resolve(o.page as number) }),
    }),
  );
  return { handler, calls };
}

const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

// deno-lint-ignore no-explicit-any
async function rpc(handler: (r: Request) => Promise<Response>, method: string, params?: unknown): Promise<any> {
  const res = await handler(
    new Request(TEST_RESOURCE, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-06-18',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, ...(params ? { params } : {}) }),
    }),
  );
  const text = await res.text();
  const data = text.split('\n').find((l) => l.startsWith('data: '));
  return JSON.parse(data ? data.slice(6) : text);
}
const call = (handler: (r: Request) => Promise<Response>, args: Record<string, unknown> = {}) =>
  rpc(handler, 'tools/call', { name: 'list_run_notes', arguments: args });
const listed = async (flags: Partial<ToolFlags>) =>
  (await rpc(setup({ flags }).handler, 'tools/list')).result.tools.map((t: { name: string }) => t.name).includes('list_run_notes');

Deno.test('list_run_notes is served only on the run_notes flag', async () => {
  assertEquals(await listed({ run_notes: true }), true);
  assertEquals(await listed({}), false);
  assertEquals(await listed({ settings: true, own_data_write: true, training_write: true, gear: true }), false);
});

Deno.test('with the switch off a call sends nothing of a title or note, and the function is never asked', async () => {
  const { handler, calls } = setup({ flags: {} });
  const res = await call(handler);
  assert(res.error || res.result?.isError, 'the call is refused');
  assert(!WORDS.test(JSON.stringify(res)), 'no title or note in the refusal');
  assertEquals(calls, []);
});

Deno.test('while the runner has not allowed the app, the refusal is the fixed sentence and nothing else', async () => {
  for (const sentence of [NOT_ALLOWED, SWITCHED_OFF]) {
    const { handler } = setup({ fail: new GymWriteError('MCPF1', sentence) });
    const res = await call(handler);
    assertEquals(res.result.isError, true);
    assertEquals(res.result.content, [{ type: 'text', text: sentence }]);
    assertEquals(res.result.structuredContent, undefined);
    assert(!WORDS.test(JSON.stringify(res)));
  }
});

Deno.test('the refusals here are the ones the function raises', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  for (const sentence of [NOT_ALLOWED, SWITCHED_OFF]) assertStringIncludes(sql, `raise exception '${sentence}'`);
});

Deno.test('an app approved on an older page is refused before the function is asked', async () => {
  const { handler, calls } = setup({ page: 3 });
  const res = await call(handler);
  assert(res.error || res.result?.isError);
  assert(!WORDS.test(JSON.stringify(res)));
  assertEquals(calls, []);
});

Deno.test('a failure that is not a refusal carries no title or note either', async () => {
  const { handler } = setup({ fail: new Error('River loop: Legs felt heavy, 152 bpm') });
  const res = await call(handler);
  assert(res.error || res.result?.isError);
  assert(!WORDS.test(JSON.stringify(res)), JSON.stringify(res));
});

Deno.test('allowed, it returns titles and notes as quoted data and says what was held back', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, { limit: 5, before: '2028-07-03T00:00:00Z' });
  assertEquals(calls, [{ token: TOKEN, limit: 5, before: '2028-07-03T00:00:00Z' }]);
  const body = res.result.structuredContent;
  assertEquals(body.about_text, RUN_NOTES_TEXT_NOTICE);
  assertEquals(body.held_back, 1);
  assertEquals(body.more, false);
  assertEquals(body.runs[0], { ...STORED.runs[0] });
  assertEquals(body.runs[1].notes, 'Legs felt heavy after the flight');
  assertEquals(JSON.parse(res.result.content[0].text), body);
  const tool = (await rpc(handler, 'tools/list')).result.tools.find((t: { name: string }) => t.name === 'list_run_notes');
  assertStringIncludes(tool.description, RUN_NOTES_TEXT_NOTICE);
  assertStringIncludes(tool.description, 'health');
  assertEquals(tool.annotations.readOnlyHint, true);
});

Deno.test('text marked held back never leaves, whatever the function returned, and nothing else of the row does', () => {
  const view = runNotesView({
    runs: [
      { ...STORED.runs[0], notes: 'Held 152 bpm through the middle', avg_bpm: 152, metadata: { notes: '152 bpm' } } as never,
      { ...STORED.runs[1], title_held_back: undefined, notes: 'x'.repeat(RUN_NOTE_MAX + 50) } as never,
      { title: 'no id' } as never,
    ],
    held_back: 0,
    more: true,
  });
  assertEquals(view.runs.length, 2);
  assert(!JSON.stringify(view).includes('152'));
  assertEquals(Object.keys(view.runs[0]).sort(), ['notes', 'notes_cut_short', 'notes_held_back', 'run_id', 'started_at', 'title', 'title_held_back']);
  assertEquals([view.runs[1].title, view.runs[1].title_held_back], [null, true], 'a title with no mark counts as held back');
  assertEquals(view.runs[1].notes?.length, RUN_NOTE_MAX);
  assertEquals(view.held_back, 2);
  assertEquals(view.more, true);
  assertEquals(runNotesView(null as never).runs, []);
});

Deno.test('a before that is not a time is refused without asking', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, { before: 'yesterday' });
  assert(res.error || res.result?.isError);
  assertEquals(calls, []);
});
