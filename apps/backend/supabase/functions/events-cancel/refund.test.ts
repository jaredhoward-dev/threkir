/// `refundOrder` and its SDK-free transport, driven with a recording fake for
/// the database and for `fetch`. The webhook refunds a checkout that completed
/// on a cancelled occurrence through exactly these (decisions § 1833), and the
/// webhook's own handler needs a live Supabase plus `whsec_` keys to drive, so
/// this is where its refund is exercised.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read
/// supabase/functions/events-cancel/refund.test.ts`.

import { assert, assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import {
  buildRefundParams,
  isAlreadyRefundedError,
  refundIdempotencyKey,
  unrecordedPaymentRefundKey,
} from './lib.ts';
import {
  refundFormBody,
  refundOrder,
  refundUnrecordedPayment,
  STRIPE_PAYMENT_INTENTS_URL,
  STRIPE_READ_VERSION,
  STRIPE_REFUNDS_URL,
  StripeRefundError,
  type StripeRefunds,
  PaymentElsewhereError,
  stripeRestRefunds,
  stripeRefundCheck,
} from './refund.ts';

type Row = Record<string, unknown>;
const HERE = 'here.supabase.co';
type Write = { set: Row; where: Array<[string, string, unknown]> };

/// One `event_orders` row behind a supabase-js stand-in that applies its
/// filters, so what a test reads back is what the database would hold. `fail`
/// makes the write that sets that column error.
function orderDb(over: Row = {}, fail: Record<string, true> = {}, settled: string[] = []) {
  const row: Row = {
    id: 'order-1',
    status: 'paid',
    refund_owed_at: null,
    refund_initiated_at: null,
    refund_attempt: 0,
    ...over,
  };
  const writes: Write[] = [];
  const client = {
    from(table: string) {
      if (table === 'payment_problem_settlements') {
        const b: Row = {
          select: () => b,
          eq: () => b,
          neq: () => Promise.resolve({ data: settled.map((reason) => ({ reason })), error: null }),
        };
        return b;
      }
      assertEquals(table, 'event_orders');
      let set: Row | null = null;
      const where: Write['where'] = [];
      const settle = () => {
        const hit = where.every(([op, col, want]) => op === 'in' ? (want as unknown[]).includes(row[col]) : row[col] === want);
        if (set === null) return { data: hit ? { ...row } : null, error: null };
        writes.push({ set, where });
        const [column] = Object.keys(set);
        if (fail[set[column] === null ? `${column}:null` : column]) return { data: null, error: { code: '57014' } };
        if (hit) Object.assign(row, set);
        return { data: hit ? { id: row.id } : null, error: null };
      };
      const b: Record<string, unknown> = {
        select: () => b,
        update: (v: Row) => (set = v, b),
        maybeSingle: () => Promise.resolve(settle()),
        then: (ok: (v: unknown) => unknown, no: (e: unknown) => unknown) => Promise.resolve(settle()).then(ok, no),
      };
      for (const op of ['eq', 'in', 'is']) b[op] = (col: string, v: unknown) => (where.push([op, col, v]), b);
      return b;
    },
  };
  return { row, writes, client: client as unknown as DbClient };
}

/// Stripe as its docs describe it: the first answer under a key is saved and
/// replayed (https://docs.stripe.com/api/idempotent_requests), and a charge
/// refunded in full cannot be refunded again
/// (https://docs.stripe.com/api/refunds/create). Each `plan` entry is what the
/// next NEW key meets.
type Fate = 'ok' | '500' | '500 after refunding' | 'timeout after refunding' | 'timeout' | '402' | '409' | '429' | 'gateway';
function fakeStripe(plan: Fate[] = [], charge = { refunded: false, times: 0 }) {
  const saved = new Map<string, () => unknown>();
  const keys: string[] = [];
  const refund = () => {
    if (charge.refunded) throw new StripeRefundError('already', 'charge_already_refunded', 400, true);
    charge.refunded = true;
    charge.times += 1;
  };
  const stripe: StripeRefunds = {
    isRefunded: () => Promise.resolve(charge.refunded),
    create: (params, key) => {
      assertEquals(params, buildRefundParams('pi_123'));
      keys.push(key);
      const answer = saved.get(key);
      if (answer) return new Promise((ok) => ok(answer()));
      const fate = plan.shift() ?? 'ok';
      const refuse = (status: number, answered = true) => () => {
        throw new StripeRefundError(`stripe ${status}`, null, status, answered);
      };
      return new Promise((ok) => {
        if (fate === '409') return refuse(409)();
        if (fate === '429') return refuse(429)();
        if (fate === 'gateway') return refuse(502, false)();
        if (fate === 'timeout') throw new TypeError('connection reset');
        if (fate !== '500' && fate !== '402') refund();
        saved.set(key, fate.startsWith('500') ? refuse(500) : fate === '402' ? refuse(402) : () => ({}));
        if (fate === 'timeout after refunding') throw new TypeError('connection reset');
        ok(saved.get(key)!());
      });
    },
  };
  return { stripe, keys, charge };
}

const ORDER = { id: 'order-1', status: 'paid', stripe_payment_intent_id: 'pi_123' };
const KEY = (n: number) => refundIdempotencyKey('order-1', n);

Deno.test('refundOrder — marked owed, stamped, then one refund under the order key', async () => {
  for (const status of ['paid', 'partially_refunded']) {
    const db = orderDb({ status });
    const { stripe, keys } = fakeStripe();
    assertEquals(await refundOrder(stripe, db.client, { ...ORDER, status }), { orderId: 'order-1', outcome: 'initiated' });
    assertEquals(keys, [KEY(0)]);
    assertEquals(db.writes.map((w) => Object.keys(w.set)[0]), ['refund_owed_at', 'refund_initiated_at']);
    assert(db.row.refund_owed_at !== null && db.row.refund_initiated_at !== null);
    assertEquals(db.row.status, status, 'the status is the webhook\'s to write');
  }
});

Deno.test('refundOrder — a function that dies before Stripe answers leaves the order owed', async () => {
  // Killed: nothing after the create runs, so what is in the row is all there is.
  const db = orderDb();
  void refundOrder({ isRefunded: () => new Promise(() => {}), create: () => new Promise(() => {}) }, db.client, ORDER);
  await new Promise((r) => setTimeout(r, 0));
  assert(db.row.refund_initiated_at !== null, 'it got as far as the stamp');
  assert(db.row.refund_owed_at !== null, 'and the sweep will list it once the stamp is a day old');
});

Deno.test('refundOrder — an earlier owed mark and an earlier stamp are kept', async () => {
  const db = orderDb({ refund_owed_at: 'before', refund_initiated_at: 'before' });
  assertEquals((await refundOrder(fakeStripe(['402']).stripe, db.client, ORDER)).outcome, 'failed');
  assertEquals([db.row.refund_owed_at, db.row.refund_initiated_at], ['before', 'before']);
});

Deno.test('refundOrder — a mark or a stamp that fails sends no refund', async () => {
  for (const [column, code] of [['refund_owed_at', 'owed_mark_failed'], ['refund_initiated_at', 'stamp_failed']]) {
    const { stripe, keys } = fakeStripe();
    const result = await refundOrder(stripe, orderDb({}, { [column]: true }).client, ORDER);
    assertEquals(result, { orderId: 'order-1', outcome: 'failed', code });
    assertEquals(keys, []);
  }
});

Deno.test('refundOrder — no payment intent fails, still owed, with nothing sent', async () => {
  const db = orderDb();
  const { stripe, keys } = fakeStripe();
  const result = await refundOrder(stripe, db.client, { ...ORDER, stripe_payment_intent_id: null });
  assertEquals(result, { orderId: 'order-1', outcome: 'failed', code: 'missing_payment_intent' });
  assertEquals(keys, []);
  assert(db.row.refund_owed_at !== null && db.row.refund_initiated_at === null);
});

Deno.test('refundOrder — a failed refund clears its stamp and stays owed', async () => {
  const db = orderDb();
  const result = await refundOrder(fakeStripe(['402']).stripe, db.client, ORDER);
  assertEquals(result, { orderId: 'order-1', outcome: 'failed', code: 'stripe_refund_failed' });
  assertEquals(db.row.refund_initiated_at, null);
  assert(db.row.refund_owed_at !== null);
});

Deno.test('refundOrder — a rollback that fails still reports the refund as failed, and it stays owed', async () => {
  const db = orderDb({}, { 'refund_initiated_at:null': true });
  assertEquals((await refundOrder(fakeStripe(['402']).stripe, db.client, ORDER)).outcome, 'failed');
  assert(db.row.refund_owed_at !== null && db.row.refund_initiated_at !== null);
});

Deno.test('refundOrder — an already-refunded charge is done, and keeps its stamp', async () => {
  const db = orderDb();
  const { stripe, keys } = fakeStripe([], { refunded: true, times: 1 });
  assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'already_refunded');
  assertEquals(keys, [], 'asked first, so nothing is sent');
  assert(db.row.refund_initiated_at !== null);
  // The refund lands between the question and the create.
  const raced = fakeStripe([], { refunded: true, times: 1 });
  raced.stripe.isRefunded = () => Promise.resolve(false);
  assertEquals((await refundOrder(raced.stripe, orderDb().client, ORDER)).outcome, 'already_refunded');
});

