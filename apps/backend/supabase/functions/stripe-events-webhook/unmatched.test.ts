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

const FRESH = { id: 'u1', state_changed_at: '2026-12-01T00:00:00.000Z', refunded_at: null, failed_refund_ids: [], failed_refund_at: [], failed_refund_cents: [], amount_cents: 5000 };

/// Every ledger is empty; only `unmatched_payments` keeps what it is given.
function ledger(rows: Row[] = []) {
  const client = {
    from(table: string) {
      let set: Row | null = null;
      const where: Array<(r: Row) => boolean> = [];
      const settle = () => {
        const hits = table === 'unmatched_payments' ? rows.filter((r) => where.every((w) => w(r))) : [];
        if (set) for (const r of hits) Object.assign(r, set);
        return { data: hits[0] ? { ...hits[0] } : null, error: null };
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
        // An array, as PostgREST takes one.
        filter: (c: string, _eq: 'eq', v: string) => (
          where.push((r) => `{${(r[c] as unknown[]).map((x) => JSON.stringify(x)).join(',')}}` === v), b
        ),
        is: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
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
  assertEquals((await (await handleOrderRefunded(db.client, charge(false), NOW)).json()).unmatched_payment, 'part_refunded');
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

Deno.test('a later event about a failure, heard first, does not outrank the refund made in between', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refunded', refunded_at: FRESH.state_changed_at }]);
  await reopenUnmatchedRefund(db.client, failure('re_1'), minute(5000));
  await handleOrderRefunded(db.client, paidBack, minute(2));
  assertEquals(db.rows[0].state, 'refund_failed', 'as far as we know the bank sent this one back too');
  assertEquals((await (await reopenUnmatchedRefund(db.client, failure('re_1'), minute(1)))!.json()).skipped, 'refund_replaced');
  assertEquals([db.rows[0].state, db.rows[0].state_changed_at], ['refunded', minute(2).toISOString()]);
  assertEquals([db.rows[0].failed_refund_ids, db.rows[0].failed_refund_at], [['re_1'], [minute(1).toISOString()]]);
});

Deno.test('nor does it when another refund had failed before', async () => {
  const db = ledger([{
    ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_failed', state_changed_at: minute(5000).toISOString(),
    refunded_at: minute(9).toISOString(), failed_refund_ids: ['re_0', 're_1'],
    failed_refund_at: [minute(1).toISOString(), minute(5000).toISOString()], failed_refund_cents: [5000, 5000],
  }]);
  await reopenUnmatchedRefund(db.client, failure('re_1'), minute(8));
  assertEquals(db.rows[0].state, 'refunded');
  await reopenUnmatchedRefund(db.client, failure('re_2'), minute(9));
  assertEquals(db.rows[0].state, 'refund_failed', 'the same second proves nothing');
});

Deno.test('a part that comes back is kept with its amount and leaves the rest of the payment alone', async () => {
  const part = (id: string, amount: number) => readRefund({ id, payment_intent: 'pi_1', status: 'failed', amount });
  for (const state of ['needs_person', 'refund_due', 'refunded']) {
    const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state }]);
    const res = await reopenUnmatchedRefund(db.client, part('re_1', 700), minute(1));
    assertEquals((await res!.json()).unmatched_payment, 'part_refund_returned');
    await reopenUnmatchedRefund(db.client, part('re_2', 300), minute(2));
    const [row] = db.rows;
    assertEquals([row.state, row.state_changed_at, row.amount_cents], [state, FRESH.state_changed_at, 5000]);
    assertEquals([row.failed_refund_ids, row.failed_refund_cents], [['re_1', 're_2'], [700, 300]]);
  }
});

Deno.test('of two failures delivered at once the one that loses comes round again', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'needs_person' }]);
  const send = (id: string) => reopenUnmatchedRefund(db.client, readRefund({ id, payment_intent: 'pi_1', status: 'failed', amount: 700 }), minute(1));
  const both = await Promise.all([send('re_1'), send('re_2')]);
  assertEquals(both.map((res) => res!.status), [200, 500]);
  assertEquals((await send('re_2'))!.status, 200);
  assertEquals(db.rows[0].failed_refund_ids, ['re_1', 're_2']);
});

Deno.test('a part refunded while a person has the dropped date is remembered, and settles or relists nothing', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'needs_person', part_refunded_at: null }]);
  const part = readCharge({ payment_intent: 'pi_1', amount: 5000, amount_refunded: 700, refunded: false });
  const now = () => [db.rows[0].state, db.rows[0].state_changed_at, db.rows[0].part_refunded_at, db.rows[0].refunded_at];
  await handleOrderRefunded(db.client, part, minute(5));
  assertEquals(now(), ['needs_person', FRESH.state_changed_at, minute(5).toISOString(), null]);
  await handleOrderRefunded(db.client, part, minute(2));
  assertEquals(now()[2], minute(5).toISOString(), 'an older one does not shorten it');
});

