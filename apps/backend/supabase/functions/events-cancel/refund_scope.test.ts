/// Every branch of `scope: 'refund'` (decisions § 3467), driven against a fake
/// client that holds rows and records every write.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read
/// supabase/functions/events-cancel/refund_scope.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { refundIdempotencyKey, unrecordedPaymentRefundKey } from './lib.ts';
import { refundDate } from './refund_scope.ts';
import { StripeRefundError, type StripeRefunds } from './refund.ts';

type Row = Record<string, unknown>;
type State = 'called_off' | 'dropped' | 'on' | 'error' | 'something new';
const EVENT = 'e1';
const DATE = '2031-03-15T10:00:00.000Z';

const order = (id: string, over: Row = {}): Row => ({
  id,
  event_id: EVENT,
  instance_start: DATE,
  status: 'paid',
  stripe_checkout_session_id: `cs_${id}`,
  stripe_payment_intent_id: `pi_${id}`,
  date_dropped_at: null,
  refund_owed_at: null,
  refund_initiated_at: null,
  refund_attempt: 0,
  ...over,
});
const dropped = (id: string, over: Row = {}) => order(id, { date_dropped_at: '2031-01-01T00:00:00Z', ...over });

/// What an erased buyer's order leaves.
const kept = (id: string, over: Row = {}): Row => ({
  id,
  event_id: EVENT,
  instance_start: DATE,
  state: 'refund_due',
  state_changed_at: '2031-01-01T00:00:00Z',
  stripe_payment_intent_id: `pi_${id}`,
  ...over,
});

interface World {
  retained?: Row[];
  retainedFail?: boolean;
  settled?: string[];
  /// What `event_date_kept_payments` answers.
  kept?: string[] | 'error';
  /// What each read of the date answers; the last one stands.
  states: State[];
  orders: Row[];
  allowed?: boolean | 'error';
  event?: 'gone' | 'error';
  stripe?: boolean;
  ordersFail?: boolean;
  refuseRefund?: string[];
}

async function press(world: World) {
  const writes: string[] = [];
  const refunded: string[] = [];
  const keys: string[] = [];
  const released: Array<string | null> = [];
  let reads = 0;
  const asCaller = (table: string) => {
    assertEquals(table, 'events');
    const b: Row = {
      select: () => b,
      eq: () => b,
      maybeSingle: () => Promise.resolve(world.event === 'error' ? { data: null, error: { code: '57014' } } : { data: world.event ? null : { id: EVENT }, error: null }),
    };
    return b;
  };
  const from = (table: string) => {
    if (table === 'payment_problem_settlements') {
      const b: Row = { select: () => b, eq: () => b, neq: () => Promise.resolve({ data: (world.settled ?? []).map((reason) => ({ reason })), error: null }) };
      return b;
    }
    let set: Row | null = null;
    const where: Array<(r: Row) => boolean> = [];
    const run = () => {
      if (table !== 'event_orders' && table !== 'unmatched_payments') throw new Error(`the refund scope touched ${table}`);
      if (table === 'unmatched_payments' && world.retainedFail) return null;
      const hit = (table === 'event_orders' ? world.orders : world.retained ?? []).filter((r) => where.every((w) => w(r)));
      if (set) {
        writes.push(...Object.keys(set));
        for (const r of hit) Object.assign(r, set);
      }
      return hit.map((r) => ({ ...r }));
    };
    const b: Row = {
      select: () => b,
      update: (v: Row) => (set = v, b),
      insert: () => {
        throw new Error(`the refund scope wrote ${table}`);
      },
      upsert: () => {
        throw new Error(`the refund scope wrote ${table}`);
      },
      eq: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
      is: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
      in: (c: string, v: unknown[]) => (where.push((r) => v.includes(r[c])), b),
      order: () => world.ordersFail ? Promise.resolve({ data: null, error: { code: '57014' } }) : b,
      maybeSingle: () => Promise.resolve({ data: run()?.[0] ?? null, error: null }),
      then: (ok: (v: unknown) => unknown) => {
        const data = run();
        return Promise.resolve({ data, error: data ? null : { code: '57014' } }).then(ok);
      },
    };
    return b;
  };
  const rpc = (name: string, args: Row) => {
    if (name === 'can_cancel_event_occurrence') {
      assertEquals(args, { p_event_id: EVENT });
      return Promise.resolve(world.allowed === 'error' ? { data: null, error: { code: '57014' } } : { data: world.allowed ?? true, error: null });
    }
    if (name === 'event_date_kept_payments') {
      assertEquals(args, { p_event_id: EVENT, p_instance_start: DATE });
      return Promise.resolve(world.kept === 'error' ? { data: null, error: { code: '57014' } } : { data: world.kept ?? [], error: null });
    }
    assertEquals([name, args], ['event_date_refund_state', { p_event_id: EVENT, p_instance_start: DATE }]);
    const state = world.states[Math.min(reads++, world.states.length - 1)];
    return Promise.resolve(state === 'error' ? { data: null, error: { code: '57014' } } : { data: state, error: null });
  };
  const refunds: StripeRefunds = {
    isRefunded: (pi) => Promise.resolve(refunded.includes(pi)),
    create: (params, key) => {
      keys.push(key);
      if (world.refuseRefund?.includes(params.payment_intent)) {
        return Promise.reject(new StripeRefundError('refused', null, 402, true));
      }
      refunded.push(params.payment_intent);
      return Promise.resolve({});
    },
  };
  const again = async () => {
    const quiet = console.error;
    console.error = () => {};
    try {
      const res = await refundDate({
        userClient: { rpc, from: asCaller } as unknown as DbClient,
        service: { rpc, from } as unknown as DbClient,
        eventId: EVENT,
        instanceStart: DATE,
        stripe: world.stripe === false ? null : { refunds, release: (id) => (released.push(id), Promise.resolve()) },
      });
      return { status: res.status, body: await res.json() };
    } finally {
      console.error = quiet;
    }
  };
  return { ...await again(), again, writes, refunded, keys, released };
}

