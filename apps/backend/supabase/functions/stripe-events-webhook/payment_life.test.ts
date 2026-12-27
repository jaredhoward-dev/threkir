/// The whole life of a payment, at random (decisions § 3422): events delivered
/// in any order, twice, or to a worker that dies half way; the buyer, the host or
/// the club owner erased between any two reads; refunds that fail, time out or
/// come back from the bank; the sweep; and a person settling what is listed.
///
/// However it goes, each payment ends as exactly one of kept (seated, or given to
/// the charity), returned once, or listed for a person.
///
/// The handlers are the real ones. The database here is a model: the delete
/// trigger, the capacity trigger and the two worklists are written again from
/// 20280629150000, whose own test (payments_accounted_for_test.sql) pins them. Two
/// orders are not modelled: a bank's `refund.failed` before the first delivery of
/// the payment's own completion, which is days older; and a much later event about
/// a failed refund before the first one, with another refund made in between. That
/// one lists a payment that is back already, and whoever looks finds it so.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/payment_life.test.ts`. A failure
/// names its seed; `life(seed)` replays it.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { refundOrder, refundUnrecordedPayment, StripeRefundError, type StripeRefunds } from '../events-cancel/refund.ts';
import { handleCompleted } from './completed.ts';
import { handleDonationCompleted, handleDonationRefunded, handleDonationRefundReversed } from './donations.ts';
import { readCharge, readCheckoutSession, readRefund, STRIPE_EVENT } from './lib.ts';
import { handleOrderRefunded, handleOrderRefundReversed } from './refunded.ts';
import { markUnmatchedRefunded, type RefundDeps, unmatchedRefundDue } from './unmatched.ts';

type Row = Record<string, unknown>;
const HERE = 'here.supabase.co';
const RECORD = '11111111-1111-4111-8111-111111111111';
const DATE = '2031-03-01T10:00:00+00:00';
const LIFETIMES = 20000;

const HOUR = 3_600_000;

class Killed extends Error {}

function random(seed: number) {
  let a = seed + 0x6d2b79f5;
  const next = () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  return { chance: (p: number) => next() < p, pick: <T>(xs: readonly T[]): T => xs[Math.floor(next() * xs.length)] };
}

/// The tables, with the triggers and foreign keys that decide where money goes.
class Ledger {
  t: Record<string, Row[]> = {
    events: [],
    event_orders: [],
    event_exceptions: [],
    event_attendees: [],
    donations: [],
    payment_refunds: [],
    unmatched_payments: [],
    payment_problem_settlements: [],
  };
  buyerThere = true;
  ids = 0;

  /// `between` runs before every statement: something else may happen there.
  client(between: () => void): DbClient {
    const from = (table: string) => {
      let verb: 'select' | 'update' | 'upsert' | 'delete' = 'select';
      let value: Row = {};
      let ignore = false;
      let returning = false;
      const where: Array<(r: Row) => boolean> = [];
      const run = () => {
        between();
        const hits = this.t[table].filter((r) => where.every((w) => w(r)));
        if (verb === 'update') for (const r of hits) Object.assign(r, value);
        if (verb === 'delete') this.t[table] = this.t[table].filter((r) => !hits.includes(r));
        if (verb === 'upsert') return this.insert(table, value, ignore);
        return { data: hits.map((r) => ({ ...r })), error: null, count: hits.length };
      };
      const b: Record<string, unknown> = {
        select: () => (returning = true, b),
        update: (v: Row) => (verb = 'update', value = v, b),
        delete: () => (verb = 'delete', b),
        upsert: (v: Row, o?: { ignoreDuplicates?: boolean }) => (
          verb = 'upsert', value = v, ignore = o?.ignoreDuplicates === true, b
        ),
        eq: (c: string, v: unknown) => (where.push((r) => r[c] === v), b),
        neq: (c: string, v: unknown) => (where.push((r) => r[c] !== v), b),
        is: (c: string, v: unknown) => (where.push((r) => (r[c] ?? null) === v), b),
        in: (c: string, v: unknown[]) => (where.push((r) => v.includes(r[c])), b),
        lte: (c: string, v: number) => (where.push((r) => (r[c] as number) <= v), b),
        limit: () => b,
        maybeSingle: () =>
          Promise.resolve().then(run).then((r) => ({ ...r, data: returning ? r.data?.[0] ?? null : null })),
        then: (ok: (v: unknown) => unknown, no: (e: unknown) => unknown) => Promise.resolve().then(run).then(ok, no),
      };
      return b;
    };
    return { from } as unknown as DbClient;
  }

