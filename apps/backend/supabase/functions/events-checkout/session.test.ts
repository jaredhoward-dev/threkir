/// Every way a click can meet a session that already exists, against an
/// in-memory order table and an in-memory Stripe (decisions § 3406). The rule
/// under test in all of them: never two sessions that can be paid, and never a
/// URL for a date the buyer has already paid for.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/events-checkout/session.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import type { PendingOrderRow } from './lib.ts';
import {
  type CheckoutRequest,
  type CheckoutSessions,
  closeSession,
  gateAlreadyPaid,
  gateShownTerms,
  openCheckout,
} from './session.ts';

const D1 = '2026-07-01T18:00:00+00:00';
const D2 = '2026-07-02T18:00:00+00:00';

type Row = Record<string, unknown>;

interface World {
  orders: Row[];
  stripe: Map<string, { status: string; url: string; instance: string }>;
  created: number;
  /// Runs after the new session exists and before the order is written.
  afterCreate?: () => void;
  insertError?: string;
  updateError?: string;
  stripeDown?: 'expire' | 'all';
}

function world(over: Partial<World> = {}): World {
  return { orders: [], stripe: new Map(), created: 0, ...over };
}

function db(w: World): DbClient {
  const client = {
    from() {
      let verb = 'select';
      let set: Row = {};
      const filters: Array<(r: Row) => boolean> = [];
      const settle = () => {
        if (verb === 'insert') {
          if (w.insertError) return { data: null, error: { code: w.insertError } };
          w.orders.push({ ...set });
          return { data: null, error: null };
        }
        const hit = w.orders.filter((r) => filters.every((f) => f(r)));
        if (verb === 'update') {
          if (w.updateError) return { data: null, error: { code: w.updateError } };
          hit.forEach((r) => Object.assign(r, set));
        }
        return { data: hit, error: null };
      };
      const b: Record<string, unknown> = {
        select: () => b,
        limit: () => b,
        insert: (v: Row) => (verb = 'insert', set = v, b),
        update: (v: Row) => (verb = 'update', set = v, b),
        eq: (c: string, v: unknown) => (filters.push((r) => r[c] === v), b),
        is: (c: string, v: unknown) => (filters.push((r) => (r[c] ?? null) === v), b),
        in: (c: string, v: unknown[]) => (filters.push((r) => v.includes(r[c])), b),
        maybeSingle: () => {
          const r = settle();
          return Promise.resolve({ data: r.data?.[0] ?? null, error: r.error });
        },
        then: (ok: (v: unknown) => unknown) => Promise.resolve(settle()).then(ok),
      };
      return b;
    },
  };
  return client as unknown as DbClient;
}

const sessions = (w: World): CheckoutSessions => ({
  expire: (id) => {
    const s = w.stripe.get(id);
    if (w.stripeDown || s?.status !== 'open') return Promise.reject(new Error('cannot expire'));
    s.status = 'expired';
    return Promise.resolve({});
  },
  retrieve: (id) => {
    const s = w.stripe.get(id);
    if (w.stripeDown === 'all' || !s) return Promise.reject(new Error('no answer'));
    return Promise.resolve({ status: s.status, url: s.url, metadata: { instance_start: s.instance } });
  },
});

const held = (over: Partial<PendingOrderRow> = {}): PendingOrderRow => ({
  id: 'o1',
  created_at: '2026-06-01T10:00:00Z',
  reserved_until: '2026-06-01T10:15:00Z',
  stripe_checkout_session_id: 'cs_old',
  amount_cents: 2000,
  currency: 'usd',
  platform_fee_cents: 50,
  refund_policy: 'full_until_24h',
  ...over,
});

function request(w: World, over: Partial<CheckoutRequest> = {}): CheckoutRequest {
  return {
    orderId: 'o1',
    held: null,
    supersedeSessionId: null,
    instanceStart: D1,
    terms: { amount_cents: 2000, currency: 'usd', platform_fee_cents: 50, refund_policy: 'full_until_24h' },
    newOrder: { event_id: 'e1', buyer_user_id: 'b1', host_user_id: 'h1', status: 'pending' },
    create: () => {
      const id = `cs_new${++w.created}`;
      w.stripe.set(id, { status: 'open', url: `url:${id}`, instance: over.instanceStart ?? D1 });
      w.afterCreate?.();
      return Promise.resolve({ id, url: `url:${id}` });
    },
    ...over,
  };
}

/// A world holding one live order and its session.
function holding(status = 'open', over: Partial<PendingOrderRow> = {}) {
  const order = held(over);
  const w = world({ orders: [{ ...order, status: 'pending' }] });
  w.stripe.set('cs_old', { status, url: 'url:cs_old', instance: D1 });
  return { w, order };
}

const go = (w: World, req: CheckoutRequest) => openCheckout(db(w), sessions(w), req);
const payable = (w: World) => [...w.stripe].filter(([, s]) => s.status === 'open').map(([id]) => id);

