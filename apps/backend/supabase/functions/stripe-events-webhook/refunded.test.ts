/// `charge.refunded` on an event order, driven against a scripted database
/// client: the seat goes by order, not by date, and a delivery that died before
/// releasing it is finished by the retry (decisions § 3406).
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/refunded.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { type Charge, readCharge, readRefund } from './lib.ts';
import { handleDonationRefunded, handleDonationRefundReversed } from './donations.ts';
import { handleOrderRefunded, handleOrderRefundReversed } from './refunded.ts';

const NOW = new Date('2026-12-26T12:00:00Z');

const charge = (over: Record<string, unknown> = {}): Charge =>
  readCharge({ payment_intent: 'pi_1', amount: 2000, amount_refunded: 2000, refunded: true, ...over });

async function run(status: string, c: Charge, script: { cas?: unknown; releaseError?: boolean; refunds?: unknown[] } = {}) {
  const calls: Array<[string, string, unknown[][]]> = [];
  let set: string | null = null;
  const client = {
    from(table: string) {
      if (table === 'payment_refunds') {
        const b: Record<string, unknown> = {
          select: () => b,
          eq: () => Promise.resolve({ data: script.refunds ?? [], error: null }),
        };
        return b;
      }
      const ops: unknown[][] = [];
      let verb = '';
      const settle = () => {
        calls.push([table, verb, ops]);
        if (table === 'event_attendees') {
          return { data: null, error: script.releaseError ? { code: '57014' } : null };
        }
        if (verb === 'update') return { data: 'cas' in script ? script.cas : { id: 'o1' }, error: null };
        return {
          data: { id: 'o1', status, amount_cents: 2000, event_id: 'e1', instance_start: 'x', buyer_user_id: 'b1', refunded_at: null },
          error: null,
        };
      };
      const b: Record<string, unknown> = {
        maybeSingle: () => Promise.resolve(settle()),
        then: (ok: (v: unknown) => unknown) => Promise.resolve(settle()).then(ok),
      };
      for (const name of ['select', 'update', 'delete']) {
        b[name] = (v?: { status?: string }) => {
          verb ||= name;
          if (name === 'update' && table === 'event_orders') set = v!.status ?? set;
          return b;
        };
      }
      b.eq = (...args: unknown[]) => (ops.push(args), b);
      return b;
    },
  };
  const res = await handleOrderRefunded(client as unknown as DbClient, c, NOW);
  return {
    status: res.status,
    set,
    body: await res.json(),
    released: calls.filter(([t, v]) => t === 'event_attendees' && v === 'delete').map(([, , ops]) => ops),
    kept: calls.filter(([t, v]) => t === 'event_attendees' && v === 'update').map(([, , ops]) => ops),
    writes: calls.filter(([t, v]) => t === 'event_orders' && v === 'update').length,
  };
}

