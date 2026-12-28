/// The whole life of a payment, at random (decisions § 3422): events delivered
/// in any order, twice, or to a worker that dies half way; the buyer, the host or
/// the club owner erased between any two reads; refunds that fail, time out or
/// come back from the bank; part of a payment refunded from the dashboard; the date
/// dropped from the series and put back; the sweep; and a person settling what is
/// listed.
///
/// However it goes, each payment ends as exactly one of kept (seated, or given to
/// the charity), returned once, or listed for a person. A part the bank sent back,
/// and a seat on a date that is gone, are listed until somebody has dealt with them
/// (decisions § 3431).
///
/// The handlers are the real ones. The database here is a model: the delete
/// trigger, the capacity trigger and the two worklists are written again from
/// 20280629150000, 20280701100000, 20280705100000, 20280707100000, 20280710100000 and 20280725800000, whose own tests (payments_accounted_for_test.sql,
/// payment_problems_partial_dropped_test.sql, standing_payment_outlives_order_test.sql, erased_buyer_refund_test.sql,
/// event_capacity_waitlist_test.sql)
/// pin them. Refunds are also made after an erasure, or before it with us told
/// after, and in the same second as a failure, where only Stripe can say which came
/// first (decisions § 3440). One order is not modelled: a bank's `refund.failed`
/// before the first delivery of the payment's own completion, which is days older.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/stripe-events-webhook/payment_life.test.ts`. A failure
/// names its seed; `life(seed)` replays it.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { type RefundCheck, refundOrder, refundUnrecordedPayment, StripeRefundError, type StripeRefunds } from '../events-cancel/refund.ts';
import { readRetainedPayments, refundRetainedPayment } from '../events-cancel/retained.ts';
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
const PRICE = 2000;
const PART = 500;
/// What payment_problems() takes for having settled a refund that came back.
const WHOLE_SETTLED_BY = ['refund_returned', 'refund_stuck', 'origin_unknown'];
const PART_SETTLED_BY = ['part_refund_returned', 'refund_returned', 'refund_stuck'];
const STANDING_REASONS = ['part_refund_returned', 'date_dropped'];
const BY_HAND_WHILE_DROPPED = ['part refunded while dropped', 'refunded while dropped'];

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
  dropped = false;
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
        if (verb === 'update') {
          for (const r of hits) {
            const before = { ...r };
            Object.assign(r, value);
            if (table === 'event_orders') this.stampDropped(before, r);
            if (table === 'unmatched_payments') this.forgetDate(before, r);
          }
        }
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
        // An array, as PostgREST takes one.
        filter: (c: string, _eq: 'eq', v: string) => (
          where.push((r) => `{${(r[c] as unknown[]).map((x) => JSON.stringify(x)).join(',')}}` === v), b
        ),
        neq: (c: string, v: unknown) => (where.push((r) => r[c] !== v), b),
        is: (c: string, v: unknown) => (where.push((r) => (r[c] ?? null) === v), b),
        in: (c: string, v: unknown[]) => (where.push((r) => v.includes(r[c])), b),
        gte: (c: string, v: string) => (where.push((r) => (r[c] as string) >= v), b),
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
        this.t[table].push({ id: `u${++this.ids}`, state_changed_at: new Date().toISOString(), refunded_at: null, failed_refund_ids: [], failed_refund_at: [], failed_refund_cents: [], event_id: null, instance_start: null, ...v });
      }
      return { data: [], error: null };
    }
    assertEquals(table, 'event_attendees');
    if (!this.order || !this.buyerThere || this.t.events.length === 0) return { data: null, error: { code: '23503' } };
    if (this.order.refund_owed_at) return { data: null, error: { code: '23514' } };
    const others = this.t[table].filter((r) => r.user_id !== v.user_id && r.status === 'going').length;
    const holds = this.t[table].some((r) => r.user_id === v.user_id && r.status === 'going');
    const row = { ...v, status: !holds && others >= ((this.t.events[0].capacity as number | null) ?? Infinity) ? 'waitlisted' : v.status };
    this.t[table] = [...this.t[table].filter((r) => r.user_id !== v.user_id), row];
    return { data: [{ ...row }], error: null };
  }

  /// private.stamp_order_date_dropped
  stampDropped(before: Row, r: Row): void {
    const charged = (x: Row) => x.status === 'paid' || x.status === 'partially_refunded';
    if (charged(r) && (!charged(before) || (!before.seated_at && r.seated_at)) && this.dropped) {
      r.date_dropped_at ??= new Date().toISOString();
    }
  }

  /// private.stamp_orders_of_dropped_dates, after the organiser's edit
  editSeries(dropped: boolean): void {
    this.dropped = dropped;
    for (const u of this.t.unmatched_payments) {
      if (!u.event_id || u.state !== (dropped ? 'refunded' : 'needs_person')) continue;
      u.state = dropped ? 'needs_person' : 'refunded';
      u.state_changed_at = dropped ? new Date().toISOString() : [u.created_at as string, (u.part_refunded_at ?? '') as string].sort()[1];
    }
    const o = this.order;
    if (o?.status !== 'paid' && o?.status !== 'partially_refunded') return;
    o.date_dropped_at = dropped ? o.date_dropped_at ?? new Date().toISOString() : null;
  }

  /// private.forget_returned_payment_date
  forgetDate(before: Row, r: Row): void {
    if (r.state === 'refund_failed' || (r.state === 'refunded' && (before.state === 'refund_due' || r.refunded_at))) r.event_id = r.instance_start = null;
  }

  /// private.owe_retained_payments, and with `gone` its twin for a deleted event
  oweRetained(gone = false): void {
    for (const u of this.t.unmatched_payments) {
      if (u.event_id && (gone || this.t.event_exceptions.length > 0) && (u.state === 'refunded' || u.state === 'needs_person')) {
        u.state = 'refund_due';
        u.state_changed_at = new Date().toISOString();
      }
      if (gone) u.event_id = u.instance_start = null;
    }
  }

  dropUnsettled(o: Row): boolean {
    return !!o.date_dropped_at && !this.t.payment_problem_settlements.some((s) =>
      s.problem_id === o.id && s.reason === 'date_dropped' && (s.settled_at as string) >= (o.date_dropped_at as string)
    );
  }

  /// private.returned_refunds_settled_at
  partsSettledAt(id: unknown): string {
    return this.t.payment_problem_settlements
      .filter((s) => s.problem_id === id && PART_SETTLED_BY.includes(s.reason as string)).map((s) => s.settled_at as string).sort().at(-1) ?? '';
  }

  /// private.returned_refund_cents, and private.failed_refund_cents when `since` is given
  returnedCents(since = ''): number {
    return this.t.payment_refunds
      .filter((x) => x.status === 'failed' && (x.failed_at as string) > this.partsSettledAt(RECORD) && (x.failed_at as string) >= since)
      .reduce((sum, x) => sum + (x.amount_cents as number), 0);
  }

  failedCents(row: Row): number {
    return Math.min(this.returnedCents((row.refunded_at ?? '') as string) || PRICE, PRICE);
  }

  /// private.only_parts_returned
  onlyParts(row: Row): boolean {
    const since = this.t.payment_refunds.filter((x) => x.status === 'failed' && (x.failed_at as string) >= ((row.refunded_at ?? '') as string));
    return since.length > 0 && since.every((x) => (x.amount_cents as number) < PRICE);
  }

  get order(): Row | undefined {
    return this.t.event_orders[0];
  }

  returnedByHand(id: unknown): boolean {
    return this.t.payment_problem_settlements.some((s) => s.problem_id === id && (s.reason === 'refund_stuck' || s.reason === 'refund_returned'));
  }

  settled(id: unknown): boolean {
    return this.t.payment_problem_settlements.some((s) => s.problem_id === id && s.reason !== 'no_outcome');
  }

  /// private.refund_settled_by_hand
  refundSettled(id: unknown): boolean {
    return this.t.payment_problem_settlements.some((s) => s.problem_id === id && !['no_outcome', 'date_dropped', 'paid_without_seat'].includes(s.reason as string));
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
  recordFailure(refund: string, amount: number, column: string, parent: unknown, at: Date): void {
    const known = this.t.payment_refunds.find((x) => x.stripe_refund_id === refund);
    const failedAt = at.toISOString();
    if (known) known.failed_at = [known.failed_at as string, failedAt].sort()[0];
    else {
      this.t.payment_refunds.push({
        stripe_refund_id: refund, [column]: parent, status: 'failed', amount_cents: amount, failed_at: failedAt, updated_at: new Date().toISOString(),
      });
    }
  }

  /// private.keep_owed_payment
  keepOwed(old: Row, table: 'event_orders' | 'donations'): void {
    if (!old.stripe_payment_intent_id) return;
    let state: string | null = null;
    let standing = false;
    const charged = old.status === 'paid' || old.status === 'partially_refunded';
    if (old.status === 'refund_failed' && this.onlyParts(old)) [state, standing] = ['refunded', true];
    else if (old.status === 'refunded' || old.status === 'refund_failed') state = old.status;
    else if (charged && this.t.payment_refunds.some((x) => x.status === 'failed' && x.amount_cents === PRICE)) state = 'refund_failed';
    else if (table === 'event_orders' && charged) {
      const before = old.refund_owed_at || old.refund_initiated_at || this.t.event_exceptions.length > 0;
      if (before || this.buyerThere || this.t.events.length === 0 || (!old.seated_at && !this.settled(old.id) && !this.seat())) state = 'refund_due';
      else if (old.date_dropped_at) state = 'needs_person';
    }
    if (state === null && charged) [state, standing] = ['refunded', true];
    if (state === null || this.t.unmatched_payments.some((u) => u.stripe_payment_intent_id === old.stripe_payment_intent_id)) return;
    const dated = table === 'event_orders' && charged && state !== 'refund_failed' && this.t.events.length > 0 && !this.returnedByHand(old.id);
    const failures = this.t.payment_refunds.filter((x) => state !== 'refunded' || standing || (x.failed_at as string) < (old.refunded_at as string));
    this.t.unmatched_payments.push({
      id: old.id,
      stripe_payment_intent_id: old.stripe_payment_intent_id,
      reason: 'record_deleted',
      state,
      record_id: old.id,
      amount_cents: PRICE,
      created_at: new Date().toISOString(),
      event_id: dated ? 'e' : null,
      instance_start: dated ? DATE : null,
      state_changed_at: (state === 'needs_person' && old.date_dropped_at) || (state === 'refund_failed' ? this.lastFailure() ?? old.refunded_at : state === 'refunded' && old.refunded_at) ||
        new Date().toISOString(),
      refunded_at: old.status === 'refunded' || old.status === 'refund_failed' ? old.refunded_at : null,
      failed_refund_ids: failures.map((x) => x.stripe_refund_id),
      failed_refund_at: failures.map((x) => x.failed_at),
      failed_refund_cents: failures.map((x) => x.amount_cents),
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
  problems(): Problem[] {
    const found: Array<Record<keyof Problem, unknown>> = [];
    for (const u of this.t.unmatched_payments) {
      const reason = { needs_person: 'origin_unknown', refund_failed: 'refund_returned', refund_due: 'refund_stuck' }[u.state as string];
      if (reason) {
        found.push({
          id: u.id, reason: reason === 'origin_unknown' && u.reason === 'record_deleted' ? 'date_dropped' : reason,
          pi: u.stripe_payment_intent_id, since: u.state_changed_at, cents: u.amount_cents,
        });
      }
      // private.unmatched_returned_parts
      if (u.state !== 'needs_person' && u.state !== 'refunded' && !this.returnedByHand(u.id)) continue;
      const [at, cents] = [u.failed_refund_at as string[], u.failed_refund_cents as number[]];
      const open = at.map((t, i) => ({ t, cents: cents[i] })).filter((f) =>
        f.cents < (u.amount_cents as number) && f.t >= ((u.refunded_at ?? '') as string) && f.t > this.partsSettledAt(u.id)
      );
      if (open.length > 0) {
        found.push({
          id: u.id, reason: 'part_refund_returned', pi: u.stripe_payment_intent_id,
          since: open.map((f) => f.t).sort().at(-1), cents: open.reduce((sum, f) => sum + f.cents, 0),
        });
      }
    }
    for (const o of this.t.event_orders) {
      const charged = o.status === 'paid' || o.status === 'partially_refunded';
      const owed = o.refund_owed_at || this.t.event_exceptions.length > 0;
      const reason = o.status === 'refund_failed'
        ? this.onlyParts(o) ? 'part_refund_returned' : 'refund_returned'
        : o.status === 'pending'
        ? 'no_outcome'
        : charged && owed
        ? 'refund_stuck'
        : charged && !o.refund_initiated_at && !o.seated_at && !this.seat()
        ? 'paid_without_seat'
        : null;
      const row = { id: o.id, pi: o.stripe_payment_intent_id ?? null, cents: PRICE };
      if (reason) found.push({ ...row, reason, since: this.lastFailure() ?? o.refunded_at, ...(o.status === 'refund_failed' ? { cents: this.failedCents(o) } : {}) });
      if (charged && !owed && o.date_dropped_at) found.push({ ...row, reason: 'date_dropped', since: o.date_dropped_at });
      if (charged && (!owed || this.returnedByHand(o.id))) this.standingFailures(row, found);
    }
    for (const d of this.t.donations) {
      if (d.status === 'refund_failed') found.push({ id: d.id, reason: this.onlyParts(d) ? 'part_refund_returned' : 'refund_returned', pi: d.stripe_payment_intent_id, since: this.lastFailure() ?? d.refunded_at, cents: this.failedCents(d) });
      if (d.status === 'paid' || d.status === 'partially_refunded') this.standingFailures({ id: d.id, pi: d.stripe_payment_intent_id }, found);
    }
    return found.filter((f) =>
      !this.t.payment_problem_settlements.some((s) =>
        s.problem_id === f.id &&
        (f.reason === 'refund_returned' || f.reason === 'part_refund_returned'
          ? (f.reason === 'refund_returned' ? WHOLE_SETTLED_BY : PART_SETTLED_BY).includes(s.reason as string) && (s.settled_at as string) >= ((f.since ?? '') as string)
          : s.reason === f.reason && (f.reason !== 'date_dropped' || (s.settled_at as string) >= (f.since as string)))
      )
    ) as Problem[];
  }

  standingFailures(row: { id: unknown; pi: unknown }, found: Array<Record<keyof Problem, unknown>>): void {
    const failed = this.t.payment_refunds.filter((x) => x.status === 'failed');
    if (failed.length === 0) return;
    const whole = failed.some((x) => x.amount_cents === PRICE);
    found.push({ ...row, reason: whole ? 'refund_returned' : 'part_refund_returned', since: this.lastFailure(), cents: this.returnedCents() });
  }
}

interface Problem {
  id: string;
  reason: string;
  pi: string | null;
  since?: string;
  cents: number | null;
}

interface Payment {
  pi: string;
  env: string | undefined;
  refunds: Array<{ id: string; bounced: boolean }>;
  /// Refunds of a part, from the dashboard. `owed` while the bank has sent it back
  /// and nothing since has made up for it.
  /// `short` while Stripe still has that part of the payment.
  parts: Array<{ id: string; bounced: boolean; owed: boolean; short: boolean }>;
  byHand: number;
  /// A part bounced in the second of a full refund. If another bounces after that,
  /// the amount listed can include the one the refund made up for.
  tiedPart: boolean;
  /// A person looked and the buyer keeps the place.
  agreed: boolean;
}
type Event = { type: 'completed' | 'refunded' | 'part' | 'failed'; payment: Payment; refund?: string; at: Date; done: boolean };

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
    .map((pi) => ({ pi, env: r.chance(0.85) ? HERE : undefined, refunds: [], parts: [], byHand: 0, tiedPart: false, agreed: false }));
  // Stripe's clock, which `atOnce` stops: its times are whole seconds.
  let second: Date | null = null;
  const now = () => second ?? new Date();
  const events: Event[] = payments.map((payment) => ({ type: 'completed', payment, at: now(), done: false }));
  let calm = false;
  let hadSeat = false;
  let ownerThere = true;
  const reached = new Set<string>();

  if (donation) {
    db.t.donations.push({ id: RECORD, status: 'pending', amount_cents: 2000, refunded_cents: 0, stripe_payment_intent_id: null });
  } else {
    db.t.events.push({ id: 'e', capacity: r.pick([null, 1, 2]) });
    if (r.chance(0.5)) db.t.event_attendees.push({ event_id: 'e', user_id: 'other', instance_start: DATE, status: 'going', order_id: null });
    if (r.chance(0.2)) db.t.event_attendees.push({ event_id: 'e', user_id: 'buyer', instance_start: DATE, status: 'going', order_id: null });
    db.t.event_orders.push({
      id: RECORD, status: 'pending', event_id: 'e', instance_start: DATE, buyer_user_id: 'buyer', amount_cents: 2000,
      stripe_payment_intent_id: null, refund_initiated_at: null, refund_owed_at: null, refund_attempt: 0, seated_at: null, date_dropped_at: null,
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
    db.oweRetained(true);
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
    for (const x of p.parts) x.owed = x.short = false;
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

  const check: RefundCheck = (pi) => {
    if (!calm && r.chance(0.2)) return Promise.reject(new Error('timeout'));
    const p = payments.find((x) => x.pi === pi)!;
    say(`Stripe is asked about ${pi}`);
    return Promise.resolve(standing(p) > 0 && !p.parts.some((x) => x.short));
  };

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
      return await handleDonationRefunded(client, c, e.at, check) ?? await handleOrderRefunded(client, c, e.at, check);
    }
    if (e.type === 'part') {
      const c = readCharge({ payment_intent: pi, amount: PRICE, amount_refunded: PART * (1 + e.payment.parts.findIndex((x) => x.id === e.refund)), refunded: false, metadata });
      return await handleDonationRefunded(client, c, e.at, check) ?? await handleOrderRefunded(client, c, e.at, check);
    }
    const amount = e.payment.parts.some((x) => x.id === e.refund) ? PART : PRICE;
    const parent = [...db.t.donations, ...db.t.event_orders].find((o) => o.stripe_payment_intent_id === pi);
    if (parent) db.recordFailure(e.refund!, amount, donation ? 'donation_id' : 'event_order_id', parent.id, e.at);
    const f = readRefund({ id: e.refund, payment_intent: pi, status: 'failed', amount });
    return await handleDonationRefundReversed(client, f, e.at, check) ?? await handleOrderRefundReversed(client, f, e.at, check);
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
  // What events-cancel does for the erased, on a cancel and on Refund now.
  const refundTheRetained = async () => {
    for (const p of await readRetainedPayments(client, 'e', { on: DATE }) ?? []) await refundRetainedPayment(stripe, client, p);
  };
  const sweep = async () => {
    // A day has gone by: the stamp is stale and Stripe has dropped its keys.
    const dayLater = calm || r.chance(0.5);
    if (dayLater) saved.clear();
    const o = charged();
    if (o && (o.refund_owed_at || db.t.event_exceptions.length > 0) && !db.refundSettled(o.id) && (dayLater || !o.refund_initiated_at)) {
      await refundOrder(stripe, client, o as never);
    }
    db.oweRetained();
    for (const u of db.t.unmatched_payments.filter((x) => x.state === 'refund_due' && !db.refundSettled(x.id))) {
      const pi = u.stripe_payment_intent_id as string;
      if (await unmatchedRefundDue(client, pi) !== 'due') continue;
      const result = await refundUnrecordedPayment(stripe, u.record_id as string, pi);
      if (result.outcome !== 'failed') await markUnmatchedRefunded(client, pi);
    }
  };
  // Looks at Stripe first, as club_events.md says to.
  const person = () => {
    const p = r.pick([undefined, ...db.problems()]) ?? db.problems()[0];
    const payment = payments.find((x) => x.pi === p?.pi);
    if (!p || !payment) return;
    const settle = () => {
      say(`settle ${p.reason} ${p.pi}`);
      if (p.reason === 'refund_stuck' || p.reason === 'refund_returned') for (const u of db.t.unmatched_payments) if (u.id === p.id) u.event_id = u.instance_start = null;
      db.t.payment_problem_settlements.push({ problem_id: p.id, reason: p.reason, settled_at: new Date().toISOString() });
    };
    // Returning a part says nothing about the date, and agreeing on the date
    // nothing about the part.
    if (p.reason === 'part_refund_returned') {
      // They look at Stripe, which can know of one we have not heard of yet.
      const heard = [...db.t.payment_refunds.map((x) => x.stripe_refund_id), ...db.t.unmatched_payments.flatMap((u) => u.failed_refund_ids)];
      const owed = payment.parts.filter((x) => x.owed && heard.includes(x.id)).length * PART;
      if (owed > 0) assertEquals(payment.tiedPart ? Math.min(p.cents!, owed) : p.cents, owed, `seed ${seed}: a person is told to pay the wrong part\n${log.join('\n')}`);
      for (const x of payment.parts) x.owed = false;
      return settle();
    }
    // Nor about a full refund that came back, which has an entry of its own.
    if (p.reason === 'date_dropped') {
      if (standing(payment) + payment.byHand === 0 && !payment.refunds.some((x) => x.bounced)) {
        if (r.chance(0.5)) return refundAtStripe(payment);
        payment.agreed = true;
      }
      return settle();
    }
    // Listed after three days, when Stripe has stopped delivering the payment.
    if (p.reason === 'paid_without_seat' && events.some((e) => e.type === 'completed' && e.payment === payment && !e.done)) return;
    if (standing(payment) + payment.byHand === 0) {
      if (p.reason === 'origin_unknown' || p.reason === 'paid_without_seat') return refundAtStripe(payment);
      payment.byHand += 1;
    }
    if (PART_SETTLED_BY.includes(p.reason)) { for (const x of payment.parts) x.owed = false; }
    settle();
  };
  // An erased buyer's payment whose dropped date a person has, settled or not.
  const withAPerson = () => db.t.unmatched_payments.find((u) => u.reason === 'record_deleted' && u.state === 'needs_person');
  // A payment that stands, here or in what its erasure left.
  const standingPayment = () => {
    const live = (db.order ?? db.t.donations[0]) as Row | undefined;
    const pi = live
      ? (live.status === 'paid' || live.status === 'partially_refunded') && live.stripe_payment_intent_id
      : (withAPerson() ?? db.t.unmatched_payments.find((u) => u.reason === 'record_deleted' && u.state === 'refunded' && u.refunded_at === null))
        ?.stripe_payment_intent_id;
    return payments.find((p) => p.pi === pi && standing(p) + p.byHand === 0);
  };
  // Somebody gives a part back from the dashboard, and Stripe tells us when it can.
  const refundPart = () => {
    const p = standingPayment();
    if (!p || p.parts.length === 2) return;
    const id = `re_${p.pi}_part_${p.parts.length}`;
    p.parts.push({ id, bounced: false, owed: false, short: false });
    if (withAPerson()) reached.add('part refunded while dropped');
    say(`part ${id}`);
    events.push({ type: 'part', payment: p, refund: id, at: now(), done: false });
  };
  // Or all of it.
  const refundByHand = () => {
    const p = standingPayment();
    if (!p) return;
    if (withAPerson()) reached.add('refunded while dropped');
    refundAtStripe(p);
  };
  const bouncePart = () => {
    const p = payments.find((x) => x.parts.some((y) => !y.bounced));
    if (!p) return;
    const part = p.parts.find((x) => !x.bounced)!;
    part.bounced = part.owed = part.short = true;
    say(`bounce ${part.id}`);
    for (let i = 0; i < 2; i++) events.push({ type: 'failed', payment: p, refund: part.id, at: now(), done: false });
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
  // A refund and a failure in one second, in either order.
  const atOnce = () => {
    second = new Date();
    const p = payments.find((x) => standing(x) > 0) ?? standingPayment();
    const again = () => void (p && standing(p) + p.byHand === 0 && !p.agreed && refundAtStripe(p));
    const first = r.pick(['bounce', 'part', 'refund'] as const);
    if (first === 'bounce') bounce();
    if (first === 'part') bouncePart();
    if (first === 'part' && p) p.tiedPart = true;
    again();
    if (first === 'refund' || r.chance(0.3)) bounce();
    if (r.chance(0.3)) again();
    second = null;
  };
  // refund.updated and charge.refund.updated, for as long as Stripe has something
  // to add about a refund that failed. They can overtake the first event.
  const echo = () => {
    for (const p of payments) {
      for (const x of [...p.refunds, ...p.parts].filter((y) => y.bounced)) {
        if (calm || r.chance(0.5)) events.push({ type: 'failed', payment: p, refund: x.id, at: now(), done: false });
      }
    }
  };

  for (let step = 0; step < 16; step++) {
    clock += HOUR;
    const what = r.pick(['deliver', 'deliver', 'deliver', 'deliver', 'replay', 'erase', 'cancel', 'leave', 'sweep', 'settle', 'settle', 'bounce', 'echo', 'part', 'bounce part', 'edit', 'refund', 'at once'] as const);
    if (what === 'deliver') {
      const open = events.filter((e) => !e.done);
      if (open.length > 0) await deliver(r.pick(open));
    } else if (what === 'replay') {
      const done = events.filter((e) => e.done);
      if (done.length > 0) await deliver(r.pick(done));
    } else if (what === 'erase' && r.chance(0.3)) erase(r.pick(['buyer', 'owner', 'host']));
    else if (what === 'cancel' && !donation && db.t.events.length > 0 && r.chance(0.3)) {
      if (db.t.event_exceptions.length === 0) db.t.event_exceptions.push({ event_id: 'e', instance_start: DATE });
      db.oweRetained();
      await quietly('host cancels', async () => {
        await refundTheOrder();
        await refundTheRetained();
      });
    } else if (what === 'leave' && r.chance(0.3) && db.seat()) await quietly('buyer cancels', refundTheOrder);
    else if (what === 'sweep') await quietly('sweep', sweep);
    else if (what === 'settle' && r.chance(0.5)) person();
    else if (what === 'bounce' && r.chance(0.5)) bounce();
    else if (what === 'echo') echo();
    else if (what === 'part' && r.chance(withAPerson() ? 0.9 : 0.4)) refundPart();
    else if (what === 'refund' && r.chance(withAPerson() ? 0.9 : 0.2)) refundByHand();
    else if (what === 'at once' && r.chance(0.5)) atOnce();
    else if (what === 'bounce part') bouncePart();
    else if (what === 'edit' && !donation && db.t.events.length > 0 && r.chance(0.4)) {
      say(`the date is ${db.dropped ? 'back' : 'dropped'}`);
      db.editSeries(!db.dropped);
    }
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

  const ends: string[] = [...reached];
  for (const p of payments) {
    const returned = standing(p) + p.byHand;
    const entries = db.problems().filter((x) => x.pi === p.pi);
    const listed = entries.length > 0;
    const row = [...db.t.event_orders, ...db.t.donations].find((o) => o.stripe_payment_intent_id === p.pi);
    const unmatched = db.t.unmatched_payments.find((u) => u.stripe_payment_intent_id === p.pi);
    const partOwed = p.parts.some((x) => x.owed);
    const charged = row?.status === 'paid' || row?.status === 'partially_refunded';
    // What an erasure leaves of a payment that stood.
    const stood = unmatched !== undefined && ((unmatched.state === 'refunded' && unmatched.refunded_at === null) || p.agreed);
    const kept = returned === 0 && !partOwed && (donation
      ? charged || (!row && stood)
      : row
      ? charged && db.seat() !== undefined && !row.refund_owed_at && db.t.event_exceptions.length === 0 && !db.dropUnsettled(row)
      : !db.buyerThere && (hadSeat || p.agreed) && stood && !listed && db.t.event_exceptions.length === 0);
    const why = `seed ${seed}, ${p.pi}: kept ${kept}, returned ${returned}, listed ${listed}, part owed ${partOwed}\n${log.join('\n')}\n${JSON.stringify(db.t, null, 1)}`;
    // An entry about the date or the place says nothing of the part.
    if (partOwed) assert(entries.some((x) => PART_SETTLED_BY.includes(x.reason)), `a part is on no list: ${why}`);
    assert(returned <= 1, `returned more than once: ${why}`);
    assertEquals([kept, returned === 1 && !partOwed, listed].filter(Boolean).length, 1, why);
    for (const x of db.problems()) if (x.pi === p.pi && STANDING_REASONS.includes(x.reason)) ends.push(x.reason);
    if (kept && p.agreed) ends.push('agreed');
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
  for (const end of ['kept', 'agreed', 'refunded', 'by hand', 'listed', ...STANDING_REASONS]) {
    const share = STANDING_REASONS.includes(end) ? 500 : 100;
    assert((ends.get(end) ?? 0) > LIFETIMES / share, `the walk hardly reaches "${end}": ${JSON.stringify([...ends])}`);
  }
  for (const end of BY_HAND_WHILE_DROPPED) assert(ends.has(end), `the walk never reaches "${end}": ${JSON.stringify([...ends])}`);
});
