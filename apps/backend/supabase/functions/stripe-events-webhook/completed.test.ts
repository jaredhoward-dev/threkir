/// The seat confirm arm (`handleCompleted`, completed.ts) driven end to end
/// against a scripted database client and a recording refund transport: the
/// cancelled-occurrence branch on both sides of the `pending -> paid` CAS
/// (decisions § 1833, § 1839), every way its refund can come out, and the read
/// errors that decide between a retry and a 200; and every payment that buys no
/// seat (§ 3406). No stack, no network.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/completed.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { buildRefundParams, refundIdempotencyKey, unrecordedPaymentRefundKey } from '../events-cancel/lib.ts';
import { StripeRefundError, type StripeRefunds } from '../events-cancel/refund.ts';
import { handleCompleted } from './completed.ts';
import { type CheckoutSession, STRIPE_EVENT } from './lib.ts';
import type { RefundDeps } from './unmatched.ts';

const HERE = 'here.supabase.co';

type Op = [string, ...unknown[]];
interface Call {
  table: string;
  ops: Op[];
}
type Result = { data?: unknown; error?: { code: string; message?: string } | null; count?: number | null };

/// A supabase-js stand-in: every `.from()` chain is recorded, and whatever ends
/// it (`maybeSingle()` or a bare `await`) resolves to `respond(call)`.
function fakeDb(respond: (call: Call) => Result) {
  const calls: Call[] = [];
  const client = {
    from(table: string) {
      const call: Call = { table, ops: [] };
      calls.push(call);
      const builder: Record<string, unknown> = {};
      for (const name of ['select', 'update', 'upsert', 'delete', 'eq', 'neq', 'in', 'is', 'limit']) {
        builder[name] = (...args: unknown[]) => {
          call.ops.push([name, ...args]);
          return builder;
        };
      }
      const settle = () => Promise.resolve({ data: null, error: null, count: null, ...respond(call) });
      builder.maybeSingle = () => {
        call.ops.push(['maybeSingle']);
        return settle();
      };
      builder.then = (resolve: (v: unknown) => unknown, reject: (e: unknown) => unknown) =>
        settle().then(resolve, reject);
      return builder;
    },
  };
  return { calls, client: client as unknown as DbClient };
}

const first = (call: Call) => call.ops[0]?.[0];
const payload = (call: Call) => call.ops[0]?.[1] as Record<string, unknown>;

const ORDER_ROW = {
  id: 'order-1',
  status: 'pending',
  event_id: 'event-1',
  instance_start: '2026-07-01T18:00:00+00:00',
  buyer_user_id: 'buyer-1',
  stripe_payment_intent_id: null,
  refund_initiated_at: null as string | null,
  refund_owed_at: null as string | null,
};

const SESSION: CheckoutSession = {
  id: 'cs_1',
  paymentIntentId: 'pi_live',
  paymentStatus: 'paid',
  amountCents: 2200,
  currency: 'usd',
  metadata: {
    env: HERE,
    event_id: 'event-1',
    buyer_user_id: 'buyer-1',
    instance_start: '2026-07-01T18:00:00+00:00',
    order_id: 'order-1',
  },
};

interface Script {
  orderRead?: Result;
  /// The exception reads in order: the pre-CAS read, then the post-CAS re-read.
  exceptionReads?: Result[];
  cas?: Result;
  stamp?: Result;
  capacity?: number | null;
  seat?: Result;
  /// Later seat attempts, once `seat` has answered the first.
  laterSeats?: Result[];
  /// Whether the order already has a seat, as a retry reads it.
  held?: Result;
  /// What deleting a demoted seat removed.
  removed?: Result;
  /// The `refund_owed_at` mark.
  mark?: Result;
  /// The buyer's own row on this date before the seat is written.
  before?: Result;
  /// The write to `unmatched_payments`.
  unmatched?: Result;
  /// The row that write left, as the refund arm reads it back.
  unmatchedRow?: Result;
  going?: number;
  /// The order as re-read after a refused seat, or after a lost CAS.
  orderAfterSeat?: Result;
}