const summary = (over: Row = {}) => ({
  outcome: 'complete', initiated: 0, already_refunded: 0, returned_by_hand: 0, released: 0, failed: 0, failed_order_ids: [], ...over,
});

Deno.test('a called-off date: every payment refunded, an open checkout released, in the shape a cancel answers', async () => {
  const r = await press({
    states: ['called_off'],
    orders: [order('a'), order('b', { status: 'partially_refunded' }), order('c', { status: 'pending' }), order('d', { status: 'refunded' }), order('e', { status: 'refund_failed' })],
  });
  assertEquals([r.status, r.body], [200, { ok: true, action: 'date_refunded', refunds: summary({ initiated: 2, released: 1 }) }]);
  assertEquals([r.refunded, r.released], [['pi_a', 'pi_b'], ['cs_c']]);
  assertEquals(r.keys, [refundIdempotencyKey('a', 0), refundIdempotencyKey('b', 0)], 'the key every other refund of the order uses');
});

Deno.test('a date that is still on answers 409 and refunds nothing, with or without Stripe', async () => {
  for (const stripe of [true, false]) {
    const r = await press({ states: ['on'], orders: [order('a')], stripe });
    assertEquals([r.status, r.body], [409, { error: 'date_still_on' }]);
    assertEquals([r.refunded, r.released, r.writes], [[], [], []]);
  }
});

Deno.test('a dropped date: what was paid for it, and nothing the database did not mark', async () => {
  const r = await press({ states: ['dropped'], orders: [dropped('a'), order('open', { status: 'pending' }), order('held')] });
  assertEquals([r.status, r.body.refunds], [200, summary({ initiated: 1 })]);
  assertEquals([r.refunded, r.released], [['pi_a'], []]);
});

Deno.test('a date with nothing left to refund is done, not refused, and needs no Stripe', async () => {
  for (const states of [['called_off'], ['dropped']] as State[][]) {
    const r = await press({ states, orders: [dropped('a', { status: 'refunded' })], stripe: false });
    assertEquals([r.status, r.body.refunds], [200, summary()]);
  }
});