  insert(table: string, v: Row, ignore: boolean): { data: Row[] | null; error: Row | null } {
    if (table === 'unmatched_payments') {
      const there = this.t[table].some((r) => r.stripe_payment_intent_id === v.stripe_payment_intent_id);
      assert(ignore, 'the first record of a payment stands');
      if (!there) {
        this.t[table].push({ id: `u${++this.ids}`, state_changed_at: new Date().toISOString(), refunded_at: null, failed_refund_ids: [], ...v });
      }
      return { data: [], error: null };
    }
    assertEquals(table, 'event_attendees');
    if (!this.order || !this.buyerThere || this.t.events.length === 0) return { data: null, error: { code: '23503' } };
    if (this.order.refund_owed_at) return { data: null, error: { code: '23514' } };
    const others = this.t[table].filter((r) => r.user_id !== v.user_id && r.status === 'going').length;
    const row = { ...v, status: others >= ((this.t.events[0].capacity as number | null) ?? Infinity) ? 'waitlisted' : v.status };
    this.t[table] = [...this.t[table].filter((r) => r.user_id !== v.user_id), row];
    return { data: [{ ...row }], error: null };
  }

  get order(): Row | undefined {
    return this.t.event_orders[0];
  }

  settled(id: unknown): boolean {
    return this.t.payment_problem_settlements.some((s) => s.problem_id === id && s.reason !== 'no_outcome');
  }

  seat(): Row | undefined {
    return this.t.event_attendees.find((a) => a.order_id === RECORD && a.status !== 'waitlisted');
  }

  /// private.last_refund_failure, of the one order or donation there is
  lastFailure(): string | undefined {
    return this.t.payment_refunds.filter((x) => x.status === 'failed').map((x) => x.failed_at as string).sort().at(-1);
  }

  /// index.ts records the refund first, and the table's trigger keeps the first
  /// time it failed.
  recordFailure(refund: string, column: string, parent: unknown, at: Date): void {
    const known = this.t.payment_refunds.find((x) => x.stripe_refund_id === refund);
    const failedAt = at.toISOString();
    if (known) known.failed_at = [known.failed_at as string, failedAt].sort()[0];
    else {
      this.t.payment_refunds.push({
        stripe_refund_id: refund, [column]: parent, status: 'failed', amount_cents: 2000, failed_at: failedAt, updated_at: new Date().toISOString(),
      });
    }
  }

  /// private.keep_owed_payment
  keepOwed(old: Row, table: 'event_orders' | 'donations'): void {
    if (!old.stripe_payment_intent_id) return;
    let state: string | null = null;
    if (old.status === 'refunded' || old.status === 'refund_failed') state = old.status;
    else if (old.status === 'paid' && this.t.payment_refunds.some((x) => x.status === 'failed')) state = 'refund_failed';
    else if (table === 'event_orders' && (old.status === 'paid' || old.status === 'partially_refunded')) {
      const before = old.refund_owed_at || old.refund_initiated_at || this.t.event_exceptions.length > 0;
      if (before || this.buyerThere || (!old.seated_at && !this.settled(old.id) && !this.seat())) state = 'refund_due';
    }
    if (state === null || this.t.unmatched_payments.some((u) => u.stripe_payment_intent_id === old.stripe_payment_intent_id)) return;
    this.t.unmatched_payments.push({
      id: old.id,
      stripe_payment_intent_id: old.stripe_payment_intent_id,
      reason: 'record_deleted',
      state,
      record_id: old.id,
      state_changed_at: (state === 'refund_failed' ? this.lastFailure() ?? old.refunded_at : state === 'refunded' && old.refunded_at) ||
        new Date().toISOString(),
      refunded_at: state === 'refunded' ? old.refunded_at : null,
      failed_refund_ids: this.t.payment_refunds
        .filter((x) => state !== 'refunded' || (x.failed_at as string) < (old.refunded_at as string))
        .map((x) => x.stripe_refund_id),
    });
  }