Deno.test('a first click opens one session and records its order', async () => {
  const w = world();
  assertEquals(await go(w, request(w)), { url: 'url:cs_new1' });
  assertEquals(w.orders.map((o) => [o.id, o.stripe_checkout_session_id, o.instance_start, o.amount_cents]), [
    ['o1', 'cs_new1', D1, 2000],
  ]);
});

Deno.test('a second click is given the open session, however long after the first', async () => {
  const { w, order } = holding();
  assertEquals(await go(w, request(w, { held: order })), { url: 'url:cs_old' });
  assertEquals(w.created, 0, 'nothing is created, so no minimum expiry can refuse it');
});

Deno.test('a second click after paying opens nothing', async () => {
  const { w, order } = holding('complete');
  assertEquals(await go(w, request(w, { held: order })), { status: 409, error: 'payment_processing' });
  assertEquals(w.created, 0);
});

Deno.test('an event moved since the first click gets a new session, and the old one is closed', async () => {
  const { w, order } = holding();
  assertEquals(await go(w, request(w, { held: order, instanceStart: D2 })), { url: 'url:cs_new1' });
  assertEquals(payable(w), ['cs_new1']);
  assertEquals(w.orders[0].stripe_checkout_session_id, 'cs_new1');
});

Deno.test('an event moved away and back does not hand out the session it closed', async () => {
  const { w, order } = holding();
  await go(w, request(w, { held: order, instanceStart: D2 }));
  const now = { ...order, stripe_checkout_session_id: 'cs_new1' };
  assertEquals(await go(w, request(w, { held: now, instanceStart: D1 })), { url: 'url:cs_new2' });
  assertEquals(payable(w), ['cs_new2']);
});

Deno.test('a new price is a new session, and the order says what will be charged', async () => {
  const { w, order } = holding();
  const terms = { amount_cents: 3000, currency: 'usd', platform_fee_cents: 75, refund_policy: 'full_until_24h' };
  assertEquals(await go(w, request(w, { held: order, terms })), { url: 'url:cs_new1' });
  assertEquals(payable(w), ['cs_new1']);
  assertEquals([w.orders[0].amount_cents, w.orders[0].platform_fee_cents], [3000, 75]);
});

Deno.test('an order keeps the refund policy it was sold under (decisions § 3504)', async () => {
  const w = world();
  await go(w, request(w));
  assertEquals(w.orders[0].refund_policy, 'full_until_24h');
});

Deno.test('a new refund policy is a new session, and the order carries what the buyer now sees', async () => {
  for (const was of ['full_until_start', null]) {
    const { w, order } = holding('open', { refund_policy: was });
    assertEquals(await go(w, request(w, { held: order })), { url: 'url:cs_new1' });
    assertEquals(payable(w), ['cs_new1']);
    assertEquals(w.orders[0].refund_policy, 'full_until_24h');
  }
});

Deno.test('an old session paid first keeps the policy it was opened under', async () => {
  const { w, order } = holding('open', { refund_policy: 'full_until_start' });
  w.afterCreate = () => (w.stripe.get('cs_old')!.status = 'complete');
  assertEquals(await go(w, request(w, { held: order })), { status: 409, error: 'payment_processing' });
  assertEquals([w.orders[0].stripe_checkout_session_id, w.orders[0].refund_policy], ['cs_old', 'full_until_start']);
});

Deno.test('a session that ran out inside the hold is replaced', async () => {
  const { w, order } = holding('expired');
  assertEquals(await go(w, request(w, { held: order })), { url: 'url:cs_new1' });
  assertEquals(payable(w), ['cs_new1']);
});

Deno.test('the old session paid while the new one opens: no URL, and the order describes what was paid', async () => {
  const { w, order } = holding();
  w.afterCreate = () => (w.stripe.get('cs_old')!.status = 'complete');
  const terms = { amount_cents: 3000, currency: 'usd', platform_fee_cents: 75, refund_policy: 'full_until_24h' };
  assertEquals(await go(w, request(w, { held: order, terms, instanceStart: D2 })), {
    status: 409,
    error: 'payment_processing',
  });
  assertEquals(payable(w), [], 'the new session is closed too');
  assertEquals([w.orders[0].stripe_checkout_session_id, w.orders[0].amount_cents], ['cs_old', 2000]);
});

Deno.test('Stripe not answering hands out nothing and leaves the hold as it was', async () => {
  const down = holding();
  down.w.stripeDown = 'all';
  assertEquals(await go(down.w, request(down.w, { held: down.order })), { status: 502, error: 'stripe_checkout_failed' });
  assertEquals(down.w.created, 0);

  const half = holding();
  half.w.stripeDown = 'expire';
  assertEquals(await go(half.w, request(half.w, { held: half.order, instanceStart: D2 })), {
    status: 502,
    error: 'stripe_checkout_failed',
  });
  assertEquals(half.w.orders[0].stripe_checkout_session_id, 'cs_old');
});

