/// `charge.refunded` on an event order: the status, then the seat. And the refund
/// the bank sends back.
///
/// Its own module, like completed.ts, so a test can drive it with a fake
/// database client.

import type { DbClient } from '../_shared/database.ts';
import type { RefundCheck } from '../events-cancel/refund.ts';
import {
  type Charge,
  orderStatusTransition,
  type Refund,
  refundScopeOfCharge,
  STRIPE_EVENT,
} from './lib.ts';
import { afterFailures, askAgain, fullRefundStands, sameSecond, unproven } from './refund_timing.ts';
import { reopenUnmatchedRefund, settleUnmatchedRefund } from './unmatched.ts';

/// Paid-event refund coupling (P2). A charge.refunded for a paid event order
/// (resolved by payment intent): CAS the order paid->refunded, stamp
/// refunded_at, and DELETE the buyer's going seat so the freed mat is
/// available for waitlist promotion (the enforce_event_capacity machinery
/// promotes a waitlisted attendee when a going row is removed). The webhook
/// stays the sole, idempotent status writer: a replayed charge.refunded finds
/// the order already `refunded` (orderStatusTransition -> null) and no-ops, so
/// it can't double-release a seat or double-promote the waitlist.
export async function handleOrderRefunded(
  service: DbClient,
  charge: Charge,
  refundedAt: Date | null,
  check: RefundCheck | null = null,
): Promise<Response> {
  const paymentIntent = charge.paymentIntentId;
  if (!paymentIntent) {
    return Response.json({ ok: true, skipped: 'missing_payment_intent' });
  }
  const found = await findOrder(service, paymentIntent, charge.metadata.order_id ?? null);
  if (found instanceof Response) return found;
  if (found === null) {
    // A payment on the unmatched list, or a refund of something else: 200, so
    // Stripe stops retrying.
    return await settleUnmatchedRefund(service, charge, refundedAt, check) ??
      Response.json({ ok: true, skipped: 'no_order_for_charge' });
  }
  const { order, recorded } = found;
  // Stripe emits charge.refunded for a PARTIAL refund too. A partial refund
  // keeps the registration: the buyer is still going, so the seat must not be
  // released to the waitlist.
  const scope = refundScopeOfCharge(charge);
  const nextStatus = orderStatusTransition(order.status, STRIPE_EVENT.chargeRefunded, scope);
  if (nextStatus === null) {
    // The delivery that made it `refunded` can have died before the seat was
    // released, so the retry releases it.
    if (order.status === 'refunded' && scope === 'full') {
      return await stampLaterRefund(service, 'event_orders', order, refundedAt) ??
        await releaseSeat(service, order.id);
    }
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  // CAS paid->refunded (compound match on status='paid' makes the UPDATE the
  // CAS — a replayed delivery can't re-run the seat release).
  // CAS on the status we READ, not a hardcoded 'paid' — a completing refund
  // transitions from 'partially_refunded', and matching only 'paid' would make
  // the seat unreleasable once any partial refund had landed.
  const placed = nextStatus === 'refunded'
    ? await placeRefund(service, 'event_order_id', order, paymentIntent, refundedAt, check)
    : { bounced: false, at: refundedAt, retry: false };
  if (placed === 'failed') {
    return Response.json({ ok: false, error: 'refund_read_failed' }, { status: 500 });
  }
  const { bounced, at, retry } = placed;
  // Recorded already, but that delivery can have died before the seat went.
  if (bounced && order.status === 'refund_failed') {
    const failed = await stampLaterRefund(service, 'event_orders', order, at);
    if (failed) return failed;
    const released = await releaseSeat(service, order.id);
    return retry ? askAgain() : released;
  }
  const now = new Date().toISOString();
  const { data: updated, error: updErr } = await service
    .from('event_orders')
    .update({
      status: bounced ? 'refund_failed' : nextStatus,
      refunded_at: at?.toISOString() ?? now,
      ...(recorded ? {} : { stripe_payment_intent_id: paymentIntent, paid_at: now }),
    })
    .eq('id', order.id)
    .eq('status', order.status)
    .select('id')
    .maybeSingle();
  if (updErr) {
    console.error('order refund update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  }
  if (!updated) {
    // Something else moved it: the completion of this very payment, or another
    // refund. The retry reads where it is now, and a refund already recorded
    // does nothing twice.
    return Response.json({ ok: false, error: 'order_changed' }, { status: 500 });
  }

  if (nextStatus === 'partially_refunded') {
    // Money came back but the registration stands — keep the seat.
    return Response.json({
      ok: true,
      order_partially_refunded: true,
      order_id: order.id,
    });
  }

  const released = await releaseSeat(service, order.id);
  return retry ? askAgain() : released;
}

/// Whether the bank sent this refund back before we heard it was made. Stripe
/// does not order its events, and a `charge.refunded` whose first delivery died
/// is sent again for days: read late, it would call money returned that is not.
/// The refund's own record says when it failed. A refund made after
/// that is a new one, paid back by a person, and counts. `at` is when to say the
/// refund was made; `retry` asks for another delivery because Stripe did not
/// settle a tie (refund_timing.ts).
export async function placeRefund(
  service: DbClient,
  parent: 'event_order_id' | 'donation_id',
  row: { id: string; amount_cents: number },
  paymentIntent: string,
  refundedAt: Date | null,
  check: RefundCheck | null,
): Promise<{ bounced: boolean; at: Date | null; retry: boolean } | 'failed'> {
  const { data, error } = await service
    .from('payment_refunds')
    .select('status, amount_cents, failed_at, updated_at')
    .eq(parent, row.id);
  if (error) {
    console.error('refund record read failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  const failures = (data ?? []).filter((r) => r.status === 'failed' || r.status === 'canceled');
  if (refundedAt === null) {
    return { bounced: failures.some((r) => r.amount_cents >= row.amount_cents), at: null, retry: false };
  }
  // A part that came back after the full refund is missing from it too.
  const made = refundedAt.getTime();
  const times = failures.map((r) => Date.parse(r.failed_at ?? r.updated_at));
  const tied = times.filter((t) => sameSecond(t, made));
  if (times.some((t) => t > made && !sameSecond(t, made))) return { bounced: true, at: refundedAt, retry: false };
  if (tied.length === 0) return { bounced: false, at: refundedAt, retry: false };
  const proof = await fullRefundStands(check, paymentIntent);
  return proof === 'stands'
    ? { bounced: false, at: afterFailures([...tied, made]), retry: false }
    : { bounced: true, at: refundedAt, retry: proof === 'no_answer' };
}

/// Whether the failure of this refund is old news: the money went back again
/// after it. One failed refund sends several events, for weeks, and the last of
/// them must not reopen a payment the next refund closed. Both times are
/// Stripe's; the first event of a failure is the one its record keeps. `set` is
/// what a tie makes of the refund's time, and goes on the row either way: an
/// erasure copies only the failures that time is later than.
export async function refundReplaced(
  service: DbClient,
  refund: Refund & { paymentIntentId: string },
  failedAt: Date | null,
  refundedAt: string | null,
  check: RefundCheck | null,
): Promise<{ replaced: boolean; set: { refunded_at?: string }; retry: boolean } | 'failed'> {
  const news = { replaced: false, set: {}, retry: false };
  if (refund.id === null || refundedAt === null) return news;
  const { data, error } = await service
    .from('payment_refunds')
    .select('failed_at')
    .eq('stripe_refund_id', refund.id)
    .maybeSingle();
  if (error) {
    console.error('refund record read failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  const at = data?.failed_at ? Date.parse(data.failed_at) : failedAt?.getTime();
  if (at === undefined) return news;
  const made = Date.parse(refundedAt);
  if (!sameSecond(at, made)) return { ...news, replaced: at < made };
  const proof = await fullRefundStands(check, refund.paymentIntentId);
  return {
    replaced: proof === 'stands',
    set: { refunded_at: proof === 'stands' ? afterFailures([at, made]).toISOString() : unproven(refundedAt) },
    retry: proof === 'no_answer',
  };
}

/// Whether a payment listed as sent back is back after all. Stripe can send a later
/// event about a failed refund before the first one, and a refund made in between
/// then looks older than the failure. The first event corrects the time in the
/// refund's record, so ask again: a full refund made after everything that failed
/// stands (decisions § 3431).
export async function closeReplacedFailure(
  service: DbClient,
  table: 'event_orders' | 'donations',
  row: { id: string; status: string; refunded_at: string | null },
  paymentIntent: string,
  check: RefundCheck | null,
): Promise<Response | null> {
  if (row.status !== 'refund_failed' || row.refunded_at === null) return null;
  const refundedAt = Date.parse(row.refunded_at);
  const { data, error } = await service
    .from('payment_refunds')
    .select('status, failed_at, updated_at')
    .eq(table === 'donations' ? 'donation_id' : 'event_order_id', row.id);
  if (error) {
    console.error('refund record read failed (code):', error?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'refund_read_failed' }, { status: 500 });
  }
  const failures = (data ?? []).filter((r) => r.status === 'failed' || r.status === 'canceled');
  const times = failures.map((r) => Date.parse(r.failed_at ?? r.updated_at));
  if (times.length === 0 || times.some((t) => t > refundedAt && !sameSecond(t, refundedAt))) return null;
  const tied = times.filter((t) => sameSecond(t, refundedAt));
  const proof = tied.length > 0 ? await fullRefundStands(check, paymentIntent) : null;
  if (proof === 'no_answer') return askAgain();
  if (proof === 'unproven') return null;
  const { data: updated, error: updErr } = await service
    .from(table)
    .update({ status: 'refunded', ...(proof ? { refunded_at: afterFailures([...tied, refundedAt]).toISOString() } : {}) })
    .eq('id', row.id)
    .eq('status', 'refund_failed')
    .eq('refunded_at', row.refunded_at)
    .select('id')
    .maybeSingle();
  if (!updErr && updated) return Response.json({ ok: true, skipped: 'refund_replaced' });
  console.error('replaced refund failure update failed (code):', updErr?.code ?? 'moved');
  return Response.json({ ok: false, error: 'refund_update_failed' }, { status: 500 });
}

export const laterTime = (set: { refunded_at?: string }) => set.refunded_at ? new Date(set.refunded_at) : null;

/// A second full refund of one payment: the first came back, and we hear of that
/// last. The status is right already and only the time moves, so that
/// `refundReplaced` and `closeReplacedFailure` can tell the old failure from a new
/// one. Null to carry on.
export async function stampLaterRefund(
  service: DbClient,
  table: 'event_orders' | 'donations',
  row: { id: string; status: string; refunded_at: string | null },
  refundedAt: Date | null,
): Promise<Response | null> {
  if (refundedAt === null || row.refunded_at === null || refundedAt.getTime() <= Date.parse(row.refunded_at)) return null;
  const { data, error } = await service
    .from(table)
    .update({ refunded_at: refundedAt.toISOString() })
    .eq('id', row.id)
    .eq('status', row.status)
    .select('id')
    .maybeSingle();
  if (!error && data) return null;
  console.error('later refund stamp failed (code):', error?.code ?? 'moved');
  return Response.json({ ok: false, error: 'refund_stamp_failed' }, { status: 500 });
}

interface RefundedOrder {
  id: string;
  status: string;
  amount_cents: number;
  stripe_payment_intent_id: string | null;
  refunded_at: string | null;
}

/// The order a charge paid for, null when its order is gone or keeps another
/// payment, or the response that ends the delivery. By the
/// payment on the order first. An order with none has not had its completion
/// delivered yet (Stripe does not order its events), and is found by the id
/// checkout put on the payment (decisions § 3406).
async function findOrder(
  service: DbClient,
  paymentIntent: string,
  orderId: string | null,
): Promise<Response | { order: RefundedOrder; recorded: boolean } | null> {
  const orders = () => service.from('event_orders').select('id, status, amount_cents, stripe_payment_intent_id, refunded_at');
  const failed = (code: string | undefined) => {
    console.error('order refund read failed (code):', code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
  };

  const { data: paid, error: paidErr } = await orders()
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (paidErr) return failed(paidErr.code);
  if (paid) return { order: paid, recorded: true };

  if (orderId === null) return null;
  const { data: named, error: namedErr } = await orders().eq('id', orderId).maybeSingle();
  if (namedErr) return failed(namedErr.code);
  if (!named) return null;
  const kept = named.stripe_payment_intent_id;
  if (kept !== null && kept !== paymentIntent) return null;
  return { order: named, recorded: kept !== null };
}

/// Delete the seat THIS order bought, whatever date it is on: the event can
/// have moved since the order was read. Deleting a going row frees the place
/// and promotes the waitlist. A failure is a 500, and the retry comes back
/// through the `refunded` branch above.
async function releaseSeat(service: DbClient, orderId: string): Promise<Response> {
  // A waitlisted row is a place in the queue, not the seat the order paid for:
  // it stays, without the order (decisions § 3422).
  const kept = await service
    .from('event_attendees')
    .update({ order_id: null })
    .eq('order_id', orderId)
    .eq('status', 'waitlisted');
  const { error } = kept.error
    ? kept
    : await service.from('event_attendees').delete().eq('order_id', orderId);
  if (error) {
    console.error('seat release after refund failed (code):', error?.code ?? 'unknown', 'order:', orderId);
    return Response.json({ ok: false, error: 'seat_release_failed' }, { status: 500 });
  }
  return Response.json({ ok: true, order_refunded: true, order_id: orderId });
}

/// A refund the bank sent back, on the event-order ledger.
///
/// The seat is deliberately left alone. `handleOrderRefunded` deleted the
/// buyer's `going` row when the refund was created, and `promote_event_waitlist`
/// may already have given the mat to the next person — so re-seating here would
/// either oversell the class or take a seat back off someone who has since been
/// told they are in. It would also be answering a question nobody asked: the
/// buyer cancelled, they want their money, and Stripe's own guidance for a
/// failed refund is to "arrange an alternative way to provide your customer
/// with a refund". `refund_failed` is that worklist. decisions § 789.
export async function handleOrderRefundReversed(
  service: DbClient,
  refund: Refund,
  failedAt: Date | null,
  check: RefundCheck | null = null,
): Promise<Response> {
  const paymentIntent = refund.paymentIntentId;
  if (!paymentIntent) {
    return Response.json({ ok: true, skipped: 'missing_payment_intent' });
  }
  const { data: order, error: readErr } = await service
    .from('event_orders')
    .select('id, status, buyer_user_id, refunded_at')
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (readErr) {
    console.error('order refund-reversal read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
  }
  if (!order) {
    // A refund of a payment on the unmatched list, or of something else. 200
    // so Stripe stops retrying.
    return await reopenUnmatchedRefund(service, refund, failedAt, check) ??
      Response.json({ ok: true, skipped: 'no_order_for_refund' });
  }

  const nextStatus = orderStatusTransition(order.status, STRIPE_EVENT.refundFailed);
  if (nextStatus === null) {
    const closed = await closeReplacedFailure(service, 'event_orders', order, paymentIntent, check);
    if (closed) return closed;
    // A failed PARTIAL refund lands here. `partially_refunded` still backs the
    // seat and still lets the buyer cancel (20270522_001), and this failure
    // cost them neither — so the status stays, and payment_problems lists the
    // refund's own row as `part_refund_returned` (decisions § 3431).
    console.error(
      'refund reversal on an order that is not fully refunded; reconcile by hand. order:',
      order.id,
      'status:',
      order.status,
      'refund:',
      refund.id ?? 'unknown',
    );
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  const replaced = await refundReplaced(service, { ...refund, paymentIntentId: paymentIntent }, failedAt, order.refunded_at, check);
  if (replaced === 'failed') {
    return Response.json({ ok: false, error: 'refund_read_failed' }, { status: 500 });
  }
  if (replaced.replaced) {
    return await stampLaterRefund(service, 'event_orders', order, laterTime(replaced.set)) ??
      Response.json({ ok: true, skipped: 'refund_replaced' });
  }

  // CAS on the status we READ — a replayed delivery finds `refund_failed` and
  // gets null from the table above, so this cannot double-apply.
  const { data: updated, error: updErr } = await service
    .from('event_orders')
    .update({ status: nextStatus, ...replaced.set })
    .eq('id', order.id)
    .eq('status', order.status)
    .select('id')
    .maybeSingle();
  if (updErr) {
    console.error('order refund-reversal update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  }
  if (!updated) {
    // It moved or was deleted since the read. The retry finds where it is now:
    // failed already, or the record its deletion left.
    return Response.json({ ok: false, error: 'order_changed' }, { status: 500 });
  }
  console.error(
    'REFUND FAILED: buyer has neither the seat nor the money, and is owed a payout. order:',
    order.id,
    'buyer:',
    order.buyer_user_id,
    'refund:',
    refund.id ?? 'unknown',
    'reason:',
    refund.failureReason ?? 'unknown',
  );
  if (replaced.retry) return askAgain();
  return Response.json({ ok: true, order_refund_failed: true, order_id: order.id });
}