// ── A new key only after an answer (decisions § 3406) ────────────────────────

Deno.test('a saved 500 is not replayed for a day: the next try has a new key and refunds', async () => {
  const db = orderDb();
  const { stripe, keys, charge } = fakeStripe(['500']);
  assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'failed');
  assertEquals(db.row.refund_attempt, 1);
  assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'initiated');
  assertEquals(keys, [KEY(0), KEY(1)]);
  assertEquals(charge.times, 1);
});

Deno.test('no answer, a busy key, a rate limit or a gateway error keeps the key', async () => {
  for (const fate of ['timeout', '409', '429', 'gateway'] as Fate[]) {
    const db = orderDb();
    const { stripe, keys } = fakeStripe([fate]);
    assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'failed', fate);
    assertEquals(db.row.refund_attempt, 0, fate);
    await refundOrder(stripe, db.client, ORDER);
    assertEquals(keys, [KEY(0), KEY(0)], fate);
  }
});

Deno.test('an error while asking whether it is refunded sends nothing and keeps the key', async () => {
  const db = orderDb();
  const { stripe, keys } = fakeStripe();
  stripe.isRefunded = () => Promise.reject(new StripeRefundError('oops', null, 500, true));
  assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'failed');
  assertEquals([keys, db.row.refund_attempt], [[], 0]);
});