  dropOrder(attendeesFirst: boolean): void {
    const dropSeats = () => (this.t.event_attendees = this.t.event_attendees.filter((a) => a.order_id !== RECORD && a.user_id !== 'buyer'));
    if (attendeesFirst) dropSeats();
    if (this.order) this.keepOwed(this.order, 'event_orders');
    this.t.event_orders = [];
    this.t.payment_refunds = [];
    dropSeats();
  }

  /// payment_problems(), once every grace period has passed.
  problems(): Array<{ id: string; reason: string; pi: string | null }> {
    const found: Array<{ id: unknown; reason: string; pi: unknown; since?: unknown }> = [];
    for (const u of this.t.unmatched_payments) {
      const reason = { needs_person: 'origin_unknown', refund_failed: 'refund_returned', refund_due: 'refund_stuck' }[u.state as string];
      if (reason) found.push({ id: u.id, reason, pi: u.stripe_payment_intent_id, since: u.state_changed_at });
    }
    for (const o of this.t.event_orders) {
      const charged = o.status === 'paid' || o.status === 'partially_refunded';
      const owed = o.refund_owed_at || this.t.event_exceptions.length > 0;
      const reason = o.status === 'refund_failed'
        ? 'refund_returned'
        : o.status === 'pending'
        ? 'no_outcome'
        : charged && owed
        ? 'refund_stuck'
        : charged && !o.refund_initiated_at && !o.seated_at && !this.seat()
        ? 'paid_without_seat'
        : null;
      if (reason) found.push({ id: o.id, reason, pi: o.stripe_payment_intent_id ?? null, since: this.lastFailure() ?? o.refunded_at });
    }
    for (const d of this.t.donations) {
      if (d.status === 'refund_failed') found.push({ id: d.id, reason: 'refund_returned', pi: d.stripe_payment_intent_id, since: this.lastFailure() ?? d.refunded_at });
    }
    return found.filter((f) =>
      !this.t.payment_problem_settlements.some((s) =>
        s.problem_id === f.id &&
        (f.reason === 'refund_returned'
          ? s.reason !== 'no_outcome' && (s.settled_at as string) >= ((f.since ?? '') as string)
          : s.reason === f.reason)
      )
    ) as Array<{ id: string; reason: string; pi: string | null }>;
  }
}

interface Payment {
  pi: string;
  env: string | undefined;
  refunds: Array<{ id: string; bounced: boolean }>;
  byHand: number;
}
type Event = { type: 'completed' | 'refunded' | 'failed'; payment: Payment; refund?: string; at: Date; done: boolean };

/// Every reading of the clock is a second after the last, so no two things
/// happen at once.
const RealDate = Date;
let clock = RealDate.parse('2026-12-26T12:00:00Z');
class Clock extends RealDate {
  constructor(at?: string | number) {
    super(at ?? (clock += 1000));
  }
}