Deno.test('an order paid or replaced by another click while the new session opens is left alone', async () => {
  for (const change of [{ status: 'paid' }, { stripe_checkout_session_id: 'cs_other' }]) {
    const { w, order } = holding();
    w.afterCreate = () => Object.assign(w.orders[0], change);
    assertEquals(await go(w, request(w, { held: order, instanceStart: D2 })), { status: 409, error: 'checkout_changed' });
    assertEquals(w.stripe.get('cs_new1')!.status, 'expired');
    assertEquals(w.stripe.get('cs_old')!.status, 'open', 'the other click owns it');
  }
});

Deno.test('two clicks in one second are the same session, and neither closes the other\'s', async () => {
  const { w, order } = holding();
  w.afterCreate = () => (w.orders[0].stripe_checkout_session_id = 'cs_new1');
  assertEquals(await go(w, request(w, { held: order, instanceStart: D2 })), { url: 'url:cs_new1' });
  assertEquals(w.stripe.get('cs_new1')!.status, 'open');
});

Deno.test('a failed store closes the session it could not record', async () => {
  const { w, order } = holding();
  w.updateError = '57014';
  assertEquals(await go(w, request(w, { held: order, instanceStart: D2 })), { status: 500, error: 'checkout_failed' });
  assertEquals(payable(w), ['cs_old']);
});

Deno.test('a lapsed hold is replaced only once its session is closed', async () => {
  const cases = [
    { status: 'open', down: undefined, want: { url: 'url:cs_new1' }, open: ['cs_new1'] },
    { status: 'expired', down: undefined, want: { url: 'url:cs_new1' }, open: ['cs_new1'] },
    { status: 'complete', down: undefined, want: { status: 409, error: 'payment_processing' }, open: [] },
    { status: 'open', down: 'all' as const, want: { status: 502, error: 'stripe_checkout_failed' }, open: ['cs_old'] },
  ];
  for (const c of cases) {
    const w = world({ stripeDown: c.down });
    w.stripe.set('cs_old', { status: c.status, url: 'url:cs_old', instance: D1 });
    assertEquals(await go(w, request(w, { orderId: 'o2', supersedeSessionId: 'cs_old' })), c.want as never);
    assertEquals(payable(w), c.open);
  }
});

Deno.test('an order the database refuses closes its session and says why', async () => {
  const answers: Record<string, unknown> = {
    '23505': { status: 409, error: 'checkout_changed' },
    '23514': { status: 404, error: 'instance_not_found' },
    '42501': { status: 404, error: 'event_not_found' },
    '57014': { status: 500, error: 'checkout_failed' },
  };
  for (const [code, want] of Object.entries(answers)) {
    const w = world({ insertError: code });
    assertEquals(await go(w, request(w)), want as never, code);
    assertEquals(payable(w), []);
  }
});

Deno.test('a create Stripe refuses writes no order', async () => {
  const w = world();
  const req = request(w, { create: () => Promise.reject(new Error('down')) });
  assertEquals(await go(w, req), { status: 502, error: 'stripe_checkout_failed' });
  assertEquals(w.orders, []);
});

Deno.test('gateAlreadyPaid — money held for this date refuses, money going back does not', async () => {
  const row = { id: 'o1', event_id: 'e1', instance_start: D1, buyer_user_id: 'b1', status: 'paid' };
  const ask = (orders: Row[]) => gateAlreadyPaid(db(world({ orders })), 'e1', D1, 'b1');
  for (const status of ['paid', 'partially_refunded']) {
    assertEquals(await ask([{ ...row, status }]), { status: 409, error: 'already_registered' });
  }
  for (
    const over of [
      { status: 'refunded' },
      { status: 'pending' },
      { refund_initiated_at: 'x' },
      { refund_owed_at: 'x' },
      { instance_start: D2 },
      { buyer_user_id: 'b2' },
    ]
  ) {
    assertEquals(await ask([{ ...row, ...over }]), null, JSON.stringify(over));
  }
});

Deno.test('gateShownTerms — a page showing other terms is refused, a client that sends none is not', () => {
  const now = { price_cents: 2000, currency: 'usd', refund_policy: 'full_until_24h' };
  const changed = { status: 409, error: 'checkout_changed' } as const;
  assertEquals(gateShownTerms(undefined, now), null, 'a client from before § 3517');
  assertEquals(gateShownTerms({ ...now }, now), null);
  for (
    const over of [
      { refund_policy: 'full_until_start' },
      { refund_policy: 'no_refund' },
      { refund_policy: null },
      { price_cents: 1999 },
      { price_cents: '2000' },
      { currency: 'eur' },
    ]
  ) {
    assertEquals(gateShownTerms({ ...now, ...over }, now), changed, JSON.stringify(over));
  }
  for (const odd of [null, {}, 'no_refund', { refund_policy: now.refund_policy }]) {
    assertEquals(gateShownTerms(odd, now), changed, JSON.stringify(odd));
  }
});

Deno.test('closeSession — says closed only when nobody can pay it', async () => {
  const { w } = holding('complete');
  assertEquals(await closeSession(sessions(w), 'cs_old'), 'paid');
  assertEquals(await closeSession(sessions(w), 'cs_gone'), 'unknown');
  assert(payable(w).length === 0);
});
