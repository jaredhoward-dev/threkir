/// `charge.refunded` on an event order: the status, then the seat.
///
/// Its own module, like completed.ts, so a test can drive it with a fake
/// database client.

import type { DbClient } from '../_shared/database.ts';
import {
  type Charge,
  orderStatusTransition,
  refundScopeOfCharge,
  STRIPE_EVENT,
} from './lib.ts';
import { settleUnmatchedRefund } from './unmatched.ts';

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
    return await settleUnmatchedRefund(service, charge) ??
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
    if (order.status === 'refunded' && scope === 'full') return await releaseSeat(service, order.id);
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  // CAS paid->refunded (compound match on status='paid' makes the UPDATE the
  // CAS — a replayed delivery can't re-run the seat release).
  // CAS on the status we READ, not a hardcoded 'paid' — a completing refund
  // transitions from 'partially_refunded', and matching only 'paid' would make
  // the seat unreleasable once any partial refund had landed.
  const now = new Date().toISOString();
  const { data: updated, error: updErr } = await service
    .from('event_orders')
    .update({
      status: nextStatus,
      refunded_at: now,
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

  return await releaseSeat(service, order.id);
}

interface RefundedOrder {
  id: string;
  status: string;
  stripe_payment_intent_id: string | null;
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
  const orders = () => service.from('event_orders').select('id, status, stripe_payment_intent_id');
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