/// The happy path unless a step is overridden: the order is pending, the
/// occurrence is on, the CAS wins, the event is unlimited, the seat lands.
function scripted(script: Script) {
  let orderReads = 0;
  const seats = [script.seat ?? { data: { status: 'going' } }, ...(script.laterSeats ?? [])];
  const exceptionReads = [...(script.exceptionReads ?? [{ data: null }, { data: null }])];
  return fakeDb((call) => {
    if (call.table === 'event_orders' && first(call) === 'select') {
      if (call.ops[0][1] === 'refund_attempt') return { data: { refund_attempt: 0 } };
      return orderReads++ === 0
        ? script.orderRead ?? { data: ORDER_ROW }
        : script.orderAfterSeat ?? { data: { ...ORDER_ROW, status: 'paid' } };
    }
    if (call.table === 'event_exceptions') return exceptionReads.shift() ?? { data: null };
    if (call.table === 'event_orders' && first(call) === 'update') {
      const set = payload(call);
      if ('refund_owed_at' in set) return script.mark ?? { data: { id: 'order-1' } };
      if ('status' in set) return script.cas ?? { data: { ...ORDER_ROW, status: 'paid' } };
      if ('refund_attempt' in set || 'seated_at' in set) return {};
      return set.refund_initiated_at === null ? {} : (script.stamp ?? {});
    }
    if (call.table === 'events') return { data: { capacity: script.capacity ?? null } };
    if (call.table === 'event_attendees' && first(call) === 'select') {
      if (call.ops.some((op) => op[1] === 'order_id')) return script.held ?? { data: null };
      return call.ops.some((op) => op[0] === 'neq') ? { count: script.going ?? 0 } : script.before ?? { data: null };
    }
    if (call.table === 'event_attendees' && first(call) === 'upsert') {
      return seats.shift() ?? { data: { status: 'going' } };
    }
    if (call.table === 'payment_problem_settlements') return { data: [] };
    if (call.table === 'unmatched_payments' && first(call) === 'select') {
      return script.unmatchedRow ?? { data: { id: 'u1', state: 'refund_due' } };
    }
    if (call.table === 'unmatched_payments') return script.unmatched ?? {};
    if (call.table === 'event_attendees' && (first(call) === 'delete' || first(call) === 'update')) {
      return script.removed ?? { data: [{ status: 'waitlisted' }] };
    }
    throw new Error(`unscripted call on ${call.table}: ${JSON.stringify(call.ops)}`);
  });
}

function recordingTransport(fail?: unknown, refunded = false) {
  const keys: string[] = [];
  const refunds: Array<{ params: unknown; key: string }> = [];
  const deps = (stripeSecretKey: string | null): RefundDeps => ({
    stripeSecretKey,
    environments: [HERE],
    transport: (key: string): StripeRefunds => {
      keys.push(key);
      return {
        isRefunded: () => Promise.resolve(refunded),
        create: (params, idempotencyKey) => {
          refunds.push({ params, key: idempotencyKey });
          return fail === undefined ? Promise.resolve({}) : Promise.reject(fail);
        },
      };
    },
  });
  return { keys, refunds, deps };
}

const tables = (calls: Call[]) => calls.map((c) => `${c.table}:${first(c)}`);
const casCount = (calls: Call[]) =>
  calls.filter((c) => c.table === 'event_orders' && first(c) === 'update' && 'status' in payload(c)).length;
const isStampWrite = (c: Call) =>
  c.table === 'event_orders' && first(c) === 'update' && 'refund_initiated_at' in payload(c);
const isMark = (c: Call) => c.table === 'event_orders' && first(c) === 'update' && 'refund_owed_at' in payload(c);
const seated = (calls: Call[]) => calls.some((c) => c.table === 'event_attendees' && first(c) === 'upsert');

async function run(script: Script, refunds: RefundDeps) {
  const db = scripted(script);
  const res = await handleCompleted(db.client, SESSION, STRIPE_EVENT.checkoutCompleted, refunds);
  return { status: res.status, body: await res.json(), calls: db.calls };
}