Deno.test('two keys never both refund: every order of failures moves the money once', async () => {
  const fates: Fate[] = ['ok', '500', '500 after refunding', 'timeout', 'timeout after refunding', '402', '409', '429', 'gateway'];
  for (const a of fates) {
    for (const b of fates) {
      for (const c of fates) {
        for (const blind of [false, true]) {
          const db = orderDb();
          const { stripe, keys, charge } = fakeStripe([a, b, c]);
          // Blind: the question is answered just before another try lands.
          if (blind) stripe.isRefunded = () => Promise.resolve(false);
          let last = '';
          for (let i = 0; i < 6; i++) last = (await refundOrder(stripe, db.client, ORDER)).outcome;
          assertEquals(charge.times, 1, `${a}, ${b}, ${c}, blind ${blind}: ${keys.join(' ')}`);
          assert(['initiated', 'already_refunded'].includes(last), `${a}, ${b}, ${c}: ended ${last}`);
        }
      }
    }
  }
});

Deno.test('two callers at once move the number on once', async () => {
  const db = orderDb();
  const { stripe, charge } = fakeStripe(['500']);
  await Promise.all([refundOrder(stripe, db.client, ORDER), refundOrder(stripe, db.client, ORDER)]);
  assertEquals(db.row.refund_attempt, 1);
  await Promise.all([refundOrder(stripe, db.client, ORDER), refundOrder(stripe, db.client, ORDER)]);
  assertEquals(charge.times, 1);
});