Deno.test('a full refund from the dashboard while a person has the dropped date closes it, and its failure owes it again', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'needs_person', part_refunded_at: minute(1).toISOString() }]);
  const now = () => [db.rows[0].state, db.rows[0].state_changed_at, db.rows[0].refunded_at];
  await handleOrderRefunded(db.client, paidBack, minute(5));
  assertEquals(now(), ['refunded', minute(5).toISOString(), minute(5).toISOString()]);
  await reopenUnmatchedRefund(db.client, failure('re_1'), minute(6));
  assertEquals(now(), ['refund_failed', minute(6).toISOString(), minute(5).toISOString()]);
});

Deno.test('a full refund heard after a later failure does not call the payment returned', async () => {
  const db = ledger([{
    ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_due', failed_refund_ids: ['re_0'], failed_refund_at: [minute(5).toISOString()], failed_refund_cents: [5000],
  }]);
  await handleOrderRefunded(db.client, paidBack, minute(2));
  assertEquals([db.rows[0].state, db.rows[0].state_changed_at], ['refund_failed', minute(5).toISOString()]);
  await handleOrderRefunded(db.client, paidBack, minute(6));
  assertEquals(db.rows[0].state, 'refunded', 'one made after it does');
});

Deno.test('a failure that is older than the debt, or of a part of it, leaves the debt open', async () => {
  const due = { ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_due', state_changed_at: minute(3).toISOString() };
  const part = readRefund({ id: 're_p', payment_intent: 'pi_1', status: 'failed', amount: 700 });
  const cases = [[failure('re_1'), 2, 'refund_due'], [part, 4, 'refund_due'], [failure('re_1'), 4, 'refund_failed']] as const;
  for (const [refund, at, want] of cases) {
    const db = ledger([{ ...due }]);
    await reopenUnmatchedRefund(db.client, refund, minute(at));
    assertEquals([db.rows[0].state, db.rows[0].failed_refund_ids], [want, [refund.id]]);
  }
});

Deno.test('a part refunded before we heard the order was gone keeps the record, and its failure is listed', async () => {
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refunded' }]);
  const part = readCharge({ payment_intent: 'pi_1', amount: 5000, amount_refunded: 700, refunded: false });
  assertEquals((await (await handleOrderRefunded(db.client, part, NOW)).json()).unmatched_payment, 'part_refunded');
  assertEquals([db.rows[0].state, db.rows[0].state_changed_at, db.rows[0].part_refunded_at, db.rows[0].refunded_at], ['refunded', NOW.toISOString(), NOW.toISOString(), null]);
  await handleOrderRefunded(db.client, part, minute(-5));
  assertEquals(db.rows[0].state_changed_at, NOW.toISOString(), 'an older one does not shorten it');
  await reopenUnmatchedRefund(db.client, readRefund({ id: 're_p', payment_intent: 'pi_1', status: 'failed', amount: 700 }), minute(1));
  assertEquals([db.rows[0].state, db.rows[0].failed_refund_cents], ['refunded', [700]]);
});

Deno.test('a refund and a failure in the same second are told apart by Stripe, and only by a clear yes', async () => {
  const at = NOW.toISOString();
  const answers = { yes: () => Promise.resolve(true), no: () => Promise.resolve(false), none: () => Promise.reject(new Error('down')) };
  const listed = { ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_failed', state_changed_at: at, failed_refund_ids: ['re_1'], failed_refund_at: [at], failed_refund_cents: [5000] };
  for (const [answer, status, state] of [['yes', 200, 'refunded'], ['no', 200, 'refund_failed'], ['none', 500, 'refund_failed']] as const) {
    const heardLast = ledger([{ ...listed }]);
    assertEquals((await handleOrderRefunded(heardLast.client, paidBack, NOW, answers[answer])).status, status, answer);
    assertEquals(heardLast.rows[0].state, state, answer);
    const heardFirst = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refunded', refunded_at: at }]);
    assertEquals((await reopenUnmatchedRefund(heardFirst.client, failure('re_1'), NOW, answers[answer]))!.status, status, answer);
    assertEquals(heardFirst.rows[0].state, state, answer);
    // The next word on either finds it settled, or asks again.
    await handleOrderRefunded(heardLast.client, paidBack, NOW, answers.yes);
    await reopenUnmatchedRefund(heardFirst.client, failure('re_1'), minute(5000), answers.yes);
    assertEquals([heardLast.rows[0].state, heardFirst.rows[0].state], ['refunded', 'refunded'], answer);
    // The refund that stood fails in that second too.
    await reopenUnmatchedRefund(heardFirst.client, failure('re_2'), NOW, answers.no);
    assertEquals([heardFirst.rows[0].state, heardFirst.rows[0].refunded_at], ['refund_failed', at], answer);
  }
});

Deno.test('Stripe is not asked when the seconds already say', async () => {
  const asked = () => Promise.reject(new Error('asked'));
  const db = ledger([{ ...FRESH, stripe_payment_intent_id: 'pi_1', state: 'refund_failed', state_changed_at: minute(1).toISOString() }]);
  assertEquals((await handleOrderRefunded(db.client, paidBack, new Date(minute(1).getTime() + 1000), asked)).status, 200);
  assertEquals((await reopenUnmatchedRefund(db.client, failure('re_1'), minute(1), asked))!.status, 200);
  assertEquals(db.rows[0].state, 'refunded');
});
