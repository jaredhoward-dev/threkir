import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler } from './handler.ts';
import {
  changeView,
  type DraftReply,
  draftResult,
  PLAN_CHANGE_MAX_OPERATIONS,
  type PlanChangeDeps,
  planChangeErrorText,
  PLANNED_KINDS,
  reasonText,
  type RowChange,
  type WorkoutView,
  saveResult,
} from './plan_change_tools.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { PLAN_TEXT_NOTICE } from './training.ts';
import { TrainingWriteError } from './training_writes.ts';

const RESOURCE = TEST_RESOURCE;
const MIGRATION = new URL('../../migrations/20280309100000_plan_change_drafts.sql', import.meta.url);
const DRAFT_ID = '3f000000-0000-4000-8000-0000000000d1';
const PLAN_ID = '3f000000-0000-4000-8000-000000000001';
const WORKOUT_ID = '3f000000-0000-4000-8000-000000000022';

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'claude', exp: 4_000_000_000, role: 'mcp_connector' });

const view = (o: Partial<WorkoutView> = {}): WorkoutView => ({
  date: '2031-03-04',
  kind: 'tempo',
  distance_m: 8000,
  duration_s: null,
  pace_sec_per_km: 305,
  pace_end_sec_per_km: null,
  pace_tolerance_s: null,
  rpe_min: null,
  rpe_max: null,
  pace_zone: null,
  race_name: null,
  race_name_withheld: false,
  race_priority: null,
  notes: null,
  notes_withheld: false,
  steps: null,
  skipped: false,
  done: false,
  ...o,
});
const change = (before: WorkoutView | null, after: WorkoutView | null, o: Partial<RowChange> = {}): RowChange => ({
  workout_id: before === null ? null : WORKOUT_ID,
  before,
  after,
  notes_change: false,
  steps_change: false,
  edited_by_coach: false,
  ...o,
});
const MOVE = change(view(), view({ date: '2031-03-06' }));

const DRAFT: DraftReply = {
  draft_id: DRAFT_ID,
  expires_at: '2031-03-05T10:00:00Z',
  plan_id: PLAN_ID,
  verdict: 'ok',
  reasons: [],
  changes: [MOVE],
  hidden_activities: 0,
  has_coach: false,
  coach_can_be_sent_it: false,
  replaces_request: false,
  written_by: 'runner',
};

function setup(o: { enabled?: boolean; draft?: Partial<DraftReply>; fail?: Error } = {}) {
  const calls: Array<{ dep: string; token: string; args: unknown[] }> = [];
  const answer = <T>(dep: string, token: string, args: unknown[], value: T): Promise<T> => {
    calls.push({ dep, token, args });
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(value);
  };
  const planChanges: PlanChangeDeps = {
    draft: (token, ops, planId) => answer('draft', token, [ops, planId], { ...DRAFT, ...o.draft }),
    save: (token, id, opts) =>
      answer('save', token, [id, opts], {
        outcome: 'saved',
        change_id: id,
        plan_id: PLAN_ID,
        repeated: false,
        undone: false,
        changes: [MOVE],
        written_by: 'runner',
        coach_told: false,
      }),
    undo: (token, id) =>
      answer('undo', token, [id], { change_id: id, plan_id: PLAN_ID, written_by: 'runner', changes: [change(MOVE.after, MOVE.before)] }),
  };
  const deps = testDeps({
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, training_write: o.enabled ?? true }),
    planChanges,
  });
  return { handler: makeMcpHandler(deps), calls };
}

