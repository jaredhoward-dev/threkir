/// `can_undo` on the runs, gym workouts and sessions the connector lists. Which
/// items the database answers for is tests/mcp_undoable_items_test.sql's subject.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import type { GymWorkoutRow } from './gym_tools.ts';
import type { RunRow } from './lib.ts';
import type { SessionWorkoutRow } from './sessions.ts';
import { TEST_RESOURCE, testDeps } from './test_deps.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

const MINE = '3c000000-0000-4000-8000-00000000a001';
const OTHER = '3c000000-0000-4000-8000-00000000a002';

const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

const run = (id: string): RunRow => ({
  id,
  started_at: '2026-12-17T06:30:00Z',
  activity_type: 'run',
  distance_m: 8000,
  duration_s: 2400,
  elevation_gain_m: null,
  is_dnf: false,
  source: 'app',
});
const workout = (id: string): GymWorkoutRow => ({
  id,
  started_at: '2026-12-16T18:00:00Z',
  title: 'Legs',
  title_withheld: false,
  notes: null,
  notes_withheld: false,
  duration_s: 3000,
  set_count: 0,
  volume_kg: 0,
  from_routine_id: null,
  logged_by_connected_app: true,
  sets: [],
});
const session = (id: string): SessionWorkoutRow => ({
  id,
  started_at: '2026-12-16T07:00:00Z',
  title: 'Hips',
  title_withheld: false,
  duration_s: 600,
  plan_id: null,
  adherence: 'completed',
  step_results: [],
  checkin: null,
});

function setup(o: { offered?: boolean; fail?: boolean; empty?: boolean } = {}) {
  const asked: Array<{ dep: string; token: string; ids: string[] }> = [];
  const reported: string[] = [];
  const undoable = (dep: string) => (token: string, ids: string[]) => {
    asked.push({ dep, token, ids });
    return o.fail ? Promise.reject(new Error('42501')) : Promise.resolve(new Set([MINE]));
  };
  const offered = o.offered ?? true;
  const rows = o.empty ? [] : [MINE, OTHER];
  const handler = makeMcpHandler(testDeps({
    now: () => Date.parse('2026-12-17T12:00:00Z'),
    readToolFlags: () => Promise.resolve({ ...NO_TOOL_FLAGS, training_write: offered, gym_log_write: offered }),
    reportFailure: (where) => {
      reported.push(where);
      return Promise.resolve();
    },
    listRecentRuns: () => Promise.resolve(rows.map(run)),
    getRun: (_t, _u, id) => Promise.resolve(run(id)),
    listWorkoutSessions: () => Promise.resolve(rows.map(session)),
    getWorkoutSession: (_t, _u, id) => Promise.resolve(session(id)),
    gym: {
      readTrainingPrefs: () => Promise.resolve(null),
      listGymWorkouts: () => Promise.resolve(rows.map(workout)),
      listGymRoutines: () => Promise.resolve([]),
    },
    trainingWrites: { undoableRuns: undoable('runs') } as unknown as McpDeps['trainingWrites'],
    gymLog: { undoableWorkouts: undoable('workouts') } as unknown as McpDeps['gymLog'],
  }));
  const call = async (name: string, args: Record<string, unknown> = {}) => {
    const res = await handler(
      new Request(TEST_RESOURCE, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json, text/event-stream',
          'MCP-Protocol-Version': '2025-06-18',
          Authorization: `Bearer ${TOKEN}`,
        },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } }),
      }),
    );
    const text = await res.text();
    const data = text.split('\n').find((l) => l.startsWith('data: '));
    return JSON.parse(data ? data.slice(6) : text).result.structuredContent;
  };
  /// can_undo of MINE then OTHER, in each of the five replies that carry it.
  const everywhere = async () => {
    const flags = (items: Array<{ can_undo: unknown }>) => items.map((i) => i.can_undo);
    return {
      runs: flags((await call('list_recent_runs')).runs),
      run: flags([(await call('get_run', { run_id: MINE })).run, (await call('get_run', { run_id: OTHER })).run]),
      workouts: flags((await call('list_gym_workouts')).workouts),
      sessions: flags((await call('list_workout_sessions')).sessions),
      session: flags([
        (await call('get_workout_session', { workout_id: MINE })).session,
        (await call('get_workout_session', { workout_id: OTHER })).session,
      ]),
    };
  };
  return { asked, reported, call, everywhere };
}

const all = (pair: unknown[]) => ({ runs: pair, run: pair, workouts: pair, sessions: pair, session: pair });

Deno.test('can_undo is true only for what the database says this app can take back, asked as the token', async () => {
  const { asked, everywhere } = setup();
  assertEquals(await everywhere(), all([true, false]));
  assertEquals(asked, [
    { dep: 'runs', token: TOKEN, ids: [MINE, OTHER] },
    { dep: 'runs', token: TOKEN, ids: [MINE] },
    { dep: 'runs', token: TOKEN, ids: [OTHER] },
    { dep: 'workouts', token: TOKEN, ids: [MINE, OTHER] },
    { dep: 'workouts', token: TOKEN, ids: [MINE, OTHER] },
    { dep: 'workouts', token: TOKEN, ids: [MINE] },
    { dep: 'workouts', token: TOKEN, ids: [OTHER] },
  ]);
});

Deno.test('with the undo tools not offered nothing can be undone, and the database is not asked', async () => {
  const { asked, everywhere } = setup({ offered: false });
  assertEquals(await everywhere(), all([false, false]));
  assertEquals(asked, []);
});

Deno.test('a failed check leaves can_undo unknown, is reported, and loses no list', async () => {
  const { reported, everywhere } = setup({ fail: true });
  assertEquals(await everywhere(), all([null, null]));
  assertEquals(new Set(reported), new Set(['undoable runs', 'undoable gym workouts']));
});

Deno.test('an empty list asks nothing', async () => {
  const { asked, call } = setup({ empty: true });
  for (const name of ['list_recent_runs', 'list_gym_workouts', 'list_workout_sessions']) await call(name);
  assertEquals(asked, []);
});