Deno.test('a full refund releases the seat this order bought, whatever date it is on', async () => {
  const r = await run('paid', charge());
  assertEquals(r.status, 200);
  assertEquals(r.released, [[['order_id', 'o1']]]);
  assertEquals(r.kept, [[['order_id', 'o1'], ['status', 'waitlisted']]], 'a place in the queue is not the seat');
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

Deno.test('a delivery that loses the CAS comes back: what won may be the completion, not a refund', async () => {
  const r = await run('paid', charge(), { cas: null });
  assertEquals(r.status, 500);
  assertEquals(r.body, { ok: false, error: 'order_changed' });
  assertEquals(r.released, []);
});

// ── A refund that arrives before the completion ─────────────────────────────

/// Two reads: by the payment, which nothing has recorded yet, then by the id on
/// the charge.
async function early(order: { status: string; stripe_payment_intent_id: string | null } | null, c: Charge) {
  const reads: unknown[][] = [];
  const updates: Array<Record<string, unknown>> = [];
  const released: unknown[][] = [];
  const client = {
    from(table: string) {
      let where: unknown[] = [];
      const b: Record<string, unknown> = {
        select: () => b,
        in: () => b,
        update: (v: Record<string, unknown>) => (table === 'event_orders' && updates.push(v), b),
        delete: () => (released.push([table]), b),
        eq: (...a: unknown[]) => (where = where.length ? where : a, b),
        maybeSingle: () => {
          if (table === 'unmatched_payments') return Promise.resolve({ data: null, error: null });
          if (updates.length) return Promise.resolve({ data: { id: 'o1' }, error: null });
          reads.push(where);
          return Promise.resolve({ data: where[0] === 'id' && order ? { id: 'o1', ...order } : null, error: null });
        },
        then: (ok: (v: unknown) => unknown) => Promise.resolve({ error: null }).then(ok),
      };
      return b;
    },
  };
  const res = await handleOrderRefunded(client as unknown as DbClient, c, NOW);
  return { status: res.status, body: await res.json(), reads, updates, released };
}

const tagged = (over: Record<string, unknown> = {}) => charge({ metadata: { order_id: 'o1' }, ...over });

Deno.test('a refund that overtakes the completion is recorded on the order the charge names', async () => {
  for (const status of ['pending', 'canceled', 'failed']) {
    const r = await early({ status, stripe_payment_intent_id: null }, tagged());
    assertEquals(r.status, 200);
    assertEquals(r.reads, [['stripe_payment_intent_id', 'pi_1'], ['id', 'o1']]);
    assertEquals(r.updates.length, 1);
    assertEquals(r.updates[0].status, 'refunded', 'so the completion finds it terminal and seats nobody');
    assertEquals(r.updates[0].stripe_payment_intent_id, 'pi_1', 'and a reversal of the refund can find it');
    assertEquals(typeof r.updates[0].paid_at, 'string');
  }
  const part = await early({ status: 'pending', stripe_payment_intent_id: null }, tagged({ amount_refunded: 500, refunded: false }));
  assertEquals(part.updates[0].status, 'partially_refunded', 'part of the money back keeps the seat to come');
  assertEquals(part.released, []);
});

Deno.test('a refund of a second payment never touches the order that keeps the first', async () => {
  const r = await early({ status: 'paid', stripe_payment_intent_id: 'pi_first' }, tagged());
  assertEquals(r.body, { ok: true, skipped: 'no_order_for_charge' });
  assertEquals([r.updates, r.released], [[], []]);
});

Deno.test('a charge that names no order of ours is left alone', async () => {
  assertEquals((await early(null, tagged())).body, { ok: true, skipped: 'no_order_for_charge' });
  assertEquals((await early(null, charge())).reads.length, 1);
});

Deno.test('a refund whose failure we have already heard is recorded as failed, a newer one is not', async () => {
  const row = (over: Record<string, unknown> = {}) => ({ status: 'failed', amount_cents: 2000, updated_at: '2026-12-26T12:00:01Z', ...over });
  for (
    const [refunds, want] of [
      [[row()], 'refund_failed'],
      [[row({ updated_at: '2026-12-26T11:00:00Z' })], 'refunded'],
      [[row({ status: 'succeeded' })], 'refunded'],
      [[row({ amount_cents: 500 })], 'refund_failed'],
      [[row({ amount_cents: 500, updated_at: '2026-12-26T11:00:00Z' })], 'refunded'],
      [[], 'refunded'],
    ] as const
  ) {
    for (const status of ['paid', 'refund_failed']) {
      const r = await run(status, charge(), { refunds: [...refunds] });
      const known = status === 'refund_failed' && want === 'refund_failed';
      assertEquals([r.set, r.released.length], [known ? null : want, 1], status);
    }
  }
});

/// One paid-back row in `ledger`, and the record of a refund that failed.
function paidBack(ledger: 'event_orders' | 'donations', failedAt: string, failures: unknown[] = []) {
  const row: Record<string, unknown> = {
    id: 'r1', status: 'refunded', amount_cents: 2000, refunded_cents: 2000, stripe_payment_intent_id: 'pi_1', refunded_at: '2026-12-26T10:00:00.000Z',
  };
  const client = {
    from(table: string) {
      let set: Record<string, unknown> | null = null;
      const answer = () => {
        if (table === ledger) {
          if (set) Object.assign(row, set);
          return { data: { ...row }, error: null };
        }
        return { data: table === 'payment_refunds' ? { failed_at: failedAt } : null, error: null };
      };
      const b: Record<string, unknown> = {
        select: () => b,
        delete: () => b,
        update: (v: Record<string, unknown>) => (set = v, b),
        eq: () => b,
        lte: () => b,
        is: () => b,
        maybeSingle: () => Promise.resolve(answer()),
        then: (ok: (v: unknown) => unknown) =>
          Promise.resolve(table === 'payment_refunds' ? { data: failures, error: null } : answer()).then(ok),
      };
      return b;
    },
  };
  return { row, client: client as unknown as DbClient };
}

Deno.test('a second full refund is stamped, so the first one failing is not news on either ledger', async () => {
  const failed = readRefund({ id: 're_1', payment_intent: 'pi_1', status: 'failed', amount: 2000 });
  const [refundedAgain, muchLater] = [new Date('2026-12-26T12:00:00Z'), new Date('2027-01-20T12:00:00Z')];
  for (
    const [ledger, refund, fail] of [
      ['event_orders', handleOrderRefunded, handleOrderRefundReversed],
      ['donations', handleDonationRefunded, handleDonationRefundReversed],
    ] as const
  ) {
    const twice = paidBack(ledger, '2026-12-26T11:00:00.000Z');
    await refund(twice.client, charge(), refundedAgain);
    assertEquals(twice.row.refunded_at, refundedAgain.toISOString(), ledger);
    assertEquals((await (await fail(twice.client, failed, muchLater))!.json()).skipped, 'refund_replaced');
    assertEquals(twice.row.status, 'refunded', ledger);
    const once = paidBack(ledger, '2026-12-26T11:00:00.000Z');
    await fail(once.client, failed, muchLater);
    assertEquals(once.row.status, 'refund_failed', ledger);
  }
});

Deno.test('a payment listed as sent back is closed once its failures turn out older than its refund', async () => {
  const failed = readRefund({ id: 're_1', payment_intent: 'pi_1', status: 'failed', amount: 2000 });
  const at = new Date('2026-12-26T09:00:00Z');
  const fail = (when: string) => ({ status: 'failed', failed_at: when, updated_at: '2027-01-20T12:00:00Z' });
  for (
    const [ledger, reverse] of [
      ['event_orders', handleOrderRefundReversed],
      ['donations', handleDonationRefundReversed],
    ] as const
  ) {
    for (
      const [failures, want] of [
        [[fail('2026-12-26T09:00:00Z')], 'refunded'],
        [[fail('2026-12-26T09:00:00Z'), fail('2026-12-26T11:00:00Z')], 'refund_failed'],
        [[fail('2026-12-26T10:00:00Z')], 'refund_failed'],
        [[], 'refund_failed'],
      ] as const
    ) {
      const { row, client } = paidBack(ledger, '', [...failures]);
      row.status = 'refund_failed';
      await reverse(client, failed, at);
      assertEquals(row.status, want, `${ledger} ${JSON.stringify(failures)}`);
    }
  }
});

Deno.test('a full refund heard while the payment is listed is still timed, so the failure can be placed', async () => {
  for (
    const [ledger, refund] of [['event_orders', handleOrderRefunded], ['donations', handleDonationRefunded]] as const
  ) {
    const heardLate = { status: 'failed', amount_cents: 2000, failed_at: '2027-01-20T12:00:00Z', updated_at: '2027-01-20T12:00:00Z' };
    const { row, client } = paidBack(ledger, '', [heardLate]);
    row.status = 'refund_failed';
    const at = new Date('2026-12-26T12:00:00Z');
    await refund(client, charge(), at);
    assertEquals([row.status, row.refunded_at], ['refund_failed', at.toISOString()], ledger);
  }
});

Deno.test('on either ledger a tie goes to what stands at Stripe', async () => {
  const at = '2026-12-26T10:00:00.000Z';
  const failed = readRefund({ id: 're_1', payment_intent: 'pi_1', status: 'failed', amount: 2000 });
  const record = { status: 'failed', amount_cents: 2000, failed_at: at, updated_at: at };
  const answers = [[() => Promise.resolve(true), 200, 'refunded'], [() => Promise.resolve(false), 200, 'refund_failed'],
    [() => Promise.reject(new Error('down')), 500, 'refund_failed'], [null, 200, 'refund_failed']] as const;
  for (
    const [ledger, refund, reverse] of [
      ['event_orders', handleOrderRefunded, handleOrderRefundReversed],
      ['donations', handleDonationRefunded, handleDonationRefundReversed],
    ] as const
  ) {
    for (const [check, status, want] of answers) {
      for (const before of ['paid', 'refund_failed']) {
        const { row, client } = paidBack(ledger, at, [record]);
        row.status = before;
        assertEquals((await refund(client, charge(), new Date(at), check))!.status, status, `${ledger} ${before}`);
        assertEquals(row.status, want, `${ledger} ${before}`);
      }
      const { row, client } = paidBack(ledger, at, [record]);
      assertEquals((await reverse(client, failed, new Date(at), check))!.status, status, ledger);
      assertEquals(row.status, want, ledger);
      // A later event about the same failure asks again while it is listed.
      await reverse(client, failed, new Date(at), () => Promise.resolve(true));
      assertEquals(row.status, 'refunded', ledger);
      assertEquals(Date.parse(row.refunded_at as string) > Date.parse(at), true, `${ledger}: kept as later than the failure, for an erasure to read`);
    }
  }
});