Deno.test('a payment with no order row is refunded once, under its own key', async () => {
  const { stripe, keys, charge } = fakeStripe(['timeout after refunding']);
  assertEquals((await refundUnrecordedPayment(stripe, 'order-1', 'pi_123')).outcome, 'failed');
  assertEquals((await refundUnrecordedPayment(stripe, 'order-1', 'pi_123')).outcome, 'already_refunded');
  assertEquals(keys, [unrecordedPaymentRefundKey('order-1', 'pi_123')]);
  assertEquals(charge.times, 1);
});

// ── the one refund transport (decisions § 1839) ──────────────────────────────

function recordingFetch(response: Response) {
  const requests: Array<{ url: string; init: RequestInit }> = [];
  const impl = ((url: string, init: RequestInit) => {
    requests.push({ url, init });
    return Promise.resolve(response);
  }) as unknown as typeof fetch;
  return { requests, impl };
}

Deno.test('refundFormBody — exactly the builder keys, booleans as true', () => {
  const body = refundFormBody(buildRefundParams('pi_abc'));
  assertEquals([...body.entries()].sort(), [
    ['payment_intent', 'pi_abc'],
    ['refund_application_fee', 'true'],
    ['reverse_transfer', 'true'],
  ]);
});

Deno.test('stripeRestRefunds — POSTs the form body with the key it was given', async () => {
  const { requests, impl } = recordingFetch(Response.json({ id: 're_1' }));
  await stripeRestRefunds('sk_test_x', [HERE], impl).create(
    buildRefundParams('pi_abc'),
    refundIdempotencyKey('order-9', 0),
  );
  assertEquals(requests.length, 1);
  const [{ url, init }] = requests;
  assertEquals(url, STRIPE_REFUNDS_URL);
  assertEquals(init.method, 'POST');
  const headers = init.headers as Record<string, string>;
  assertEquals(headers['Idempotency-Key'], 'event-order-refund:order-9');
  assertEquals(headers['Authorization'], 'Bearer sk_test_x');
  assertEquals(headers['Content-Type'], 'application/x-www-form-urlencoded');
  assertEquals(String(init.body), String(refundFormBody(buildRefundParams('pi_abc'))));
});

Deno.test('stripeRestRefunds — charge_already_refunded reads as done, like the SDK error', async () => {
  const { impl } = recordingFetch(
    Response.json(
      { error: { code: 'charge_already_refunded', message: 'Charge has already been refunded.' } },
      { status: 400 },
    ),
  );
  let thrown: unknown;
  try {
    await stripeRestRefunds('sk_test_x', [HERE], impl).create(buildRefundParams('pi_abc'), 'k');
  } catch (e) {
    thrown = e;
  }
  assert(thrown instanceof StripeRefundError);
  assert(isAlreadyRefundedError(thrown));
});

Deno.test('stripeRestRefunds — any other non-2xx fails, with or without a JSON body', async () => {
  for (const response of [
    Response.json({ error: { code: 'resource_missing', message: 'No such payment_intent' } }, { status: 404 }),
    new Response('upstream timeout', { status: 502 }),
  ]) {
    let thrown: unknown;
    try {
      await stripeRestRefunds('sk_test_x', [HERE], recordingFetch(response).impl).create(
        buildRefundParams('pi_abc'),
        'k',
      );
    } catch (e) {
      thrown = e;
    }
    assert(thrown instanceof StripeRefundError, `a ${response.status} must throw`);
    assert(!isAlreadyRefundedError(thrown), `a ${response.status} is not an already-refunded charge`);
  }
});