Deno.test('money owed with Stripe unset answers 503 and marks nothing', async () => {
  for (const [state, o] of [['called_off', order('a')], ['dropped', dropped('a')]] as Array<[State, Row]>) {
    const r = await press({ states: [state], orders: [o], stripe: false });
    assertEquals([r.status, r.body, r.writes], [503, { error: 'stripe_not_configured' }, []]);
  }
});

Deno.test('only an organiser of the club, and a failed check is not a yes', async () => {
  for (const [allowed, status, error] of [[false, 403, 'not_event_organiser'], ['error', 500, 'refund_failed']] as const) {
    const r = await press({ states: ['called_off'], orders: [order('a')], allowed });
    assertEquals([r.status, r.body, r.refunded, r.writes], [status, { error }, [], []]);
  }
});

Deno.test('an event that is gone is said to be gone, not that the caller is no organiser', async () => {
  for (const [event, status, error] of [['gone', 404, 'event_not_found'], ['error', 500, 'refund_failed']] as const) {
    const r = await press({ states: ['called_off'], orders: [order('a')], allowed: false, event });
    assertEquals([r.status, r.body, r.refunded, r.writes], [status, { error }, [], []]);
  }
});

Deno.test('a state that cannot be read, or is not one we know, refuses', async () => {
  for (const state of ['error', 'something new'] as State[]) {
    for (const states of [[state], ['called_off', state]] as State[][]) {
      const r = await press({ states, orders: [order('a')] });
      assertEquals([r.status, r.body, r.refunded, r.writes], [500, { error: 'refund_failed' }, [], []], states.join());
    }
  }
  const r = await press({ states: ['called_off'], orders: [order('a')], ordersFail: true });
  assertEquals([r.status, r.body, r.refunded], [500, { error: 'refund_failed' }, []]);
});

Deno.test('a date put back after the first look refunds nothing', async () => {
  const r = await press({ states: ['called_off', 'on'], orders: [order('a')] });
  assertEquals([r.status, r.body, r.refunded, r.writes], [409, { error: 'date_still_on' }, [], []]);
});

Deno.test('a date put back half way stops there and names who was not refunded', async () => {
  for (const state of ['on', 'error'] as State[]) {
    const r = await press({ states: ['called_off', 'called_off', state], orders: [order('a'), order('b'), order('c')] });
    assertEquals(r.status, 200);
    assertEquals(r.body.refunds, summary({ outcome: 'incomplete', initiated: 1, failed: 2, failed_order_ids: ['b', 'c'], ...(state === 'on' ? { date_back_on: true } : {}) }));
    assertEquals(r.refunded, ['pi_a']);
  }
});

Deno.test('one refused refund is reported and the rest go on; a second press repeats nothing', async () => {
  const r = await press({ states: ['dropped'], orders: [dropped('a'), dropped('b')], refuseRefund: ['pi_a'] });
  assertEquals(r.body.refunds, summary({ outcome: 'incomplete', initiated: 1, failed: 1, failed_order_ids: ['a'] }));
  const second = await r.again();
  assertEquals(second.body.refunds, summary({ outcome: 'incomplete', already_refunded: 1, failed: 1, failed_order_ids: ['a'] }));
  assertEquals(r.refunded, ['pi_b']);
});

Deno.test('an erased buyer is refunded too, once, under the sweep\'s key, and counted without a name', async () => {
  const r = await press({ states: ['called_off'], orders: [order('a')], retained: [kept('k'), kept('m', { state: 'refunded' })] });
  assertEquals(r.body.refunds, summary({ initiated: 3 }));
  assertEquals(r.refunded, ['pi_a', 'pi_k', 'pi_m']);
  assertEquals(r.keys.slice(1), [unrecordedPaymentRefundKey('k', 'pi_k'), unrecordedPaymentRefundKey('m', 'pi_m')]);
  await r.again();
  assertEquals(r.keys.length, 3, 'a second press asks Stripe for nothing');
});

Deno.test('a refused refund of an erased buyer is a count, never an id, and stays owed', async () => {
  const retained = [kept('k', { state: 'needs_person' })];
  const r = await press({ states: ['called_off'], orders: [], retained, refuseRefund: ['pi_k'] });
  assertEquals(r.body.refunds, summary({ outcome: 'incomplete', failed: 1 }));
  assert(!JSON.stringify(r.body).includes('"k"'));
  assertEquals(retained[0].state, 'refund_due');
});

