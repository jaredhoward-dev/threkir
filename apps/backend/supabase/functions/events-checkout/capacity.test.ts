/// `precheckCapacity` (capacity.ts) driven against a fake client: it asks the
/// database about this buyer and date, and nothing but a clear yes sells the seat
/// (decisions § 1840, § 3491). What counts against capacity is pinned in
/// event_place_open_test.sql.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/events-checkout/capacity.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { precheckCapacity } from './capacity.ts';

async function check(answer: { data?: unknown; error?: { code: string } }) {
  const calls: unknown[][] = [];
  const client = {
    rpc: (...args: unknown[]) => {
      calls.push(args);
      return Promise.resolve({ data: null, error: null, ...answer });
    },
  } as unknown as DbClient;
  const quiet = console.error;
  console.error = () => {};
  try {
    return { outcome: await precheckCapacity(client, 'event-1', '2026-07-08T18:00:00Z', 'me'), calls };
  } finally {
    console.error = quiet;
  }
}

Deno.test('asks one question, about this buyer on this date', async () => {
  const { outcome, calls } = await check({ data: true });
  assertEquals(outcome, 'available');
  assertEquals(calls, [['event_place_open', {
    p_event_id: 'event-1',
    p_instance_start: '2026-07-08T18:00:00Z',
    p_buyer_id: 'me',
  }]]);
});

Deno.test('a date with no place left is full', async () => {
  assertEquals((await check({ data: false })).outcome, 'full');
});

Deno.test('a failed read or no answer refuses the sale rather than selling the seat', async () => {
  assertEquals((await check({ error: { code: '57014' } })).outcome, 'unknown');
  assertEquals((await check({ data: true, error: { code: '57014' } })).outcome, 'unknown');
  for (const data of [null, undefined, 1, 'true']) {
    assertEquals((await check({ data })).outcome, 'unknown', String(data));
  }
});
