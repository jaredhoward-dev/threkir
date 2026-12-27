/// Payments no ledger describes (unmatched.ts), against one table that applies
/// its filters: listed first, refunded when they are ours, and followed to the
/// end whoever refunds them (decisions § 3422).
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/unmatched.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { unrecordedPaymentRefundKey } from '../events-cancel/lib.ts';
import { handleDonationCompleted } from './donations.ts';
import { readCharge, readCheckoutSession, readRefund, STRIPE_EVENT } from './lib.ts';
import { handleOrderRefunded } from './refunded.ts';
import { type RefundDeps, reopenUnmatchedRefund } from './unmatched.ts';

type Row = Record<string, unknown>;
const NOW = new Date('2026-12-26T12:00:00Z');
const HERE = 'here.supabase.co';
const DONATION = '11111111-1111-4111-8111-111111111111';

const FRESH = { id: 'u1', state_changed_at: '2026-12-01T00:00:00.000Z', refunded_at: null, failed_refund_ids: [] };

/// Every ledger is empty; only `unmatched_payments` keeps what it is given.
function ledger(rows: Row[] = []) {
  const client = {
    from(table: string) {
      let set: Row | null = null;
      const where: Array<(r: Row) => boolean> = [];
      const settle = () => {
        const hits = table === 'unmatched_payments' ? rows.filter((r) => where.every((w) => w(r))) : [];
        if (set) for (const r of hits) Object.assign(r, set);
        return { data: hits[0] ?? null, error: null };
      };
      const b: Row = {
        select: () => b,
        update: (v: Row) => (set = v, b),
        upsert: (v: Row) => {
          if (!rows.some((r) => r.stripe_payment_intent_id === v.stripe_payment_intent_id)) rows.push({ ...FRESH, ...v });
          return Promise.resolve({ error: null });
        },
        neq: () => Promise.resolve({ data: [], error: null }),
        eq: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
        is: () => b,
        in: (c: string, v: unknown[]) => (where.push((r) => v.includes(r[c])), b),
        maybeSingle: () => Promise.resolve(settle()),
      };
      return b;
    },
  };
  return { rows, client: client as unknown as DbClient };
}

function deps(fail = false) {
  const keys: string[] = [];
  const refunds: RefundDeps = {
    stripeSecretKey: 'sk_test_x',
    environments: [HERE],
    transport: () => ({
      isRefunded: () => Promise.resolve(false),
      create: (_params, key) => (keys.push(key), fail ? Promise.reject(new Error('down')) : Promise.resolve({})),
    }),
  };
  return { keys, refunds };
}

const donation = (env?: string) =>
  readCheckoutSession({
    id: 'cs_1',
    payment_intent: 'pi_1',
    payment_status: 'paid',
    amount_total: 5000,
    currency: 'usd',
    metadata: { kind: 'donation', donation_id: DONATION, ...(env ? { env } : {}) },
  });
const complete = (db: DbClient, refunds: RefundDeps, env?: string) =>
  handleDonationCompleted(db, donation(env), STRIPE_EVENT.checkoutCompleted, refunds);

Deno.test('a donation whose page is gone goes back to the donor', async () => {
  const db = ledger();
  const { keys, refunds } = deps();
  const res = await complete(db.client, refunds, HERE);
  assertEquals(await res.json(), { ok: true, unknown_donation: true, refund: 'initiated', record_id: DONATION });
  assertEquals(keys, [unrecordedPaymentRefundKey(DONATION, 'pi_1')]);
  const [row] = db.rows;
  assertEquals([row.reason, row.state, row.record_id, row.amount_cents], ['unknown_donation', 'refunded', DONATION, 5000]);
});

Deno.test('another deployment\'s donation is left alone, an unmarked one is listed', async () => {
  const other = ledger();
  const { keys, refunds } = deps();
  assertEquals((await (await complete(other.client, refunds, 'x.supabase.co')).json()).skipped, 'other_environment');
  assertEquals(other.rows, []);
  const unmarked = ledger();
  assertEquals((await complete(unmarked.client, refunds)).status, 200);
  assertEquals(unmarked.rows.map((r) => r.state), ['needs_person']);
  assertEquals(keys, []);
});