async function life(seed: number): Promise<string> {
  const r = random(seed);
  const donation = r.chance(0.25);
  const db = new Ledger();
  const log: string[] = [];
  const say = (s: string) => void log.push(s);
  const payments: Payment[] = ['pi_1', ...(!donation && r.chance(0.2) ? ['pi_2'] : [])]
    .map((pi) => ({ pi, env: r.chance(0.85) ? HERE : undefined, refunds: [], byHand: 0 }));
  const now = () => new Date();
  const events: Event[] = payments.map((payment) => ({ type: 'completed', payment, at: now(), done: false }));
  let calm = false;
  let hadSeat = false;
  let ownerThere = true;

  if (donation) {
    db.t.donations.push({ id: RECORD, status: 'pending', amount_cents: 2000, refunded_cents: 0, stripe_payment_intent_id: null });
  } else {
    db.t.events.push({ id: 'e', capacity: r.pick([null, 1, 2]) });
    if (r.chance(0.5)) db.t.event_attendees.push({ event_id: 'e', user_id: 'other', instance_start: DATE, status: 'going', order_id: null });
    db.t.event_orders.push({
      id: RECORD, status: 'pending', event_id: 'e', instance_start: DATE, buyer_user_id: 'buyer', amount_cents: 2000,
      stripe_payment_intent_id: null, refund_initiated_at: null, refund_owed_at: null, refund_attempt: 0, seated_at: null,
    });
  }

  const erase = (who: 'buyer' | 'owner' | 'host') => {
    if (who === 'host' || (who === 'buyer' && (donation || !db.buyerThere)) || (who === 'owner' && !ownerThere)) return;
    say(`erase ${who}`);
    if (who === 'buyer') {
      db.buyerThere = false;
      db.dropOrder(r.chance(0.5));
      return;
    }
    ownerThere = false;
    for (const d of db.t.donations) db.keepOwed(d, 'donations');
    db.t.donations = [];
    if (donation) return;
    if (r.chance(0.5)) db.t.event_exceptions = [];
    db.dropOrder(r.chance(0.5));
    db.t.events = [];
    db.t.event_exceptions = [];
  };
  const between = () => {
    if (db.seat()) hadSeat = true;
    if (calm) return;
    if (r.chance(0.015)) erase(r.pick(['buyer', 'owner', 'host']));
    if (r.chance(0.015)) {
      say('killed');
      throw new Killed();
    }
  };
  const client = db.client(between);

  // Stripe: one full refund at a time, the saved answer under each key, and a
  // bounce that makes the charge refundable again.
  const saved = new Map<string, StripeRefundError | null>();
  const standing = (p: Payment) => p.refunds.filter((x) => !x.bounced).length;
  const refundAtStripe = (p: Payment) => {
    if (standing(p) > 0) throw new StripeRefundError('already', 'charge_already_refunded', 400, true);
    const id = `re_${p.pi}_${p.refunds.length}`;
    p.refunds.push({ id, bounced: false });
    say(`refund ${id}`);
    events.push({ type: 'refunded', payment: p, refund: id, at: now(), done: false });
  };
  const stripe: StripeRefunds = {
    isRefunded: (pi) => {
      if (!calm && r.chance(0.05)) return Promise.reject(new Error('timeout'));
      return Promise.resolve(standing(payments.find((p) => p.pi === pi)!) > 0);
    },
    create: (params, key) => {
      const p = payments.find((x) => x.pi === (params as { payment_intent?: string }).payment_intent)!;
      const old = saved.get(key);
      if (old !== undefined) return old === null ? Promise.resolve({}) : Promise.reject(old);
      if (!calm && r.chance(0.1)) return Promise.reject(new Error('timeout before'));
      if (!calm && r.chance(0.1)) {
        const refused = new StripeRefundError('declined', 'card_declined', 402, true);
        saved.set(key, refused);
        return Promise.reject(refused);
      }
      try {
        refundAtStripe(p);
        saved.set(key, null);
      } catch (e) {
        return Promise.reject(e);
      }
      return !calm && r.chance(0.1) ? Promise.reject(new Error('timeout after')) : Promise.resolve({});
    },
  };
  const deps = (): RefundDeps => ({
    stripeSecretKey: calm || r.chance(0.95) ? 'sk' : null,
    environments: [HERE],
    transport: () => stripe,
  });

  const handle = async (e: Event): Promise<Response> => {
    const id = donation ? { kind: 'donation', donation_id: RECORD } : { order_id: RECORD };
    const metadata = { ...id, event_id: 'e', buyer_user_id: 'buyer', instance_start: DATE, ...(e.payment.env ? { env: e.payment.env } : {}) };
    const pi = e.payment.pi;
    if (e.type === 'completed') {
      const s = readCheckoutSession({ id: 'cs', payment_intent: pi, payment_status: 'paid', amount_total: 2000, currency: 'usd', metadata });
      return await (donation ? handleDonationCompleted : handleCompleted)(client, s, STRIPE_EVENT.checkoutCompleted, deps());
    }
    if (e.type === 'refunded') {
      const c = readCharge({ payment_intent: pi, amount: 2000, amount_refunded: 2000, refunded: true, metadata });
      return await handleDonationRefunded(client, c, e.at) ?? await handleOrderRefunded(client, c, e.at);
    }
    const parent = [...db.t.donations, ...db.t.event_orders].find((o) => o.stripe_payment_intent_id === pi);
    if (parent) db.recordFailure(e.refund!, donation ? 'donation_id' : 'event_order_id', parent.id, e.at);
    const f = readRefund({ id: e.refund, payment_intent: pi, status: 'failed', amount: 2000 });
    return await handleDonationRefundReversed(client, f, e.at) ?? await handleOrderRefundReversed(client, f, e.at);
  };
  const deliver = async (e: Event) => {
    try {
      const res = await handle(e);
      say(`${e.type} ${e.payment.pi} -> ${res.status} ${await res.text()}`);
      if (res.status === 200) e.done = true;
    } catch (err) {
      if (!(err instanceof Killed)) throw err;
    }
  };
  const quietly = async (what: string, act: () => Promise<unknown>) => {
    say(what);
    try {
      await act();
    } catch (err) {
      if (!(err instanceof Killed)) throw err;
    }
  };
  const charged = () => db.order && (db.order.status === 'paid' || db.order.status === 'partially_refunded') ? { ...db.order } : null;
  const refundTheOrder = async () => {
    const o = charged();
    if (o) await refundOrder(stripe, client, o as never);
  };
  const sweep = async () => {
    // A day has gone by: the stamp is stale and Stripe has dropped its keys.
    const dayLater = calm || r.chance(0.5);
    if (dayLater) saved.clear();
    const o = charged();
    if (o && (o.refund_owed_at || db.t.event_exceptions.length > 0) && !db.settled(o.id) && (dayLater || !o.refund_initiated_at)) {
      await refundOrder(stripe, client, o as never);
    }
    for (const u of db.t.unmatched_payments.filter((x) => x.state === 'refund_due' && !db.settled(x.id))) {
      const pi = u.stripe_payment_intent_id as string;
      if (await unmatchedRefundDue(client, pi) !== 'due') continue;
      const result = await refundUnrecordedPayment(stripe, u.record_id as string, pi);
      if (result.outcome !== 'failed') await markUnmatchedRefunded(client, pi);
    }
  };
  // Looks at Stripe first, as club_events.md says to.
  const person = () => {
    const [p] = db.problems();
    const payment = payments.find((x) => x.pi === p?.pi);
    if (!p || !payment) return;
    // Listed after three days, when Stripe has stopped delivering the payment.
    if (p.reason === 'paid_without_seat' && events.some((e) => e.type === 'completed' && e.payment === payment && !e.done)) return;
    if (standing(payment) + payment.byHand === 0) {
      if (p.reason === 'origin_unknown' || p.reason === 'paid_without_seat') return refundAtStripe(payment);
      payment.byHand += 1;
    }
    say(`settle ${p.reason} ${p.pi}`);
    db.t.payment_problem_settlements.push({ problem_id: p.id, reason: p.reason, settled_at: new Date().toISOString() });
  };
  const bounce = () => {
    const p = payments.find((x) => standing(x) > 0);
    if (!p || !events.some((e) => e.type === 'completed' && e.payment === p && e.done)) return;
    const refund = p.refunds.find((x) => !x.bounced)!;
    refund.bounced = true;
    say(`bounce ${refund.id}`);
    // refund.failed and charge.refund.updated, together.
    for (let i = 0; i < 2; i++) events.push({ type: 'failed', payment: p, refund: refund.id, at: now(), done: false });
  };
  const heard = (x: { id: string }) => events.some((e) => e.type === 'failed' && e.refund === x.id && e.done);
  // refund.updated and charge.refund.updated, for as long as Stripe has
  // something to add about a refund that failed.
  const echo = () => {
    for (const p of payments) {
      for (const x of p.refunds.filter((y) => y.bounced && heard(y))) {
        if (calm || r.chance(0.5)) events.push({ type: 'failed', payment: p, refund: x.id, at: now(), done: false });
      }
    }
  };

  for (let step = 0; step < 14; step++) {
    clock += HOUR;
    const what = r.pick(['deliver', 'deliver', 'deliver', 'deliver', 'replay', 'erase', 'cancel', 'leave', 'sweep', 'settle', 'settle', 'bounce', 'echo'] as const);
    if (what === 'deliver') {
      const open = events.filter((e) => !e.done);
      if (open.length > 0) await deliver(r.pick(open));
    } else if (what === 'replay') {
      const done = events.filter((e) => e.done);
      if (done.length > 0) await deliver(r.pick(done));
    } else if (what === 'erase' && r.chance(0.3)) erase(r.pick(['buyer', 'owner', 'host']));
    else if (what === 'cancel' && !donation && db.t.events.length > 0 && r.chance(0.3)) {
      if (db.t.event_exceptions.length === 0) db.t.event_exceptions.push({ event_id: 'e', instance_start: DATE });
      await quietly('host cancels', refundTheOrder);
    } else if (what === 'leave' && r.chance(0.3) && db.seat()) await quietly('buyer cancels', refundTheOrder);
    else if (what === 'sweep') await quietly('sweep', sweep);
    else if (what === 'settle' && r.chance(0.5)) person();
    else if (what === 'bounce' && r.chance(0.5)) bounce();
    else if (what === 'echo') echo();
  }

  // Everything still on its way arrives, and the sweep has all the time it needs.
  calm = true;
  for (let round = 0; round < 4; round++) {
    for (let e = events.find((x) => !x.done), tries = 0; e; e = events.find((x) => !x.done)) {
      // Stripe retries for three days and drops a saved answer after one.
      saved.clear();
      await deliver(e);
      assert(++tries < 40, `seed ${seed}: a delivery never succeeds\n${log.join('\n')}`);
    }
    await quietly('sweep', sweep);
    if (round < 3 && r.chance(0.5)) person();
    if (round < 2) echo();
  }
  if (db.seat()) hadSeat = true;

  const ends: string[] = [];
  for (const p of payments) {
    const returned = standing(p) + p.byHand;
    const listed = db.problems().some((x) => x.pi === p.pi);
    const row = [...db.t.event_orders, ...db.t.donations].find((o) => o.stripe_payment_intent_id === p.pi);
    const unmatched = db.t.unmatched_payments.find((u) => u.stripe_payment_intent_id === p.pi);
    const kept = donation
      ? row?.status === 'paid' || (!row && !unmatched)
      : row
      ? row.status === 'paid' && db.seat() !== undefined && !row.refund_owed_at && db.t.event_exceptions.length === 0
      : !db.buyerThere && hadSeat && !unmatched && returned === 0;
    const why = `seed ${seed}, ${p.pi}: kept ${kept}, returned ${returned}, listed ${listed}\n${log.join('\n')}\n${JSON.stringify(db.t, null, 1)}`;
    assert(returned <= 1, `returned more than once: ${why}`);
    assertEquals([kept, returned === 1, listed].filter(Boolean).length, 1, why);
    ends.push(kept ? 'kept' : listed ? 'listed' : p.byHand ? 'by hand' : 'refunded');
  }
  return ends.join();
}

Deno.test('every payment ends kept, returned once, or listed for a person', async () => {
  const quiet = [console.error, console.log];
  console.error = console.log = () => {};
  globalThis.Date = Clock as DateConstructor;
  const ends = new Map<string, number>();
  try {
    for (let seed = 1; seed <= LIFETIMES; seed++) {
      for (const end of (await life(seed)).split(',')) ends.set(end, (ends.get(end) ?? 0) + 1);
    }
  } finally {
    [console.error, console.log] = quiet;
    globalThis.Date = RealDate;
  }
  for (const end of ['kept', 'refunded', 'by hand', 'listed']) {
    assert((ends.get(end) ?? 0) > LIFETIMES / 100, `the walk hardly reaches "${end}": ${JSON.stringify([...ends])}`);
  }
});