Deno.test('stripeRestRefunds — an answer is told apart from a gateway speaking for Stripe', async () => {
  for (
    const [response, answered] of [
      [Response.json({ error: { type: 'api_error' } }, { status: 500 }), true],
      [new Response('Bad Gateway', { status: 502 }), false],
      [Response.json({ message: 'proxy' }, { status: 503 }), false],
    ] as Array<[Response, boolean]>
  ) {
    const thrown = await stripeRestRefunds('sk_test_x', [HERE], recordingFetch(response).impl)
      .create(buildRefundParams('pi_abc'), 'k').then(() => null, (e) => e);
    assert(thrown instanceof StripeRefundError);
    assertEquals([thrown.status, thrown.answered], [response.status, answered]);
  }
});

Deno.test('stripeRestRefunds — reads the charge, and refuses to guess when there is none to read', async () => {
  for (const refunded of [true, false]) {
    const { requests, impl } = recordingFetch(Response.json({ latest_charge: { refunded } }));
    assertEquals(await stripeRestRefunds('sk_test_x', [HERE], impl).isRefunded('pi_abc'), refunded);
    assertEquals(requests[0].url, `${STRIPE_PAYMENT_INTENTS_URL}/pi_abc?expand[]=latest_charge`);
    assertEquals(requests[0].init.method, undefined);
    assertEquals((requests[0].init.headers as Record<string, string>)['Stripe-Version'], STRIPE_READ_VERSION);
  }
  for (
    const response of [
      Response.json({ latest_charge: null }),
      Response.json({ latest_charge: 'ch_unexpanded' }),
      Response.json({ error: { code: 'resource_missing' } }, { status: 404 }),
    ]
  ) {
    const failed = await stripeRestRefunds('sk_test_x', [HERE], recordingFetch(response).impl)
      .isRefunded('pi_abc').then(() => false, () => true);
    assert(failed);
  }
});

Deno.test('stripeRestRefunds — another deployment\'s payment is refused, an unmarked or own one is read', async () => {
  const read = (metadata: Record<string, string>, environments = [HERE]) =>
    stripeRestRefunds('sk_test_x', environments, recordingFetch(Response.json({ metadata, latest_charge: { refunded: false } })).impl)
      .isRefunded('pi_abc');
  assertEquals(await read({ env: HERE }), false);
  assertEquals(await read({}), false);
  assertEquals(await read({ env: 'other.supabase.co' }, [HERE, 'other.supabase.co']), false, 'a host we had before is our own');
  for (const env of ['other.supabase.co', 'local']) {
    assert(await read({ env }).then(() => false, (e) => e instanceof PaymentElsewhereError), env);
  }
});

Deno.test('refundOrder — a payment of another deployment is not refunded, and stays owed', async () => {
  const db = orderDb();
  const { stripe, keys } = fakeStripe();
  stripe.isRefunded = () => Promise.reject(new PaymentElsewhereError());
  const result = await refundOrder(stripe, db.client, ORDER);
  assertEquals([result.outcome, result.code, keys.length], ['failed', 'other_environment', 0]);
  assertEquals([db.row.refund_initiated_at, db.row.refund_owed_at !== null], [null, true]);
});

Deno.test('refundOrder — a payment a person settled is never refunded by itself', async () => {
  for (
    const [reason, outcome, code] of [
      ['refund_stuck', 'already_refunded', undefined],
      ['refund_returned', 'already_refunded', undefined],
      ['part_refund_returned', 'failed', 'settled_by_hand'],
    ] as const
  ) {
    const db = orderDb({}, {}, [reason]);
    const { stripe, keys } = fakeStripe();
    const result = await refundOrder(stripe, db.client, ORDER);
    assertEquals([result.outcome, result.code, keys.length], [outcome, code, 0], reason);
    assertEquals(result.byHand, outcome === 'already_refunded' ? true : undefined, reason);
  }
});

