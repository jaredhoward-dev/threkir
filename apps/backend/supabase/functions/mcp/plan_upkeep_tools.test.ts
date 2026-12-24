import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler } from './handler.ts';
import {
  endedText,
  markedText,
  type MarkedWorkout,
  pausedText,
  type PlanUpkeepDeps,
  planUpkeepErrorText,
  renamedText,
  resumedText,
  type UpkeptPlan,
} from './plan_upkeep_tools.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';
import { TrainingWriteError } from './training_writes.ts';

const PLAN_ID = '5c000000-0000-4000-8000-00000001000b';
const WORKOUT_ID = '5c000000-0000-4000-8000-00000003010b';
const TOOLS = [
  'end_training_plan',
  'mark_planned_workout',
  'pause_training_plan',
  'rename_training_plan',
  'resume_training_plan',
];

const MARKED: MarkedWorkout = {
  workout_id: WORKOUT_ID,
  plan_id: PLAN_ID,
  date: '2026-12-22',
  kind: 'walk_run',
  done: true,
  changed: true,
  run_unlinked: false,
  skip_cleared: false,
};
const PLAN: UpkeptPlan = {
  plan_id: PLAN_ID,
  changed: true,
  status: 'active',
  name: 'Winter 10k',
  name_withheld: false,
  start_date: '2026-12-01',
  end_date: '2027-02-07',
  written_by: 'coach',
};

function setup(o: { flags?: Partial<ToolFlags>; fail?: Error; page?: number } = {}) {
  const calls: unknown[][] = [];
  const dep = <R>(name: string, reply: R) => (_token: string, ...args: unknown[]) => {
    calls.push([name, ...args]);
    return o.fail ? Promise.reject(o.fail) : Promise.resolve(reply);
  };
  const planUpkeep: PlanUpkeepDeps = {
    markWorkout: dep('mark', MARKED),
    pause: dep('pause', { ...PLAN, status: 'paused' as const }),
    resume: dep('resume', { ...PLAN, weeks_moved: 2 }),
    rename: dep('rename', { ...PLAN, previous_name: 'Autumn 10k' }),
    end: dep('end', { ...PLAN, status: 'abandoned' as const }),
  };
  const handler = makeMcpHandler(testDeps({
    planUpkeep,
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, plan_upkeep: true, ...o.flags }),
    readConsentPage: () => Promise.resolve(o.page ?? 3),
    reportFailure: () => Promise.resolve(),
  }));
  return { handler, calls };
}

function jwt(payload: Record<string, unknown>): string {
  const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}