Deno.test('a refund that fails stays listed, and the retry does not list it twice', async () => {
  const db = ledger();
  assertEquals((await complete(db.client, deps(true).refunds, HERE)).status, 500);
  assertEquals(db.rows.map((r) => r.state), ['refund_due']);
  assertEquals((await complete(db.client, deps().refunds, HERE)).status, 200);
  assertEquals(db.rows.map((r) => r.state), ['refunded']);
});

Deno.test('a refund made in the dashboard takes the payment off the list; a partial one does not', async () => {
  const charge = (refunded: boolean) => readCharge({ payment_intent: 'pi_1', amount: 5000, amount_refunded: refunded ? 5000 : 1, refunded });
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'needs_person' }]);
  assertEquals((await (await handleOrderRefunded(db.client, charge(false), NOW)).json()).skipped, 'no_order_for_charge');
  assertEquals(db.rows[0].state, 'needs_person');
  assertEquals((await (await handleOrderRefunded(db.client, charge(true), NOW)).json()).unmatched_payment, 'refunded');
  assertEquals(db.rows[0].state, 'refunded');
});

const failure = (id: string, pi = 'pi_1') => readRefund({ id, payment_intent: pi, status: 'failed', amount: 5000 });
const paidBack = readCharge({ payment_intent: 'pi_1', amount: 5000, amount_refunded: 5000, refunded: true });
const minute = (n: number) => new Date(NOW.getTime() + n * 60_000);

Deno.test('a refund that failed before we heard it was made stays failed', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'needs_person' }]);
  assert(await reopenUnmatchedRefund(db.client, failure('re_1'), minute(1)));
  await handleOrderRefunded(db.client, paidBack, NOW);
  assertEquals(db.rows[0].state, 'refund_failed');
});

Deno.test('a refund the bank sends back is owed again', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refunded' }]);
  assert(await reopenUnmatchedRefund(db.client, failure('re_1'), NOW));
  assertEquals(db.rows[0].state, 'refund_failed');
  assertEquals(await reopenUnmatchedRefund(db.client, failure('re_1', 'pi_2'), NOW), null, 'a refund of something else is not ours to answer');
});

Deno.test('one failed refund is news once, however many events it sends', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refunded' }]);
  await reopenUnmatchedRefund(db.client, failure('re_1'), minute(1));
  const settledBy = db.rows[0].state_changed_at;
  const again = await reopenUnmatchedRefund(db.client, failure('re_1'), minute(5000));
  assertEquals((await again!.json()).skipped, 'refund_failure_known');
  assertEquals(db.rows[0].state_changed_at, settledBy, 'what a person settled stays settled');
  await reopenUnmatchedRefund(db.client, failure('re_2'), minute(6000));
  assertEquals(db.rows[0].state_changed_at, minute(6000).toISOString(), 'the next refund failing is a new debt');
  await reopenUnmatchedRefund(db.client, failure('re_0'), minute(0));
  assertEquals(db.rows[0].state_changed_at, minute(6000).toISOString(), 'an older one heard last moves nothing back');
});

Deno.test('a refund made after the failure closes it, and the old failure cannot reopen it', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_failed', state_changed_at: minute(1).toISOString() }]);
  await handleOrderRefunded(db.client, paidBack, minute(2));
  assertEquals(db.rows[0].state, 'refunded');
  assertEquals((await (await reopenUnmatchedRefund(db.client, failure('re_1'), minute(1)))!.json()).skipped, 'refund_replaced');
  assertEquals(db.rows[0].state, 'refunded');
  await reopenUnmatchedRefund(db.client, failure('re_2'), minute(3));
  assertEquals(db.rows[0].state, 'refund_failed');
});
