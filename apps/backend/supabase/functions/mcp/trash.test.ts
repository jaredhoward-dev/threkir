/// What the delete tools tell the runner about getting an item back
/// (decisions § 3215). What the database does is
/// tests/mcp_deletes_to_trash_test.sql's and, for a run,
/// tests/mcp_undo_manual_run_test.sql's subject.

import { assert, assertEquals, assertStringIncludes } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { makeMcpHandler, type McpDeps } from './handler.ts';
import type { FoodLogRow } from './nutrition.ts';
import { testDeps, TEST_RESOURCE } from './test_deps.ts';
import { TOOL_FLAGS, type ToolFlags } from './tool_flags.ts';
import { RESTORE_NOTICE, restorableOf } from './trash.ts';

const ID = '3c000000-0000-4000-8000-00000000a001';
const UNTIL = '2027-01-20T21:30:00+00:00';
const COFFEE: FoodLogRow = {
  id: ID,
  started_at: '2026-12-18T12:30:00+00:00',
  item_name: 'Coffee',
  meal_slot: 'breakfast',
  calories: 5,
  protein_g: null,
  carbs_g: null,
  fat_g: null,
  fiber_g: null,
  sugar_g: null,
  sodium_mg: null,
  saturated_fat_g: null,
  cholesterol_mg: null,
  is_estimate: false,
  logged_by_connector: true,
};

const CALLS: ReadonlyArray<[string, Record<string, unknown>]> = [
  ['delete_food_entry', { entry_id: ID }],
  ['delete_gym_routine', { routine_id: ID }],
  ['delete_session_plan', { plan_id: ID }],
  ['undo_gym_workout', { workout_id: ID }],
  ['undo_manual_run', { run_id: ID }],
];

const enc = (v: unknown) => btoa(JSON.stringify(v)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const TOKEN = `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc({ sub: 'user-a', client_id: 'client-a', exp: 4_000_000_000, role: 'mcp_connector' })}.sig`;

// deno-lint-ignore no-explicit-any
async function rpc(until: string | null, method: string, params?: unknown): Promise<any> {
  const kept = { restorable_until: until };
  const handler = makeMcpHandler(testDeps({
    readToolFlags: () => Promise.resolve(Object.fromEntries(TOOL_FLAGS.map((f) => [f, true])) as ToolFlags),
    nutrition: { readHealthConsent: () => Promise.resolve(true), listFoodLog: () => Promise.resolve([]) } as unknown as McpDeps['nutrition'],
    foodWrites: { deleteFoodEntry: () => Promise.resolve({ deleted: COFFEE, repeated: false, ...kept }) } as unknown as McpDeps['foodWrites'],
    gymWrites: { deleteRoutine: () => Promise.resolve({ routine_id: ID, title: 'Legs', workouts_kept: 0, ...kept }) } as unknown as McpDeps['gymWrites'],
    planWrites: { deletePlan: () => Promise.resolve({ plan_id: ID, title: 'Hips', sessions_kept: 0, ...kept }) } as unknown as McpDeps['planWrites'],
    gymLog: { undoWorkout: () => Promise.resolve({ workout_id: ID, started_at: '2026-12-18T23:00:00+00:00', ...kept }) } as unknown as McpDeps['gymLog'],
    trainingWrites: { undoManualRun: () => Promise.resolve({ run_id: ID, started_at: '2026-12-18T12:00:00+00:00', repeated: false, ...kept }) } as unknown as McpDeps['trainingWrites'],
  }));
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
  return JSON.parse(data ? data.slice(6) : text).result;
}

Deno.test('a delete that went to the trash says until when the runner can restore it', async () => {
  for (const [name, args] of CALLS) {
    const res = await rpc(UNTIL, 'tools/call', { name, arguments: args });
    assertEquals(res.structuredContent.restorable_until, UNTIL, name);
    assertStringIncludes(res.content[0].text, `The runner can restore it under Recently deleted in Threkir until ${UNTIL}.`, name);
    assert(!/for good/.test(res.content[0].text), name);
  }
});

Deno.test('a delete for good never mentions Recently deleted', async () => {
  for (const [name, args] of CALLS) {
    const res = await rpc(null, 'tools/call', { name, arguments: args });
    assertEquals(res.structuredContent.restorable_until, null, name);
    assert(!/Recently deleted/.test(res.content[0].text), name);
    // A food entry can still be logged again.
    assertStringIncludes(res.content[0].text, name === 'delete_food_entry' ? 'call log_food with "undo"' : 'gone for good', name);
  }
});

Deno.test('a restorable food entry offers the restore and the undo', async () => {
  const res = await rpc(UNTIL, 'tools/call', { name: 'delete_food_entry', arguments: { entry_id: ID } });
  assertStringIncludes(res.content[0].text, 'Or, to undo it here, call log_food with "undo" exactly as it is.');
});

Deno.test('no description promises a restore or its absence before the call', async () => {
  const tools = (await rpc(null, 'tools/list')).tools as Array<{ name: string; description: string }>;
  for (const [name] of CALLS) {
    const text = tools.find((t) => t.name === name)!.description;
    assertStringIncludes(text, 'restorable_until', name);
    assert(!/no undo|for good:|Removes for good/.test(text), name);
  }
  assertStringIncludes(RESTORE_NOTICE, 'do not promise');
});

Deno.test('a reply without the column reads as deleted for good', () => {
  assertEquals(restorableOf({ id: ID }), { restorable_until: null });
  assertEquals(restorableOf(null), { restorable_until: null });
  assertEquals(restorableOf({ restorable_until: UNTIL }), { restorable_until: UNTIL });
});
