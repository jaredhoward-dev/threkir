/// `charge.refunded` on an event order, driven against a scripted database
/// client: the seat goes by order, not by date, and a delivery that died before
/// releasing it is finished by the retry (decisions § 3406).
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/refunded.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { type Charge, readCharge } from './lib.ts';
import { handleOrderRefunded } from './refunded.ts';

const charge = (over: Record<string, unknown> = {}): Charge =>
  readCharge({ payment_intent: 'pi_1', amount: 2000, amount_refunded: 2000, refunded: true, ...over });

async function run(status: string, c: Charge, script: { cas?: unknown; releaseError?: boolean } = {}) {
  const calls: Array<[string, string, unknown[][]]> = [];
  const client = {
    from(table: string) {
      const ops: unknown[][] = [];
      let verb = '';
      const settle = () => {
        calls.push([table, verb, ops]);
        if (table === 'event_attendees') {
          return { data: null, error: script.releaseError ? { code: '57014' } : null };
        }
        if (verb === 'update') return { data: 'cas' in script ? script.cas : { id: 'o1' }, error: null };
        return {
          data: { id: 'o1', status, event_id: 'e1', instance_start: 'x', buyer_user_id: 'b1' },
          error: null,
        };
      };
      const b: Record<string, unknown> = {
        maybeSingle: () => Promise.resolve(settle()),
        then: (ok: (v: unknown) => unknown) => Promise.resolve(settle()).then(ok),
      };
      for (const name of ['select', 'update', 'delete']) {
        b[name] = () => {
          verb ||= name;
          return b;
        };
      }
      b.eq = (...args: unknown[]) => (ops.push(args), b);
      return b;
    },
  };
  const res = await handleOrderRefunded(client as unknown as DbClient, c);
  return {
    status: res.status,
    body: await res.json(),
    released: calls.filter(([t, v]) => t === 'event_attendees' && v === 'delete').map(([, , ops]) => ops),
    writes: calls.filter(([t, v]) => t === 'event_orders' && v === 'update').length,
  };
}

Deno.test('a full refund releases the seat this order bought, whatever date it is on', async () => {
  const r = await run('paid', charge());
  assertEquals(r.status, 200);
  assertEquals(r.released, [[['order_id', 'o1']]]);
});

Deno.test('a release that fails is a 500, and the retry of the refunded order releases it', async () => {
  const failed = await run('paid', charge(), { releaseError: true });
  assertEquals(failed.status, 500);
  const retry = await run('refunded', charge());
  assertEquals(retry.status, 200);
  assertEquals(retry.writes, 0, 'the status is not written twice');
  assertEquals(retry.released.length, 1);
});

Deno.test('a partial refund keeps the seat', async () => {
  const part = charge({ amount_refunded: 500, refunded: false });
  assertEquals((await run('paid', part)).released, []);
  assertEquals((await run('refunded', part)).released, [], 'and a late one releases nothing');
});

Deno.test('a delivery that loses the CAS leaves the seat to the one that won', async () => {
  const r = await run('paid', charge(), { cas: null });
  assertEquals(r.body, { ok: true, skipped: 'cas_lost' });
  assertEquals(r.released, []);
});