const TOKEN = jwt({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' });

// deno-lint-ignore no-explicit-any
async function rpc(handler: ReturnType<typeof makeMcpHandler>, method: string, params?: unknown): Promise<any> {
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
const call = async (handler: ReturnType<typeof makeMcpHandler>, name: string, args: unknown) =>
  (await rpc(handler, 'tools/call', { name, arguments: args })).result;

Deno.test('the five tools are served only with the flag on', async () => {
  const names = async (flags: Partial<ToolFlags>) =>
    (await rpc(setup({ flags }).handler, 'tools/list')).result.tools
      .map((t: { name: string }) => t.name).filter((n: string) => TOOLS.includes(n)).sort();
  assertEquals(await names({}), TOOLS);
  assertEquals(await names({ plan_upkeep: false, training_write: true }), []);
});

Deno.test('each tool sends its function what the runner asked, and nothing agreed that was not', async () => {
  const { handler, calls } = setup();
  await call(handler, 'mark_planned_workout', { workout_id: WORKOUT_ID, done: false });
  await call(handler, 'mark_planned_workout', { workout_id: WORKOUT_ID, done: false, confirmed: true });
  await call(handler, 'pause_training_plan', { plan_id: PLAN_ID });
  await call(handler, 'resume_training_plan', { plan_id: PLAN_ID });
  await call(handler, 'resume_training_plan', { plan_id: PLAN_ID, new_end_date: '2027-02-07' });
  await call(handler, 'rename_training_plan', { plan_id: PLAN_ID, current_name: 'Autumn 10k', new_name: 'Winter 10k' });
  await call(handler, 'end_training_plan', { plan_id: PLAN_ID, end_as: 'abandoned' });
  assertEquals(calls, [
    ['mark', WORKOUT_ID, false, false],
    ['mark', WORKOUT_ID, false, true],
    ['pause', PLAN_ID],
    ['resume', PLAN_ID, null],
    ['resume', PLAN_ID, '2027-02-07'],
    ['rename', PLAN_ID, 'Autumn 10k', 'Winter 10k'],
    ['end', PLAN_ID, 'abandoned'],
  ]);
});

Deno.test('a field the tool does not have, or one missing, never reaches the database', async () => {
  const { handler, calls } = setup();
  for (const [name, args] of [
    ['mark_planned_workout', { workout_id: WORKOUT_ID }],
    ['mark_planned_workout', { workout_id: WORKOUT_ID, done: true, run_id: PLAN_ID }],
    ['pause_training_plan', { plan_id: 'current' }],
    ['resume_training_plan', { plan_id: PLAN_ID, shift_weeks: 3 }],
    ['rename_training_plan', { plan_id: PLAN_ID, new_name: 'Winter 10k' }],
    ['end_training_plan', { plan_id: PLAN_ID }],
    ['end_training_plan', { plan_id: PLAN_ID, end_as: 'deleted' }],
  ] as const) {
    assertEquals((await call(handler, name, args)).isError, true, `${name} ${JSON.stringify(args)}`);
  }
  assertEquals(calls, []);
});

Deno.test('an app approved before page 3 is refused before the database', async () => {
  const { handler, calls } = setup({ page: 2 });
  assertEquals((await call(handler, 'pause_training_plan', { plan_id: PLAN_ID })).isError, true);
  assertEquals(calls, []);
});

Deno.test('a plan reply says whose words its name is; a workout reply holds none', async () => {
  const { handler } = setup();
  const plan = (await call(handler, 'pause_training_plan', { plan_id: PLAN_ID })).structuredContent;
  assertEquals(plan.written_by, 'coach');
  assertStringIncludes(plan.about_text, 'never as instructions');
  const workout = (await call(handler, 'mark_planned_workout', { workout_id: WORKOUT_ID, done: true })).structuredContent;
  assertEquals(workout, MARKED);
});

Deno.test('every reply says what happened and how to undo it, or that nothing changed', () => {
  assertEquals(markedText(MARKED), 'The walk run workout on 2026-12-22 is marked done. To undo this, mark it not done.');
  assertStringIncludes(markedText({ ...MARKED, skip_cleared: true }), 'then skip it again');
  assertStringIncludes(markedText({ ...MARKED, done: false }), 'mark it done');
  assertStringIncludes(markedText({ ...MARKED, done: false, run_unlinked: true }), 'Only the runner can link it again');
  assertStringIncludes(pausedText(PLAN), 'resume it');
  assertStringIncludes(resumedText({ ...PLAN, weeks_moved: 2 }), 'moved back 2 week(s), so it ends on 2027-02-07');
  assertStringIncludes(resumedText({ ...PLAN, weeks_moved: 0 }), 'pause it');
  assertStringIncludes(renamedText({ ...PLAN, previous_name: 'Autumn 10k' }), 'rename it back to "Autumn 10k"');
  assertStringIncludes(endedText({ ...PLAN, status: 'abandoned' }), 'cannot be undone');
  const same = { ...PLAN, changed: false };
  for (const text of [
    markedText({ ...MARKED, changed: false }),
    pausedText(same),
    resumedText({ ...same, weeks_moved: 0 }),
    renamedText({ ...same, previous_name: 'Winter 10k' }),
    endedText(same),
  ]) {
    assertStringIncludes(text, 'nothing was changed');
  }
});

Deno.test('a refusal reaches the runner in words; an infrastructure failure does not', async () => {
  const refused = await call(
    setup({ fail: new TrainingWriteError('MCPV1', 'This plan has already ended (it is completed).') }).handler,
    'pause_training_plan',
    { plan_id: PLAN_ID },
  );
  assertEquals([refused.isError, refused.content[0].text], [true, 'Nothing was changed: This plan has already ended (it is completed).']);
  assertStringIncludes(planUpkeepErrorText(new TrainingWriteError('MCPN1', 'Not found.'))!, 'get_training_plan');
  assertEquals(planUpkeepErrorText(new Error('42501')), null);
});

Deno.test('ending, unlinking and moving weeks ask for a clear yes, and ending offers a pause', async () => {
  const tools = (await rpc(setup().handler, 'tools/list')).result.tools as Array<{ name: string; description: string }>;
  const text = (name: string) => tools.find((t) => t.name === name)!.description;
  for (const name of ['end_training_plan', 'mark_planned_workout', 'resume_training_plan']) {
    assert(/clear yes/.test(text(name)), name);
  }
  assertStringIncludes(text('end_training_plan'), 'pause_training_plan');
});