Deno.test('cancelled before the CAS: marked paid, never seated, refunded under the order key', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run(
    { exceptionReads: [{ data: { event_id: 'event-1' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 200);
  assertEquals(body, { ok: true, occurrence_cancelled: true, refund: 'initiated', order_id: 'order-1' });
  assertEquals(casCount(calls), 1, 'the money arrived, so the order is paid first');
  assert(!seated(calls), 'a cancelled occurrence seats nobody');
  assertEquals(
    calls.filter((c) => c.table === 'event_exceptions').length,
    1,
    'a cancel seen before the CAS needs no second read',
  );
  assertEquals(t.keys, ['sk_test_x']);
  assertEquals(t.refunds, [{ params: buildRefundParams('pi_live'), key: refundIdempotencyKey('order-1', 0) }]);
  const stamp = calls.find(isStampWrite);
  assert(stamp, 'the refund is stamped before it is sent');
  assert(
    stamp.ops.some((op) => op[0] === 'eq' && op[1] === 'status' && op[2] === 'paid'),
    'the stamp is guarded on the status the CAS wrote',
  );
});

Deno.test('cancelled only by the re-read after the CAS: still refunded, still not seated', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { exceptionReads: [{ data: null }, { data: { event_id: 'event-1' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(body.occurrence_cancelled, true);
  assertEquals(body.refund, 'initiated');
  assertEquals(t.refunds.length, 1);
  assert(!seated(calls));
  const order = tables(calls);
  assert(
    order.indexOf('event_orders:update') < order.lastIndexOf('event_exceptions:select'),
    'the second read happens after the CAS',
  );
  const reread = calls.filter((c) => c.table === 'event_exceptions')[1];
  assertEquals(reread.ops.filter((op) => op[0] === 'eq'), [
    ['eq', 'event_id', 'event-1'],
    ['eq', 'instance_start', '2026-07-01T18:00:00+00:00'],
  ]);
});

Deno.test('a re-read that errors seats the buyer and refunds nothing', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run(
    { exceptionReads: [{ data: null }, { error: { code: '57014' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 200, 'the order is paid: a 500 would buy no retry');
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  assert(seated(calls));
  assertEquals(t.refunds, [], 'a read error is not a cancellation');
});

Deno.test('the occurrence is on: seated, no refund', async () => {
  const t = recordingTransport();
  const { body, calls } = await run({}, t.deps('sk_test_x'));
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  assertEquals(calls.filter((c) => c.table === 'event_exceptions').length, 2);
  assertEquals(t.keys, []);
});

Deno.test('an event moved while the buyer was paying seats them on the date the order moved to', async () => {
  const moved = '2026-07-02T19:30:00+00:00';
  const t = recordingTransport();
  const { body, calls } = await run(
    { cas: { data: { ...ORDER_ROW, status: 'paid', instance_start: moved } }, capacity: 5 },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  const seat = calls.find((c) => c.table === 'event_attendees' && first(c) === 'upsert');
  assertEquals(payload(seat!).instance_start, moved);
  const count = calls.find((c) => c.table === 'event_attendees' && first(c) === 'select');
  assert(
    count!.ops.some((op) => op[0] === 'eq' && op[1] === 'instance_start' && op[2] === moved),
    'the capacity recheck counts the date being seated',
  );
  const reread = calls.filter((c) => c.table === 'event_exceptions')[1];
  assert(
    reread.ops.some((op) => op[0] === 'eq' && op[1] === 'instance_start' && op[2] === moved),
    'and the cancellation re-read asks about it',
  );
});

Deno.test('Stripe unset on a cancelled occurrence: paid, unseated, reported owed, nothing sent', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run(
    { exceptionReads: [{ data: { event_id: 'event-1' } }] },
    t.deps(null),
  );
  assertEquals(status, 200);
  assertEquals(body, { ok: true, occurrence_cancelled: true, refund: 'owed', order_id: 'order-1' });
  assertEquals(casCount(calls), 1);
  assert(!seated(calls));
  assertEquals(t.keys, [], 'no transport is built without a key');
  assert(!calls.some(isStampWrite), 'no stamp: nothing is in flight');
  assert(calls.some(isMark), 'marked owed, so it stays listed when the host puts the date back on');
});

Deno.test('Stripe refuses the refund: reported owed with a 200, and the stamp rolled back', async () => {
  const t = recordingTransport(new StripeRefundError('declined', 'card_declined', 402, true));
  const { status, body, calls } = await run(
    { exceptionReads: [{ data: { event_id: 'event-1' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 200, 'a retry finds no transition; the sweep is the retry');
  assertEquals(body, { ok: true, occurrence_cancelled: true, refund: 'owed', order_id: 'order-1' });
  assertEquals(t.refunds.length, 1);
  const stampWrites = calls.filter(isStampWrite);
  assertEquals(stampWrites.map((c) => payload(c).refund_initiated_at === null), [false, true]);
  assert(
    calls.findIndex(isMark) !== -1 && calls.findIndex(isMark) < calls.findIndex(isStampWrite),
    'marked owed first: the called-off date can be put back on, and then nothing else lists it',
  );
  assert(!seated(calls));
});

Deno.test('a charge Stripe already refunded reads as done', async () => {
  const t = recordingTransport(new StripeRefundError('already', 'charge_already_refunded', 400, true));
  const { status, body } = await run(
    { exceptionReads: [{ data: { event_id: 'event-1' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 200);
  assertEquals(body, {
    ok: true,
    occurrence_cancelled: true,
    refund: 'already_refunded',
    order_id: 'order-1',
  });
});

Deno.test('the first cancellation read errors: 500 before any write, so Stripe retries', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run(
    { exceptionReads: [{ error: { code: '57014' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 500);
  assertEquals(body, { ok: false, error: 'occurrence_read_failed' });
  assertEquals(casCount(calls), 0, 'the order stays pending for the retry to transition');
  assert(!seated(calls));
  assertEquals(t.keys, []);
});

Deno.test('a lost CAS refunds nothing and seats nothing: the winning delivery owns the order', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    {
      exceptionReads: [{ data: { event_id: 'event-1' } }],
      cas: { data: null },
      orderAfterSeat: { data: { status: 'paid', stripe_payment_intent_id: 'pi_live' } },
    },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, skipped: 'cas_lost' });
  assertEquals(t.keys, []);
  assert(!seated(calls));
});

Deno.test('an unsettled payment writes nothing at all', async () => {
  const t = recordingTransport();
  const db = scripted({});
  const res = await handleCompleted(
    db.client,
    { ...SESSION, paymentStatus: 'unpaid' },
    STRIPE_EVENT.checkoutCompleted,
    t.deps('sk_test_x'),
  );
  assertEquals(await res.json(), { ok: true, skipped: 'payment_not_settled' });
  assertEquals(db.calls, []);
});

const PAID = { ...ORDER_ROW, status: 'paid', stripe_payment_intent_id: 'pi_live' };
const MOVED = '2026-07-02T19:30:00+00:00';
const seatDates = (calls: Call[]) =>
  calls.filter((c) => c.table === 'event_attendees' && first(c) === 'upsert').map((c) => payload(c).instance_start);

Deno.test('an event moved between paid and seated: the refused seat is tried again on the new date', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run({
    seat: { error: { code: '23514' } },
    orderAfterSeat: { data: { ...PAID, instance_start: MOVED } },
  }, t.deps('sk_test_x'));
  assertEquals(status, 200);
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  assertEquals(seatDates(calls), [ORDER_ROW.instance_start, MOVED]);
  assertEquals(casCount(calls), 1);
  const asked = calls.filter((c) => c.table === 'event_exceptions').map((c) =>
    c.ops.find((op) => op[1] === 'instance_start')![2]
  );
  assertEquals(asked.at(-1), MOVED, 'the new date is checked for a cancellation before it is seated');
});

Deno.test('the date it moved to is off: refunded, not seated', async () => {
  const t = recordingTransport();
  const { body, calls } = await run({
    seat: { error: { code: 'P0001' } },
    orderAfterSeat: { data: { ...PAID, instance_start: MOVED } },
    exceptionReads: [{ data: null }, { data: null }, { data: { event_id: 'event-1' } }],
  }, t.deps('sk_test_x'));
  assertEquals(body, { ok: true, occurrence_cancelled: true, refund: 'initiated', order_id: 'order-1' });
  assertEquals(seatDates(calls), [ORDER_ROW.instance_start]);
});

Deno.test('a seat refused on a date that has not moved is a 500, so Stripe retries', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run({ seat: { error: { code: '57014' } } }, t.deps('sk_test_x'));
  assertEquals(status, 500);
  assertEquals(body, { ok: false, error: 'seat_failed' });
  assertEquals(seatDates(calls).length, 1);
});

Deno.test('an event that keeps moving stops after three attempts, and the retry takes over', async () => {
  const t = recordingTransport();
  let n = 0;
  const refused = { error: { code: 'P0001' } };
  const orderAfterSeat = {
    get data() {
      return { ...PAID, instance_start: `2026-07-0${2 + n++}T18:00:00+00:00` };
    },
  };
  const { status, calls } = await run(
    { seat: refused, laterSeats: [refused, refused, refused], orderAfterSeat },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 500);
  assertEquals(seatDates(calls).length, 3);
});

Deno.test('an order refunded by the time the seat is refused is not seated', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run({
    seat: { error: { code: '23514' } },
    orderAfterSeat: { data: { ...PAID, instance_start: MOVED, status: 'refunded' } },
  }, t.deps('sk_test_x'));
  assertEquals(status, 200);
  assertEquals(body, { ok: true, skipped: 'order_no_longer_paid' });
  assertEquals(seatDates(calls).length, 1);
});

Deno.test('a refund still in flight is a 500: if it fails, the retry must give the seat', async () => {
  const stamped = { ...PAID, refund_initiated_at: '2026-06-30T00:00:00Z' };
  for (
    const script of [
      { seat: { error: { code: '23514' } }, orderAfterSeat: { data: stamped } },
      { orderRead: { data: stamped } },
    ] as Script[]
  ) {
    const t = recordingTransport();
    const { status, body, calls } = await run(script, t.deps('sk_test_x'));
    assertEquals(status, 500);
    assertEquals(body, { ok: false, error: 'refund_in_progress' });
    assertEquals(t.keys, []);
    assert(seatDates(calls).length <= 1);
  }
  const t = recordingTransport();
  const rolledBack = await run({ orderRead: { data: PAID } }, t.deps('sk_test_x'));
  assertEquals(rolledBack.body, { ok: true, seated: true, order_id: 'order-1' });
});

Deno.test('a retry that finds the order paid with no seat gives the seat, on the date the order has now', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { orderRead: { data: { ...PAID, instance_start: MOVED } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  assertEquals(seatDates(calls), [MOVED]);
  assertEquals(casCount(calls), 0, 'the order is not marked paid twice');
});

Deno.test('a retry for a cancelled date refunds instead', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { orderRead: { data: PAID }, exceptionReads: [{ data: { event_id: 'event-1' } }] },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, occurrence_cancelled: true, refund: 'initiated', order_id: 'order-1' });
  assertEquals(t.refunds.map((r) => r.key), [refundIdempotencyKey('order-1', 0)]);
  assert(!seated(calls));
});

Deno.test('a paid order that has its seat is left alone, whatever the runner answered since', async () => {
  for (const status of ['going', 'maybe', 'declined']) {
    const t = recordingTransport();
    const { body, calls } = await run({ orderRead: { data: PAID }, held: { data: { status } } }, t.deps('sk_test_x'));
    assertEquals(body, { ok: true, skipped: 'no_transition' });
    assert(!seated(calls));
  }
});

Deno.test('a failed seat read on a retry is a 500, not a second seat', async () => {
  const t = recordingTransport();
  const { status, calls } = await run(
    { orderRead: { data: PAID }, held: { error: { code: '57014' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 500);
  assert(!seated(calls));
});

Deno.test('a retry never seats an order that is refunded or whose refund bounced', async () => {
  for (const over of [{ status: 'refunded' }, { status: 'refund_failed' }]) {
    const t = recordingTransport();
    const { body, calls } = await run({ orderRead: { data: { ...PAID, ...over } } }, t.deps('sk_test_x'));
    assertEquals(body, { ok: true, skipped: 'no_transition' }, JSON.stringify(over));
    assert(!seated(calls));
    assertEquals(t.keys, []);
  }
});

Deno.test('a partly refunded order with no seat is still owed one', async () => {
  const t = recordingTransport();
  const { body } = await run({ orderRead: { data: { ...PAID, status: 'partially_refunded' } } }, t.deps('sk_test_x'));
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
});

// ── Money that arrives after the order was given up (decisions § 3406) ──────

Deno.test('a payment on a cancelled or failed order marks it paid from there, and seats', async () => {
  for (const status of ['canceled', 'failed']) {
    const t = recordingTransport();
    const { body, calls } = await run({ orderRead: { data: { ...ORDER_ROW, status } } }, t.deps('sk_test_x'));
    assertEquals(body, { ok: true, seated: true, order_id: 'order-1' }, status);
    const cas = calls.find((c) => c.table === 'event_orders' && first(c) === 'update' && 'status' in payload(c));
    assert(cas!.ops.some((op) => op[0] === 'eq' && op[1] === 'status' && op[2] === status));
  }
});

Deno.test('a lost CAS to the expiry of the session is retried, not dropped', async () => {
  const t = recordingTransport();
  const { status, body } = await run(
    { cas: { data: null }, orderAfterSeat: { data: { status: 'canceled', stripe_payment_intent_id: null } } },
    t.deps('sk_test_x'),
  );
  assertEquals(status, 500);
  assertEquals(body, { ok: false, error: 'order_changed' });
});

// ── Two payments ────────────────────────────────────────────────────────────

Deno.test('a second payment on one order goes straight back, under a key of its own', async () => {
  for (
    const script of [
      { orderRead: { data: { ...PAID, stripe_payment_intent_id: 'pi_first' } } },
      { orderRead: { data: { ...PAID, status: 'refunded', stripe_payment_intent_id: 'pi_first' } } },
      { cas: { data: null }, orderAfterSeat: { data: { status: 'paid', stripe_payment_intent_id: 'pi_first' } } },
    ] as Script[]
  ) {
    const t = recordingTransport();
    const { status, body, calls } = await run(script, t.deps('sk_test_x'));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, second_payment: true, refund: 'initiated', record_id: 'order-1' });
    assertEquals(t.refunds, [{
      params: buildRefundParams('pi_live'),
      key: unrecordedPaymentRefundKey('order-1', 'pi_live'),
    }]);
    assert(unrecordedPaymentRefundKey('order-1', 'pi_live') !== refundIdempotencyKey('order-1', 0));
    assert(!seated(calls) && !calls.some(isStampWrite), 'the first payment and its seat are untouched');
  }
});

Deno.test('a second payment that cannot be refunded is a 500, because nothing else knows of it', async () => {
  const second = { orderRead: { data: { ...PAID, stripe_payment_intent_id: 'pi_first' } } };
  const refused = recordingTransport(new StripeRefundError('declined', 'card_declined', 402, true));
  assertEquals((await run(second, refused.deps('sk_test_x'))).status, 500);
  assertEquals((await run(second, recordingTransport().deps(null))).status, 500);
  const again = recordingTransport(new StripeRefundError('already', 'charge_already_refunded', 400, true));
  assertEquals((await run(second, again.deps('sk_test_x'))).body.refund, 'already_refunded');
});

Deno.test('a payment for an order that is gone is refunded, not kept', async () => {
  const gone = { orderRead: { data: null } };
  const t = recordingTransport();
  const { status, body, calls } = await run(gone, t.deps('sk_test_x'));
  assertEquals(status, 200);
  assertEquals(body, { ok: true, unknown_order: true, refund: 'initiated', record_id: 'order-1' });
  assertEquals(t.refunds.map((r) => r.key), [unrecordedPaymentRefundKey('order-1', 'pi_live')]);
  assertEquals(tables(calls), [
    'event_orders:select',
    'unmatched_payments:upsert',
    'unmatched_payments:select',
    'payment_problem_settlements:select',
    'unmatched_payments:update',
  ]);
  assertEquals(payload(calls[1]).state, 'refund_due', 'listed before the refund is tried');
  assertEquals(payload(calls[4]).state, 'refunded');

  const refused = recordingTransport(new StripeRefundError('oops', 'api_error', 500, true));
  assertEquals((await run(gone, refused.deps('sk_test_x'))).status, 500, 'only Stripe remembers it');
  assertEquals((await run(gone, recordingTransport().deps(null))).status, 500);
  const landed = recordingTransport(undefined, true);
  assertEquals((await run(gone, landed.deps('sk_test_x'))).body.refund, 'already_refunded');
  assertEquals(landed.refunds, [], 'a retry after a lost answer sends nothing more');
});

Deno.test('a payment already further along on the list is not refunded again', async () => {
  for (const state of ['refund_failed', 'refunded', 'needs_person']) {
    const t = recordingTransport();
    const script = { orderRead: { data: null }, unmatchedRow: { data: { id: 'u1', state } } };
    assertEquals((await run(script, t.deps('sk_test_x'))).body.refund, 'not_due');
    assertEquals(t.refunds, []);
  }
});

Deno.test('an order deleted between the payment and the seat is refunded, open class or full', async () => {
  const refused = { error: { code: '23503', message: 'fk' } };
  for (
    const script of [
      { seat: refused, orderAfterSeat: { data: null } },
      { capacity: 1, going: 1, mark: { data: null }, orderAfterSeat: { data: null } },
    ] as Script[]
  ) {
    const t = recordingTransport();
    const { status, body, calls } = await run(script, t.deps('sk_test_x'));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, unknown_order: true, refund: 'initiated', record_id: 'order-1' });
    assert(calls.some((c) => c.table === 'unmatched_payments'), 'listed too');
    assertEquals((await run(script, recordingTransport().deps(null))).status, 500, 'and Stripe asks again until it is');
  }
});

Deno.test('a second paid order for a date the buyer already holds is refunded', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { seat: { error: { code: '23514', message: 'event_seat_already_paid' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
  assertEquals(t.refunds.map((r) => r.key), [refundIdempotencyKey('order-1', 0)]);
  assertEquals(seatDates(calls).length, 1, 'no second attempt');
});

// ── A full class ────────────────────────────────────────────────────────────

Deno.test('a class that filled refunds the buyer, marked owed before the refund is sent', async () => {
  for (
    const script of [
      { capacity: 1, going: 1 },
      { seat: { data: { status: 'waitlisted' } } },
      { orderRead: { data: PAID }, held: { data: { status: 'waitlisted' } }, seat: { data: { status: 'waitlisted' } } },
    ] as Script[]
  ) {
    const t = recordingTransport();
    const { status, body, calls } = await run(script, t.deps('sk_test_x'));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
    assertEquals(t.refunds.map((r) => r.key), [refundIdempotencyKey('order-1', 0)]);
    assert(calls.findIndex(isMark) !== -1 && calls.findIndex(isMark) < calls.findIndex(isStampWrite));
  }
});

Deno.test('the demoted row is taken back, by order and only while waitlisted', async () => {
  const { calls } = await run({ seat: { data: { status: 'waitlisted' } } }, recordingTransport().deps('sk_test_x'));
  const removal = calls.find((c) => c.table === 'event_attendees' && first(c) === 'delete');
  assertEquals(removal!.ops.filter((op) => op[0] === 'eq'), [
    ['eq', 'order_id', 'order-1'],
    ['eq', 'status', 'waitlisted'],
  ]);
});

Deno.test('a place that opens between the demotion and its removal is the buyer\'s', async () => {
  const t = recordingTransport();
  const { body } = await run(
    { seat: { data: { status: 'waitlisted' } }, removed: { data: [] }, held: { data: { status: 'going' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
  assertEquals(t.keys, []);
});

Deno.test('a full class whose refund fails is a 200, marked owed for the sweep', async () => {
  for (const key of ['sk_test_x', null]) {
    const t = recordingTransport(new StripeRefundError('declined', 'card_declined', 402, true));
    const { status, body, calls } = await run({ capacity: 1, going: 1 }, t.deps(key));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, oversold: true, refund: 'owed', order_id: 'order-1' });
    assert(calls.some(isMark));
  }
});

Deno.test('an owed mark that does not land is a 500 with no refund sent', async () => {
  const mark = { error: { code: '57014' } };
  for (const script of [{ capacity: 1, going: 1, mark }, { exceptionReads: [{ data: { event_id: 'event-1' } }], mark }]) {
    for (const key of ['sk_test_x', null]) {
      const t = recordingTransport();
      assertEquals((await run(script, t.deps(key))).status, 500);
      assertEquals(t.refunds, []);
    }
  }
});

Deno.test('a retry of an order marked owed refunds it and never tries the seat', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { orderRead: { data: { ...PAID, refund_owed_at: '2026-06-30T00:00:00Z', refund_initiated_at: '2026-06-30T00:00:01Z' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
  assert(!seated(calls));
});

Deno.test('why a payment bought no seat is stored on the order, for the buyer to be told', async () => {
  const cases: Array<[Script, string]> = [
    [{ capacity: 1, going: 1 }, 'full'],
    [{ seat: { data: { status: 'waitlisted' } } }, 'full'],
    [{ seat: { error: { code: '23514', message: 'event_seat_already_paid' } } }, 'already_paid'],
    [{ exceptionReads: [{ data: { event_id: 'event-1' } }] }, 'called_off'],
  ];
  for (const [script, reason] of cases) {
    for (const key of ['sk_test_x', null]) {
      const { calls } = await run(script, recordingTransport().deps(key));
      assertEquals(payload(calls.find(isMark)!).unseated_reason, reason);
    }
  }
});

// ── The place in the queue (decisions § 3422) ───────────────────────────────

Deno.test('a waitlister who pays and loses the seat keeps the place they had', async () => {
  const t = recordingTransport();
  const { body, calls } = await run(
    { before: { data: { status: 'waitlisted' } }, seat: { data: { status: 'waitlisted' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
  const kept = calls.find((c) => c.table === 'event_attendees' && first(c) === 'update')!;
  assertEquals(payload(kept), { order_id: null }, 'the row stays, without the order whose refund deletes its row');
  assertEquals(kept.ops.filter((op) => op[0] === 'eq'), [
    ['eq', 'order_id', 'order-1'],
    ['eq', 'status', 'waitlisted'],
  ]);
  assert(!calls.some((c) => c.table === 'event_attendees' && first(c) === 'delete'));
  assert(calls.indexOf(kept) < calls.findIndex(isMark));
});

Deno.test('a failed read of the waitlist place is a 500 before the seat is touched', async () => {
  const { status, calls } = await run({ before: { error: { code: '57014' } } }, recordingTransport().deps('sk_test_x'));
  assertEquals(status, 500);
  assert(!seated(calls));
});

// ── A buyer who already has a place (decisions § 3470) ──────────────────────

const HOLDER = { before: { data: { status: 'going' } } };
const FULL_DATE = { capacity: 2, going: 2 };
const OVER_FULL_DATE = { capacity: 2, going: 5 };

Deno.test('a buyer who holds a place keeps it and the payment stands, on a full date or an over-full one', async () => {
  for (const date of [FULL_DATE, OVER_FULL_DATE]) {
    const t = recordingTransport();
    const { status, body, calls } = await run({ ...HOLDER, ...date }, t.deps('sk_test_x'));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, seated: true, order_id: 'order-1' });
    const seat = calls.find((c) => c.table === 'event_attendees' && first(c) === 'upsert')!;
    assertEquals(payload(seat).order_id, 'order-1', 'the free place is now the paid one');
    assert(!calls.some(isMark));
    assertEquals(t.keys, []);
  }
});

Deno.test('the place is the one the buyer has on the date being seated', async () => {
  const moved = '2026-07-02T19:30:00+00:00';
  const { calls } = await run(
    { ...HOLDER, ...FULL_DATE, cas: { data: { ...ORDER_ROW, status: 'paid', instance_start: moved } } },
    recordingTransport().deps('sk_test_x'),
  );
  const own = calls.find((c) => c.table === 'event_attendees' && first(c) === 'select')!;
  assertEquals(own.ops.filter((op) => op[0] === 'eq'), [
    ['eq', 'event_id', 'event-1'],
    ['eq', 'instance_start', moved],
    ['eq', 'user_id', 'buyer-1'],
  ]);
});

Deno.test('a waitlisted buyer, or one who gave the place up, is refunded on a full date', async () => {
  for (const before of [{ data: { status: 'waitlisted' } }, { data: { status: 'declined' } }, { data: null }]) {
    const t = recordingTransport();
    const { status, body, calls } = await run({ before, ...FULL_DATE }, t.deps('sk_test_x'));
    assertEquals(status, 200);
    assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
    assertEquals(t.refunds.length, 1);
    assert(!seated(calls));
  }
});

Deno.test('a place released before the seat is written is not one: the database decides, and the money goes back', async () => {
  const t = recordingTransport();
  const { body } = await run(
    { ...HOLDER, ...FULL_DATE, seat: { data: { status: 'waitlisted' } } },
    t.deps('sk_test_x'),
  );
  assertEquals(body, { ok: true, oversold: true, refund: 'initiated', order_id: 'order-1' });
});

Deno.test('a failed read of the buyer\'s own row on a full date neither seats nor refunds', async () => {
  const t = recordingTransport();
  const { status, body, calls } = await run({ before: { error: { code: '57014' } }, ...FULL_DATE }, t.deps('sk_test_x'));
  assertEquals(status, 500, 'so Stripe asks again');
  assertEquals(body, { ok: false, error: 'seat_failed' });
  assert(!seated(calls));
  assert(!calls.some(isMark));
  assertEquals(t.keys, []);
});

Deno.test('the webhook delivered twice for a holder on an over-full date seats once and refunds nothing', async () => {
  const t = recordingTransport();
  const order: Record<string, unknown> = { ...ORDER_ROW };
  const row: Record<string, unknown> = { status: 'going', order_id: null };
  let seats = 0;
  const db = fakeDb((call) => {
    if (call.table === 'event_orders') {
      if (first(call) === 'update') Object.assign(order, payload(call));
      return { data: { ...order } };
    }
    if (call.table === 'events') return { data: { capacity: 2 } };
    if (call.table === 'event_exceptions') return { data: null };
    if (first(call) === 'upsert') {
      seats++;
      Object.assign(row, payload(call));
    }
    if (call.ops.some((op) => op[0] === 'neq')) return { count: 5 };
    const forOrder = call.ops.find((op) => op[0] === 'eq' && op[1] === 'order_id');
    return { data: forOrder && row.order_id !== forOrder[2] ? null : { ...row } };
  });
  const deliver = async () =>
    await (await handleCompleted(db.client, SESSION, STRIPE_EVENT.checkoutCompleted, t.deps('sk_test_x'))).json();
  assertEquals(await deliver(), { ok: true, seated: true, order_id: 'order-1' });
  assertEquals(await deliver(), { ok: true, skipped: 'no_transition' });
  assertEquals(seats, 1);
  assertEquals([row.status, row.order_id, order.status], ['going', 'order-1', 'paid']);
  assertEquals(t.keys, []);
});

// ── Whose payment it is (decisions § 3422) ──────────────────────────────────

const from = (env: string | undefined): CheckoutSession => ({ ...SESSION, metadata: { ...SESSION.metadata, env } });

Deno.test('a payment another deployment took is never touched, even when this database holds its order', async () => {
  for (const orderRead of [{ data: null }, { data: ORDER_ROW }, { data: { ...PAID, stripe_payment_intent_id: 'pi_first' } }]) {
    const t = recordingTransport();
    const db = scripted({ orderRead });
    const res = await handleCompleted(db.client, from('other.supabase.co'), STRIPE_EVENT.checkoutCompleted, t.deps('sk_test_x'));
    assertEquals([res.status, await res.json()], [200, { ok: true, skipped: 'other_environment' }]);
    assertEquals([db.calls, t.keys], [[], []]);
  }
});

Deno.test('a payment nothing marks is listed for a person and never refunded by itself', async () => {
  for (const orderRead of [{ data: null }, { data: { ...PAID, stripe_payment_intent_id: 'pi_first' } }]) {
    const t = recordingTransport();
    const db = scripted({ orderRead });
    const res = await handleCompleted(db.client, from(undefined), STRIPE_EVENT.checkoutCompleted, t.deps('sk_test_x'));
    assertEquals(res.status, 200);
    assertEquals((await res.json()).refund, 'needs_person');
    assertEquals(t.keys, []);
    const row = payload(db.calls.find((c) => c.table === 'unmatched_payments')!);
    assertEquals(
      [row.state, row.stripe_payment_intent_id, row.amount_cents, row.currency],
      ['needs_person', 'pi_live', 2200, 'usd'],
    );
  }
});

Deno.test('a local stack never refunds an order it does not know: every local stack has the same mark', async () => {
  const t = recordingTransport();
  const db = scripted({ orderRead: { data: null } });
  const deps = { ...t.deps('sk_test_x'), environments: ['local'] };
  const res = await handleCompleted(db.client, from('local'), STRIPE_EVENT.checkoutCompleted, deps);
  assertEquals((await res.json()).refund, 'needs_person');
  assertEquals(t.keys, []);
});

Deno.test('an unmarked payment for an order we hold still buys its seat', async () => {
  const db = scripted({});
  const res = await handleCompleted(db.client, from(undefined), STRIPE_EVENT.checkoutCompleted, recordingTransport().deps('sk_test_x'));
  assertEquals((await res.json()).seated, true);
});

Deno.test('a payment that cannot be listed is a 500 with nothing refunded', async () => {
  const t = recordingTransport();
  const { status } = await run({ orderRead: { data: null }, unmatched: { error: { code: '57014' } } }, t.deps('sk_test_x'));
  assertEquals([status, t.keys], [500, []]);
});
