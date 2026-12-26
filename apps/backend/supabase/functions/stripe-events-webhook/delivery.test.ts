/// The lease on a `webhook_events` row (delivery.ts, decisions § 3406), against
/// an in-memory table that applies each filter: who may handle a delivery, when
/// a retry takes over from a worker that died, and that no other writer's row
/// changes meaning.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/delivery.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { claimDelivery, finishDelivery, LEASE_MS, releaseDelivery } from './delivery.ts';

interface Row {
  provider: string;
  event_id: string;
  processing_until: string | null;
}

function table(rows: Row[] = [], failOn: string | null = null) {
  const client = {
    from() {
      let verb = '';
      let set: Partial<Row> = {};
      const filters: Array<(r: Row) => boolean> = [];
      const settle = () => {
        if (verb === failOn) return { data: null, error: { code: '57014' } };
        if (verb === 'insert') {
          const row = { processing_until: null, ...set } as Row;
          if (rows.some((r) => r.provider === row.provider && r.event_id === row.event_id)) {
            return { data: null, error: { code: '23505' } };
          }
          rows.push(row);
          return { data: null, error: null };
        }
        const hit = rows.filter((r) => filters.every((f) => f(r)));
        if (verb === 'update') hit.forEach((r) => Object.assign(r, set));
        if (verb === 'delete') hit.forEach((r) => rows.splice(rows.indexOf(r), 1));
        return { data: hit.map((r) => ({ ...r })), error: null };
      };
      const start = (name: string) => (arg?: Partial<Row>) => {
        if (verb === '') {
          verb = name;
          set = arg ?? {};
        }
        return builder;
      };
      const builder: Record<string, unknown> = {
        insert: start('insert'),
        update: start('update'),
        delete: start('delete'),
        select: start('select'),
        eq: (col: keyof Row, v: unknown) => (filters.push((r) => r[col] === v), builder),
        lt: (col: keyof Row, v: string) => (filters.push((r) => r[col] !== null && r[col]! < v), builder),
        maybeSingle: () => {
          const r = settle();
          return Promise.resolve({ data: r.data?.[0] ?? null, error: r.error });
        },
        then: (ok: (v: unknown) => unknown) => Promise.resolve(settle()).then(ok),
      };
      return builder;
    },
  };
  return { rows, client: client as unknown as DbClient };
}

const T0 = Date.parse('2026-07-01T00:00:00Z');
const claim = (db: DbClient, at: number) => claimDelivery(db, 'stripe', 'evt_1', at);

Deno.test('a handled event is a duplicate for good', async () => {
  const t = table();
  const c = await claim(t.client, T0);
  assert(c.kind === 'mine');
  await finishDelivery(t.client, 'stripe', 'evt_1', c.lease);
  assertEquals((await claim(t.client, T0 + 1)).kind, 'done');
  assertEquals((await claim(t.client, T0 + 30 * LEASE_MS)).kind, 'done');
});

Deno.test('a retry during the lease is told to come back, not that the event is done', async () => {
  const t = table();
  await claim(t.client, T0);
  assertEquals((await claim(t.client, T0 + LEASE_MS - 1)).kind, 'in_progress');
});

Deno.test('a worker that died is taken over once its lease lapses, by one retry only', async () => {
  const t = table();
  await claim(t.client, T0);
  assertEquals((await claim(t.client, T0 + LEASE_MS + 1)).kind, 'mine');
  assertEquals((await claim(t.client, T0 + LEASE_MS + 2)).kind, 'in_progress');
});

Deno.test('a failed delivery gives the row back at once', async () => {
  const t = table();
  const c = await claim(t.client, T0);
  assert(c.kind === 'mine');
  await releaseDelivery(t.client, 'stripe', 'evt_1', c.lease);
  assertEquals(t.rows, []);
  assertEquals((await claim(t.client, T0 + 1)).kind, 'mine');
});

Deno.test('a worker that outlived its lease touches nothing of the one that took over', async () => {
  for (const settle of [finishDelivery, releaseDelivery]) {
    const t = table();
    const slow = await claim(t.client, T0);
    const taker = await claim(t.client, T0 + LEASE_MS + 1);
    assert(slow.kind === 'mine' && taker.kind === 'mine');
    await settle(t.client, 'stripe', 'evt_1', slow.lease);
    assertEquals(t.rows.map((r) => r.processing_until), [taker.lease]);
  }
});

Deno.test('a finish that fails leaves the lease to lapse', async () => {
  const rows: Row[] = [];
  const c = await claim(table(rows).client, T0);
  assert(c.kind === 'mine');
  await finishDelivery(table(rows, 'update').client, 'stripe', 'evt_1', c.lease);
  assertEquals((await claim(table(rows).client, T0 + LEASE_MS + 1)).kind, 'mine');
});

Deno.test('a row another webhook wrote, with no lease, is done', async () => {
  const t = table([{ provider: 'revenuecat', event_id: 'evt_1', processing_until: null }]);
  assertEquals((await claimDelivery(t.client, 'revenuecat', 'evt_1', T0)).kind, 'done');
  assertEquals((await claim(t.client, T0)).kind, 'mine', 'and providers do not share ids');
});

Deno.test('every database error answers failed, never done', async () => {
  for (const verb of ['insert', 'update', 'select']) {
    const t = table([{ provider: 'stripe', event_id: 'evt_1', processing_until: null }], verb);
    assertEquals((await claim(t.client, T0)).kind, 'failed', verb);
  }
});

Deno.test('the lease outlasts the longest worker', () => {
  assert(LEASE_MS > 400_000);
});

Deno.test('index.ts claims before it dispatches, and answers a held lease with a 5xx', async () => {
  const src = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
  const at = (s: string) => {
    const i = src.indexOf(s);
    assert(i !== -1, `index.ts lost: ${s}`);
    return i;
  };
  assert(at('await claimDelivery(') < at('res = await dispatchStripeEvent('));
  assert(/'in_progress'\) \{\s*return Response\.json\(\{ ok: false, error: 'event_in_progress' \}, \{ status: 500 \}\);/.test(src));
  assert(/\} else \{\s*await finishDelivery\(/.test(src), 'a handled event must be marked done');
});