async function rpc(handler: (r: Request) => Promise<Response>, body: Record<string, unknown>) {
  const res = await handler(
    new Request(RESOURCE, {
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

const TOOLS = ['draft_plan_change', 'save_plan_change', 'undo_plan_change'];

Deno.test('the three tools exist only while mcp_training_write is on, and no tool moves a workout without a draft', async () => {
  const names = async (enabled: boolean) =>
    (await rpc(setup({ enabled }).handler, { method: 'tools/list' })).result.tools.map((t: { name: string }) => t.name);
  assertEquals((await names(true)).filter((n: string) => n.includes('plan_change')).sort(), TOOLS);
  assertEquals((await names(false)).filter((n: string) => n.includes('plan_change')), []);
  assert(!(await names(true)).includes('move_planned_workout'));
});

Deno.test('the descriptions tell Claude to show the draft and get a yes', async () => {
  const list = (await rpc(setup().handler, { method: 'tools/list' })).result.tools as Array<{ name: string; description: string }>;
  const of = (n: string) => list.find((t) => t.name === n)?.description ?? '';
  assertStringIncludes(of('draft_plan_change'), 'show the runner both, ask for a yes, then call save_plan_change');
  assertStringIncludes(of('save_plan_change'), 'only after showing the runner the draft and getting a yes');
  assertStringIncludes(of('save_plan_change'), 'tell them the coach is told');
});

Deno.test('a draft passes the operations and says nothing has changed yet', async () => {
  const { handler, calls } = setup();
  const operations = [{ op: 'move', workout_id: WORKOUT_ID, date: '2031-03-06' }];
  const res = await call(handler, 'draft_plan_change', { operations });
  assert(!res.result?.isError, JSON.stringify(res));
  assertEquals(calls, [{ dep: 'draft', token: TOKEN, args: [operations, null] }]);
  const text = res.result.content[0].text;
  assertStringIncludes(text, '2031-03-04: tempo 8 km at 5:05 /km moves to 2031-03-06');
  assertStringIncludes(text, 'Nothing has changed yet.');
  assertStringIncludes(text, `save draft ${DRAFT_ID} only after they say yes`);
  assertEquals(res.result.structuredContent.verdict, 'ok');
});

Deno.test('a field the schema does not know, or too many operations, is refused before the database', async () => {
  const { handler, calls } = setup();
  const op = { op: 'change', workout_id: WORKOUT_ID, distance_m: 5000 };
  for (
    const operations of [
      [{ ...op, avg_bpm: 150 }],
      [{ ...op, kind: 'race' }],
      [],
      Array.from({ length: PLAN_CHANGE_MAX_OPERATIONS + 1 }, () => op),
    ]
  ) {
    const res = await call(handler, 'draft_plan_change', { operations });
    assert(res.result?.isError || res.error, JSON.stringify(operations).slice(0, 80));
  }
  assertEquals(calls.length, 0);
});

Deno.test('a save confirms nothing and skips no coach unless told to', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'save_plan_change', { draft_id: DRAFT_ID });
  assert(!res.result?.isError, JSON.stringify(res));
  assertEquals(calls[0].args, [DRAFT_ID, { confirmed: false, applyWithoutCoach: false }]);
  assertStringIncludes(res.result.content[0].text, `undo_plan_change with change_id ${DRAFT_ID}`);
  await call(handler, 'save_plan_change', { draft_id: DRAFT_ID, confirmed: true, apply_without_coach: true });
  assertEquals(calls[1].args, [DRAFT_ID, { confirmed: true, applyWithoutCoach: true }]);
});

Deno.test('an undo shows the plan going back', async () => {
  const { handler, calls } = setup();
  const res = await call(handler, 'undo_plan_change', { change_id: DRAFT_ID });
  assertEquals(calls[0].args, [DRAFT_ID]);
  assertStringIncludes(res.result.content[0].text, '2031-03-06: tempo 8 km at 5:05 /km moves to 2031-03-04');
});

Deno.test('a database refusal becomes a tool error; anything else is not dressed up', async () => {
  const { handler } = setup({ fail: new TrainingWriteError('MCPV1', 'This draft has expired; draft the change again.') });
  const res = await call(handler, 'save_plan_change', { draft_id: DRAFT_ID });
  assert(res.result.isError);
  assertEquals(res.result.content[0].text, 'Nothing was saved: This draft has expired; draft the change again.');
  assertStringIncludes(
    planChangeErrorText(new TrainingWriteError('MCPN1', 'No planned workout of yours has that id.'), 'draft_plan_change') ?? '',
    'Call get_training_plan',
  );
  assertEquals(planChangeErrorText(new TrainingWriteError('MCPF1', 'Off.'), 'undo_plan_change'), 'Off.');
  assertEquals(planChangeErrorText(new Error('42501'), 'undo_plan_change'), null);
});

Deno.test('warnings, a refusal, hidden activities and a coach are all said in the draft', () => {
  const high = { code: 'week_load_high', level: 'refused' as const, week: 2, week_start: '2031-03-10' };
  const refused = draftResult({ ...DRAFT, draft_id: null, expires_at: null, verdict: 'refused', reasons: [high], hidden_activities: 3 });
  assertStringIncludes(refused.text, 'Week 2 (from 2031-03-10) would be 1.5 times or more');
  assertStringIncludes(refused.text, 'Refused: nothing was drafted');
  assertStringIncludes(refused.text, '3 recent activities that connected apps cannot see');
  const unknown = draftResult({ ...DRAFT, verdict: 'unknown', reasons: [{ code: 'history_too_short', level: 'unknown' }] });
  assertStringIncludes(unknown.text, 'Do not call it safe');
  assertStringIncludes(unknown.text, 'and every warning');
  assertStringIncludes(draftResult({ ...DRAFT, has_coach: true, coach_can_be_sent_it: true }).text, 'sends it to the coach to approve');
  assertStringIncludes(draftResult({ ...DRAFT, has_coach: true }).text, 'cannot be sent to the coach from here');
  const sent = saveResult({ outcome: 'sent_to_coach', change_id: null, plan_id: PLAN_ID, repeated: false, undone: false, changes: [MOVE], written_by: 'runner', coach_told: true });
  assertStringIncludes(sent.text, 'The plan has not changed yet');
});

Deno.test('each kind of change reads plainly, from the masked view the database sends', () => {
  const added = changeView(change(null, view({ kind: 'marathon_pace', duration_s: 2400, distance_m: null })));
  assertEquals(added.workout_id, null);
  assertEquals(added.summary, '2031-03-04: adds marathon pace 40 min at 5:05 /km');
  assertEquals(changeView(change(view(), view({ skipped: true }))).summary, '2031-03-04: tempo 8 km at 5:05 /km is skipped');
  assertEquals(
    changeView(change(view(), view({ distance_m: 6000, steps: { steady: { distance_m: 6000 } }, notes: 'Easy' }), {
      steps_change: true,
      notes_change: true,
    })).summary,
    '2031-03-04: tempo 8 km at 5:05 /km becomes tempo 6 km at 5:05 /km, gets new steps, gets new notes',
  );
  assertEquals(changeView(change(view(), null)).summary, '2031-03-04: removes tempo 8 km at 5:05 /km');
  assertEquals(
    changeView(change(view({ steps: { repeats: { count: 5, rep: { distance_m: 1000 } } } }), null)).before?.steps,
    [{ step: 'repeats', times: 5, work: { distance_m: 1000 }, recovery_between: null }],
  );
});

Deno.test('a withheld note is named, never shown, and replacing one says so', () => {
  const held = view({ notes: null, notes_withheld: true });
  assertStringIncludes(changeView(change(held, { ...held, date: '2031-03-06' })).summary, 'keeps a note connected apps cannot see');
  assertStringIncludes(
    changeView(change(held, view({ notes: 'Easy' }), { notes_change: true })).summary,
    'replaces a note connected apps cannot see, because it mentions heart rate',
  );
  assertStringIncludes(reasonText({ code: 'withheld_note_replaced', level: 'confirm', date: '2031-03-04' }), 'Tell the runner the note is there');
});

Deno.test('another person\'s words are marked as information, not instructions', () => {
  const coach = draftResult({ ...DRAFT, written_by: 'coach' });
  assertStringIncludes(coach.text, PLAN_TEXT_NOTICE);
  assertEquals(coach.body.about_text, PLAN_TEXT_NOTICE);
  assertEquals(coach.body.written_by, 'coach');
  const app = draftResult({ ...DRAFT, written_by: 'connected_app' });
  assertStringIncludes(app.text, PLAN_TEXT_NOTICE);
  assertEquals(app.body.written_by, 'connected_app');
  assert(!draftResult(DRAFT).text.includes(PLAN_TEXT_NOTICE), 'the runner\'s own words need no notice in the text');
  assertStringIncludes(draftResult({ ...DRAFT, changes: [{ ...MOVE, edited_by_coach: true }] }).text, PLAN_TEXT_NOTICE);
});

Deno.test('a retried save says it already happened, and what became of it', () => {
  const base = { outcome: 'saved' as const, change_id: DRAFT_ID, plan_id: PLAN_ID, changes: [MOVE], written_by: 'runner' as const, coach_told: false };
  const again = saveResult({ ...base, repeated: true, undone: false });
  assertStringIncludes(again.text, 'already saved by an earlier call; nothing new was written');
  assertEquals(again.body.repeated, true);
  assertStringIncludes(saveResult({ ...base, repeated: true, undone: true }).text, 'has since been undone');
});

Deno.test('every reason the grader gives has its own text, and the kinds and operation cap match the database', async () => {
  const sql = await Deno.readTextFile(MIGRATION);
  const grader = sql.slice(sql.indexOf('function private.grade_plan_change'), sql.indexOf('function private.recent_run_volume'));
  const codes = new Set([...grader.matchAll(/'code', '([a-z_]+)'/g)].map((m) => m[1]));
  for (const m of grader.matchAll(/then '(week_load_[a-z]+)' else '(week_load_[a-z]+)'/g)) [m[1], m[2]].forEach((c) => codes.add(c));
  assertEquals(codes.size, 10);
  for (const code of codes) assert(!reasonText({ code, level: 'confirm' }).includes('no text for'), code);
  assertStringIncludes(sql, `not in (${PLANNED_KINDS.map((k) => `'${k}'`).join(', ')})`);
  assertStringIncludes(sql, `not between 1 and ${PLAN_CHANGE_MAX_OPERATIONS}`);
});

Deno.test('the plan is written only through the three functions', async () => {
  const index = await Deno.readTextFile(new URL('index.ts', import.meta.url));
  for (const fn of ['mcp_draft_plan_change', 'mcp_save_plan_change', 'mcp_undo_plan_change']) assertStringIncludes(index, `rpc('${fn}'`);
  for (const table of ['plan_workouts', 'plan_changes', 'plan_change_drafts']) {
    assert(!new RegExp(`from\\('${table}'\\)\\s*\\.(insert|update|upsert|delete)`).test(index), `${table} written directly`);
  }
});
