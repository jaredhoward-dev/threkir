/// The donation payment, expiry and refund arms, driven against one row that
/// applies its filters: Stripe does not order its events, so each pair here is
/// delivered both ways round (decisions § 3406).
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/donations.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { handleDonationCompleted, handleDonationNotPaid, handleDonationRefunded } from './donations.ts';
import { type CheckoutSession, readCharge, STRIPE_EVENT } from './lib.ts';
import type { RefundDeps } from './unmatched.ts';

type Row = Record<string, unknown>;
const NOW = new Date('2026-12-26T12:00:00Z');

const DEPS: RefundDeps = {
  stripeSecretKey: null,
  environments: ['here.supabase.co'],
  transport: () => {
    throw new Error('no refund expected');
  },
};

/// `between` runs after a handler's read and before its write.
function donationDb(over: Row = {}, between?: (row: Row) => void, refunds: Row[] = []) {
  const row: Row = {
    id: 'd1',
    status: 'pending',
    amount_cents: 5000,
    refunded_cents: 0,
    stripe_payment_intent_id: null,
    ...over,
  };
  const client = {
    from(table: string) {
      if (table === 'payment_refunds') {
        const b: Row = { select: () => b, eq: () => Promise.resolve({ data: refunds, error: null }) };
        return b;
      }
      let set: Row | null = null;
      const where: Array<(r: Row) => boolean> = [];
      const settle = () => {
        if (set !== null) between?.(row);
        const hit = where.every((w) => w(row));
        if (hit && set !== null) Object.assign(row, set);
        return { data: hit ? { ...row } : null, error: null };
      };
      const b: Record<string, unknown> = {
        select: () => b,
        update: (v: Row) => (set = v, b),
        eq: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
        is: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
        lte: (c: string, v: number) => (where.push((r) => (r[c] as number) <= v), b),
        maybeSingle: () => Promise.resolve(settle()),
        then: (ok: (v: unknown) => unknown) => Promise.resolve(settle()).then(ok),
      };
      return b;
    },
  };
  return { row, client: client as unknown as DbClient };
}

const SESSION: CheckoutSession = {
  id: 'cs_1',
  paymentIntentId: 'pi_1',
  paymentStatus: 'paid',
  amountCents: 5000,
  currency: 'usd',
  metadata: { kind: 'donation', donation_id: 'd1' },
};
const refund = (cents: number, metadata: Row = { donation_id: 'd1' }) =>
  readCharge({ payment_intent: 'pi_1', amount: 5000, amount_refunded: cents, refunded: cents === 5000, metadata });

const paid = (client: DbClient) => handleDonationCompleted(client, SESSION, STRIPE_EVENT.checkoutCompleted, DEPS);

Deno.test('a donation paid after its session was marked expired or failed is recorded', async () => {
  for (const event of [STRIPE_EVENT.checkoutExpired, STRIPE_EVENT.checkoutAsyncFailed]) {
    const db = donationDb();
    await handleDonationNotPaid(db.client, SESSION, event);
    assertEquals(db.row.status, event === STRIPE_EVENT.checkoutExpired ? 'canceled' : 'failed');
    assertEquals((await (await paid(db.client)).json()).donation_paid, true);
    assertEquals([db.row.status, db.row.stripe_payment_intent_id], ['paid', 'pi_1']);
    await handleDonationNotPaid(db.client, SESSION, event);
    assertEquals(db.row.status, 'paid', 'a late expiry does not undo it');
  }
});

Deno.test('an expiry that lands between the read and the write is retried, not dropped', async () => {
  let once = true;
  const db = donationDb({}, (row) => {
    if (once) row.status = 'canceled';
    once = false;
  });
  assertEquals((await paid(db.client)).status, 500);
  assertEquals((await paid(db.client)).status, 200);
  assertEquals(db.row.status, 'paid');
});

Deno.test('a refund and a completion end the same whichever is delivered first', async () => {
  for (const cents of [5000, 1000]) {
    const ends: unknown[] = [];
    for (const refundFirst of [true, false]) {
      const db = donationDb();
      if (!refundFirst) await paid(db.client);
      assertEquals((await handleDonationRefunded(db.client, refund(cents), NOW))!.status, 200);
      if (refundFirst) await paid(db.client);
      ends.push([db.row.status, db.row.refunded_cents, db.row.stripe_payment_intent_id, typeof db.row.paid_at]);
    }
    assertEquals(ends[0], [cents === 5000 ? 'refunded' : 'partially_refunded', cents, 'pi_1', 'string']);
    assertEquals(ends[1], ends[0]);
  }
});

Deno.test('a completion that lands inside an early refund sends the refund round again', async () => {
  let once = true;
  const db = donationDb({}, (row) => {
    if (once) Object.assign(row, { status: 'paid', stripe_payment_intent_id: 'pi_1' });
    once = false;
  });
  assertEquals((await handleDonationRefunded(db.client, refund(5000), NOW))!.status, 500);
  assertEquals((await handleDonationRefunded(db.client, refund(5000), NOW))!.status, 200);
  assertEquals(db.row.status, 'refunded');
});

Deno.test('a charge that is not a donation goes on to the order ledger', async () => {
  assertEquals(await handleDonationRefunded(donationDb().client, refund(5000, { order_id: 'o1' }), NOW), null);
  const other = donationDb({ status: 'paid', stripe_payment_intent_id: 'pi_other' });
  assertEquals(await handleDonationRefunded(other.client, refund(5000), NOW), null);
  assertEquals(other.row.status, 'paid');
});

Deno.test('a donation erased while its full refund is recorded has the refund sent round again', async () => {
  const db = donationDb({ status: 'paid', stripe_payment_intent_id: 'pi_1' }, (row) => {
    row.id = 'gone';
  });
  assertEquals((await handleDonationRefunded(db.client, refund(5000), NOW))!.status, 500);
});