Deno.test('a dropped date refunds what the database marked for an erased buyer, not one that stands', async () => {
  const r = await press({ states: ['dropped'], orders: [], retained: [kept('k', { state: 'needs_person' }), kept('held', { state: 'refunded' })] });
  assertEquals([r.body.refunds, r.refunded], [summary({ initiated: 1 }), ['pi_k']]);
});

Deno.test('a second payment names its date for the list only, so no refund of the date reaches it', async () => {
  for (const state of ['called_off', 'dropped'] as const) {
    const second = kept('s', { event_id: null, instance_start: null, paid_event_id: EVENT, paid_instance_start: DATE, reason: 'second_payment' });
    const r = await press({ states: [state], orders: [dropped('a')], retained: [second] });
    assertEquals(r.refunded, ['pi_a'], state);
    assertEquals(second.state, 'refund_due', 'the sweep has it');
  }
});

Deno.test('a payment its buyer kept is left alone on a dropped date, and refunded once the date is called off', async () => {
  const world = (state: State): World => ({
    states: [state],
    orders: [dropped('a'), dropped('b')],
    retained: [kept('k', { state: 'needs_person' }), kept('m', { state: 'needs_person' })],
    settled: ['date_dropped'],
    kept: ['b', 'k'],
  });
  const off = await press(world('dropped'));
  assertEquals([off.body.refunds, off.refunded], [summary({ initiated: 2 }), ['pi_a', 'pi_m']]);
  assertEquals((await press(world('called_off'))).refunded, ['pi_a', 'pi_b', 'pi_k', 'pi_m']);
});

Deno.test('not knowing which payments were kept refunds none of them', async () => {
  const r = await press({ states: ['dropped'], orders: [dropped('a')], kept: 'error' });
  assertEquals([r.status, r.body, r.refunded, r.writes], [500, { error: 'refund_failed' }, [], []]);
});

Deno.test('an erased buyer paid back by hand is not paid twice, and one who took another date is', async () => {
  for (const [settled, refunded] of [[['date_dropped', 'refund_returned'], []], [['date_dropped'], ['pi_k']], [['paid_without_seat'], ['pi_k']]] as const) {
    const r = await press({ states: ['called_off'], orders: [], retained: [kept('k', { state: 'needs_person' })], settled: [...settled] });
    assertEquals([r.status, r.refunded], [200, [...refunded]], settled.join());
    assertEquals(r.body.refunds, summary(refunded.length ? { initiated: 1 } : { returned_by_hand: 1 }), settled.join());
  }
});

Deno.test('a payment returned by hand is counted apart from the refunds under way', async () => {
  const r = await press({ states: ['called_off'], orders: [order('a')], settled: ['refund_returned'] });
  assertEquals([r.body.refunds, r.refunded], [summary({ returned_by_hand: 1 }), []]);
  // One Stripe says is refunded already is on its way, as before.
  const sent = await press({ states: ['called_off'], orders: [order('a')] });
  assertEquals((await sent.again()).body.refunds, summary({ already_refunded: 1 }));
});

Deno.test('erased buyers owed with Stripe unset, or unreadable, refuse before anything is sent', async () => {
  const unset = await press({ states: ['called_off'], orders: [], retained: [kept('k')], stripe: false });
  assertEquals([unset.status, unset.body, unset.writes], [503, { error: 'stripe_not_configured' }, []]);
  const unread = await press({ states: ['called_off'], orders: [order('a')], retainedFail: true });
  assertEquals([unread.status, unread.body, unread.refunded], [500, { error: 'refund_failed' }, []]);
});

Deno.test('a date put back half way leaves an erased buyer counted and unnamed', async () => {
  const r = await press({ states: ['called_off', 'called_off', 'on'], orders: [order('a')], retained: [kept('k')] });
  assertEquals(r.body.refunds, summary({ outcome: 'incomplete', initiated: 1, failed: 1, date_back_on: true }));
});