Deno.test('refundOrder — a missing seat settled by a person is refunded when the date is called off, not when a delivery finds it full', async () => {
  for (const [settled, unseated, outcome] of [
    [['paid_without_seat'], undefined, 'initiated'],
    [['paid_without_seat'], 'called_off', 'initiated'],
    [['paid_without_seat'], 'full', 'failed'],
    [['paid_without_seat'], 'already_paid', 'failed'],
    [['paid_without_seat', 'refund_returned'], undefined, 'already_refunded'],
  ] as const) {
    const db = orderDb({}, {}, [...settled]);
    const { stripe, keys } = fakeStripe();
    const result = await refundOrder(stripe, db.client, ORDER, unseated);
    assertEquals([result.outcome, keys.length], [outcome, outcome === 'initiated' ? 1 : 0], `${settled} ${unseated}`);
  }
});

Deno.test('refundOrder — a dropped date settled earlier does not stop a refund decided later', async () => {
  const db = orderDb({}, {}, ['date_dropped']);
  const { stripe, keys, charge } = fakeStripe();
  assertEquals((await refundOrder(stripe, db.client, ORDER)).outcome, 'initiated');
  assertEquals([keys.length, charge.times], [1, 1]);
  // The money for it went back another way, or a part of it did.
  for (
    const [reasons, outcome] of [
      [['date_dropped', 'refund_returned'], 'already_refunded'],
      [['date_dropped', 'part_refund_returned'], 'failed'],
    ] as const
  ) {
    const other = fakeStripe();
    const result = await refundOrder(other.stripe, orderDb({}, {}, [...reasons]).client, ORDER);
    assertEquals([result.outcome, other.keys.length], [outcome, 0], reasons.join());
  }
});

Deno.test('refundOrder — an order that moved since it was read says where it went', async () => {
  for (
    const [status, outcome, code] of [
      ['refunded', 'already_refunded', undefined],
      ['refund_failed', 'failed', 'order_not_charged'],
    ] as const
  ) {
    const { stripe, keys } = fakeStripe();
    const result = await refundOrder(stripe, orderDb({ status }).client, ORDER);
    assertEquals([result.outcome, result.code, keys.length], [outcome, code, 0], status);
  }
  const { stripe, keys } = fakeStripe();
  const gone = await refundOrder(stripe, orderDb({ id: 'another' }).client, ORDER);
  assertEquals([gone.code, keys.length], ['order_gone', 0]);
});

Deno.test('stripeRefundCheck says yes only when refunds that have not failed cover the payment', async () => {
  const ask = (charge: unknown, metadata = {}, status = 200) =>
    stripeRefundCheck('sk', ['here.supabase.co'], (url) => {
      assert(String(url).endsWith('/pi_1?expand[]=latest_charge.refunds'));
      return Promise.resolve(Response.json({ latest_charge: charge, metadata }, { status }));
    })('pi_1');
  const paid = (refunds: unknown[], over = {}) => ({ amount: 2000, refunded: true, refunds: { data: refunds, has_more: false }, ...over });
  const r = (status: string, amount = 2000) => ({ status, amount });
  assertEquals(await ask(paid([r('failed'), r('pending')])), true);
  assertEquals(await ask(paid([r('succeeded', 500), r('succeeded', 1500)])), true);
  assertEquals(await ask(paid([r('failed')])), false, 'the charge can say refunded for longer than it is');
  assertEquals(await ask(paid([r('failed', 500), r('succeeded', 1500)])), false);
  assertEquals(await ask(paid([r('requires_action')])), false);
  assertEquals(await ask(paid([r('succeeded')], { refunded: false })), false);
  assertEquals(await ask(paid([r('succeeded')], { refunds: { data: [r('succeeded')], has_more: true } })), false);
  await assertRejects(() => ask({ amount: 2000, refunded: true }));
  await assertRejects(() => ask(null));
  await assertRejects(() => ask(paid([r('succeeded')]), {}, 500));
  await assertRejects(() => ask(paid([r('succeeded')]), { env: 'other.supabase.co' }), PaymentElsewhereError);
});
