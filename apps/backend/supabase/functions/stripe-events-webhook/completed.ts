/// The seat confirm arm of `stripe-events-webhook`:
/// `checkout.session.completed` and `checkout.session.async_payment_succeeded`
/// for an event order (club_events.md slice P1; decisions § 1833, § 1839).
///
/// Its own module so a deno test can drive every branch against a fake
/// database client and a fake refund transport: the settlement gate, the
/// `pending -> paid` CAS, the cancelled-occurrence reads on both sides of it,
/// the refund that branch issues, the capacity recheck and the seat. index.ts
/// passes the real Stripe key and `stripeRestRefundCreator`; nothing here reads
/// the environment or reaches the network.
///
/// Keep this file free of a value import of Stripe, for the reason
/// events-cancel/refund.ts gives: the webhook bundles it.

import type { DbClient } from '../_shared/database.ts';
import { capacityDecision } from '../events-checkout/lib.ts';
import {
  type CreateRefund,
  type RefundableOrder,
  refundOrder,
  refundSecondPayment,
} from '../events-cancel/refund.ts';
import {
  attendeeRowFromSession,
  type CheckoutSession,
  isPaymentSettled,
  orderStatusTransition,
} from './lib.ts';

/// How a paid order on a cancelled occurrence is refunded: the Stripe key
/// (null when unset, which leaves the refund owed) and the transport built
/// from it.
export interface CancelledOccurrenceRefunds {
  stripeSecretKey: string | null;
  transport: (stripeSecretKey: string) => CreateRefund;
}

export async function handleCompleted(
  service: DbClient,
  session: CheckoutSession,
  eventType: string,
  refunds: CancelledOccurrenceRefunds,
): Promise<Response> {
  if (!isPaymentSettled(session.paymentStatus)) {
    // `checkout.session.completed` is not a payment. For a delayed-
    // notification method the money is still in flight and the outcome lands
    // days later as async_payment_succeeded / _failed. Seating here gives a
    // place away for money that may never arrive — and once seated there is
    // no event that takes it back, because the failure arm below transitions
    // out of `pending`, not out of `paid`.
    console.error(
      'checkout session completed unpaid; awaiting async outcome. payment_status:',
      session.paymentStatus ?? 'absent',
    );
    return Response.json({ ok: true, skipped: 'payment_not_settled' });
  }

  const attendee = attendeeRowFromSession(session);
  if (!attendee) {
    // No metadata to seat against — record + 200 so Stripe stops
    // retrying; logged for reconciliation.
    console.error('checkout.session.completed missing metadata');
    return Response.json({ ok: true, skipped: 'missing_metadata' });
  }

  // Resolve the order and CAS its status. Only pending->paid transitions.
  const { data: order, error: orderErr } = await service
    .from('event_orders')
    .select(
      'id, status, event_id, instance_start, buyer_user_id, stripe_payment_intent_id, refund_initiated_at, refund_owed_at',
    )
    .eq('id', attendee.order_id)
    .maybeSingle();
  if (orderErr) {
    console.error('order read failed (code):', orderErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
  }
  if (!order) {
    console.error('checkout.session.completed for unknown order');
    return Response.json({ ok: true, skipped: 'unknown_order' });
  }

  const paymentIntent = session.paymentIntentId;
  if (isSecondPayment(order.stripe_payment_intent_id, paymentIntent)) {
    return await returnSecondPayment(order.id, paymentIntent, refunds);
  }

  if (isSeatBearing(order.status)) {
    return await resumePaidOrder(service, order, paymentIntent, refunds);
  }

  const next = orderStatusTransition(order.status, eventType);
  if (next === null) {
    // Terminal — idempotent no-op.
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  // A host can call the occurrence off while this buyer is still on Stripe's
  // page: the cancel closes checkout and expires every session it can see, but
  // a payment already in flight completes anyway. Read it before any write so
  // a failed read retries cleanly.
  const { data: cancelled, error: cancelledErr } = await service
    .from('event_exceptions')
    .select('event_id')
    .eq('event_id', order.event_id)
    .eq('instance_start', order.instance_start)
    .maybeSingle();
  if (cancelledErr) {
    console.error('occurrence cancel read failed (code):', cancelledErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'occurrence_read_failed' }, { status: 500 });
  }

  // Mark the order paid. Matching the status we read makes the UPDATE itself a
  // CAS: two concurrent deliveries can't both flip it.
  const { data: updated, error: updErr } = await service
    .from('event_orders')
    .update({
      status: 'paid',
      paid_at: new Date().toISOString(),
      stripe_payment_intent_id: paymentIntent,
    })
    .eq('id', order.id)
    .eq('status', order.status)
    .select('id, status, instance_start')
    .maybeSingle();
  if (updErr) {
    console.error('order paid update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  }
  if (!updated) {
    const { data: winner, error: winnerErr } = await service
      .from('event_orders')
      .select('status, stripe_payment_intent_id')
      .eq('id', order.id)
      .maybeSingle();
    if (winnerErr) {
      console.error('order re-read after lost CAS failed (code):', winnerErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
    }
    const kept = winner?.stripe_payment_intent_id ?? null;
    if (isSecondPayment(kept, paymentIntent)) {
      return await returnSecondPayment(order.id, paymentIntent, refunds);
    }
    // Another delivery of this same payment has it, and answers for it.
    if (kept !== null) return Response.json({ ok: true, skipped: 'cas_lost' });
    // It moved without a payment: its session's expiry landed in between. The
    // retry reads the new status and starts from there.
    return Response.json({ ok: false, error: 'order_changed' }, { status: 500 });
  }

  return await seatPaidOrder(service, {
    id: order.id,
    event_id: order.event_id,
    buyer_user_id: order.buyer_user_id,
    // The occurrence is the order's, not the session's: an organiser who moved
    // the event while the buyer was paying took the order with it, and the
    // instant in Stripe's metadata is then a date the event no longer has.
    instance_start: updated.instance_start,
    status: 'paid',
    paymentIntent,
  }, refunds, cancelled !== null);
}

/// The two statuses whose money the host holds and whose buyer is owed a seat.
function isSeatBearing(status: string): boolean {
  return status === 'paid' || status === 'partially_refunded';
}

function isSecondPayment(kept: string | null, arrived: string | null): arrived is string {
  return kept !== null && arrived !== null && kept !== arrived;
}

/// The buyer paid two sessions of one order. The first payment is the order's;
/// this one buys nothing, so it goes straight back. Nothing records it but this
/// event, so anything short of done is a 500 and Stripe asks again.
async function returnSecondPayment(
  orderId: string,
  paymentIntent: string,
  refunds: CancelledOccurrenceRefunds,
): Promise<Response> {
  console.error('SECOND PAYMENT on one order; refunding it. order:', orderId);
  const result = refunds.stripeSecretKey
    ? await refundSecondPayment(refunds.transport(refunds.stripeSecretKey), orderId, paymentIntent)
    : null;
  if (result === null || result.outcome === 'failed') {
    return Response.json({ ok: false, error: 'second_payment_refund_failed' }, { status: 500 });
  }
  return Response.json({
    ok: true,
    second_payment: true,
    refund: result.outcome,
    order_id: orderId,
  });
}

interface PaidOrder {
  id: string;
  event_id: string;
  buyer_user_id: string;
  instance_start: string;
  status: string;
  paymentIntent: string | null;
}

/// A delivery that finds its order `paid` already. The order is marked paid
/// before the seat is written, so an earlier delivery that failed or died in
/// between left this one to finish: give the seat if the order has none
/// (decisions § 3386, § 3406). An order that has one, whatever the runner
/// answered since, is left alone. A `waitlisted` one is not a seat: it is the
/// capacity trigger's demotion, whose refund that delivery never reached.
async function resumePaidOrder(
  service: DbClient,
  order: {
    id: string;
    event_id: string;
    buyer_user_id: string;
    instance_start: string;
    status: string;
    stripe_payment_intent_id: string | null;
    refund_initiated_at: string | null;
    refund_owed_at: string | null;
  },
  paymentIntentId: string | null,
  refunds: CancelledOccurrenceRefunds,
): Promise<Response> {
  const { data: seat, error: seatErr } = await service
    .from('event_attendees')
    .select('status')
    .eq('event_id', order.event_id)
    .eq('user_id', order.buyer_user_id)
    .eq('order_id', order.id)
    .limit(1)
    .maybeSingle();
  if (seatErr) {
    console.error('seat read failed (code):', seatErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'seat_read_failed' }, { status: 500 });
  }
  if (seat && seat.status !== 'waitlisted') {
    return Response.json({ ok: true, skipped: 'no_transition' });
  }
  const paid: PaidOrder = {
    id: order.id,
    event_id: order.event_id,
    buyer_user_id: order.buyer_user_id,
    instance_start: order.instance_start,
    status: order.status,
    paymentIntent: order.stripe_payment_intent_id ?? paymentIntentId,
  };
  if (order.refund_owed_at !== null) {
    return await refundUnseated(service, refundable(paid), refunds, UNSEATABLE);
  }
  if (order.refund_initiated_at !== null) return refundInFlight();
  return await seatPaidOrder(service, paid, refunds, false);
}

const refundable = (order: PaidOrder): RefundableOrder => ({
  id: order.id,
  status: order.status,
  stripe_payment_intent_id: order.paymentIntent,
});

/// Somebody is refunding this order and it has no seat. If that lands the order
/// is `refunded`; if it fails the stamp is rolled back and the order needs a
/// seat after all. Which one is not known yet, so Stripe asks again.
function refundInFlight(): Response {
  return Response.json({ ok: false, error: 'refund_in_progress' }, { status: 500 });
}

/// Every edit of the event that lands mid-delivery costs one more attempt.
const SEAT_ATTEMPTS = 3;

/// Seat the buyer of a `paid` order on the date the order is for, or refund
/// them if that date is off. A seat the database refuses is tried again when
/// the order has moved since it was read: the edit that moved it is what made
/// the old date unseatable. Any other failure answers 500, and Stripe's retry
/// comes back through `resumePaidOrder`.
async function seatPaidOrder(
  service: DbClient,
  order: PaidOrder,
  refunds: CancelledOccurrenceRefunds,
  knownCancelled: boolean,
): Promise<Response> {
  let instanceStart = order.instance_start;
  for (let attempt = 1; ; attempt++) {
    // Ask again now that the order is `paid`. A host who calls the occurrence
    // off between the read before the CAS and the CAS met this order as
    // `pending`, could not expire a session that had already completed, and
    // refunded nothing; read only before the CAS, this delivery would then
    // seat the buyer on a class that is not happening. After the CAS the race
    // has no gap left: `events-cancel` records the exception BEFORE it reads
    // the orders, so a cancel this read misses reads this order as `paid` and
    // refunds it itself (decisions § 1839). A failed re-read does not unseat a
    // buyer whose class may well be on: it seats, and the reconciliation sweep
    // (`events-refund-sweep`) refunds any paid order on a cancelled
    // occurrence, whose `charge.refunded` then releases the seat.
    const cancelled = (attempt === 1 && knownCancelled) ||
      await recheckOccurrenceCancelled(service, {
        id: order.id,
        event_id: order.event_id,
        instance_start: instanceStart,
      });

    // The class is not happening: never seat, and give the money back the way
    // the host's own cancel would have (decisions § 1833). The order is `paid`
    // first because that is the truth — the money arrived — and because the
    // `charge.refunded` this refund produces transitions out of `paid`.
    if (cancelled) {
      return await refundUnseated(service, refundable(order), refunds, CANCELLED);
    }

    const outcome = await writeSeat(service, order, instanceStart);
    if (outcome instanceof Response) return outcome;
    if (outcome === 'unseatable') return await returnUnseatableOrder(service, order, refunds);

    const { data: now, error: nowErr } = await service
      .from('event_orders')
      .select('status, instance_start, refund_initiated_at')
      .eq('id', order.id)
      .maybeSingle();
    if (nowErr) {
      console.error('order re-read after seat failure failed (code):', nowErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
    if (!now || !isSeatBearing(now.status)) {
      return Response.json({ ok: true, skipped: 'order_no_longer_paid' });
    }
    if (now.refund_initiated_at !== null) return refundInFlight();
    const moved = Date.parse(now.instance_start) !== Date.parse(instanceStart);
    if (!moved || attempt >= SEAT_ATTEMPTS) {
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
    instanceStart = now.instance_start;
  }
}

/// One attempt at the seat: the response that ends the delivery, 'refused'
/// when the database would not write the row, or 'unseatable' when no attempt
/// can help: the class is full, or another paid order holds this buyer's seat.
async function writeSeat(
  service: DbClient,
  order: PaidOrder,
  instanceStart: string,
): Promise<Response | 'refused' | 'unseatable'> {
  // Confirm-time capacity recheck against the event's hard cap.
  const { data: event } = await service
    .from('events')
    .select('capacity')
    .eq('id', order.event_id)
    .maybeSingle();
  const capacity = event?.capacity ?? null;

  if (capacity !== null) {
    const { count: goingCount } = await service
      .from('event_attendees')
      .select('event_id', { count: 'exact', head: true })
      .eq('event_id', order.event_id)
      .eq('instance_start', instanceStart)
      .eq('status', 'going')
      .neq('user_id', order.buyer_user_id);
    // Best-effort fast path only. This recheck is NOT authoritative: it counts
    // only seated 'going' rows and holds no lock, so a competing paid order
    // that hasn't seated yet is invisible and N webhooks racing the last seat
    // all read 'available'. The advisory-locked enforce_event_capacity trigger
    // below is the real never-oversell guard; this just shortcuts the obvious
    // already-full case.
    if (capacityDecision(goingCount ?? 0, 0, capacity) === 'full') {
      return 'unseatable';
    }
  }

  // Seat the attendee (the paid order_id satisfies the
  // enforce_paid_order_for_priced_event trigger). Upsert on the PK so a
  // retry is idempotent. Read the PERSISTED status back: the advisory-locked
  // enforce_event_capacity BEFORE trigger silently rewrites NEW.status to
  // 'waitlisted' when the seat is over capacity (it demotes rather than
  // raising), and that trigger — not the lock-free recheck above — is the
  // authoritative guard. RETURNING reflects the BEFORE-trigger mutation.
  const { data: seated, error: seatErr } = await service
    .from('event_attendees')
    .upsert({
      event_id: order.event_id,
      user_id: order.buyer_user_id,
      instance_start: instanceStart,
      status: 'going',
      order_id: order.id,
    }, { onConflict: 'event_id,user_id,instance_start' })
    .select('status')
    .maybeSingle();
  if (seatErr) {
    if (seatErr.message === 'event_seat_already_paid') return 'unseatable';
    console.error('attendee seat failed (code):', seatErr?.code ?? 'unknown');
    return 'refused';
  }

  // The buyer paid but the capacity trigger demoted them: they lost the last
  // seat to a concurrent paid order the recheck couldn't see. Take the row back
  // before the money goes, unless a place opened in between and the trigger has
  // just given it to them.
  if (seated?.status === 'waitlisted') {
    const { data: removed, error: removeErr } = await service
      .from('event_attendees')
      .delete()
      .eq('order_id', order.id)
      .eq('status', 'waitlisted')
      .select('status');
    if (removeErr) {
      console.error('demoted seat removal failed (code):', removeErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
    if ((removed ?? []).length > 0) return 'unseatable';
    const { data: held, error: heldErr } = await service
      .from('event_attendees')
      .select('status')
      .eq('order_id', order.id)
      .limit(1)
      .maybeSingle();
    if (heldErr || !held) {
      console.error('demoted seat re-read failed (code):', heldErr?.code ?? 'absent');
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
  }

  return Response.json({ ok: true, seated: true, order_id: order.id });
}

/// This buyer can never be seated by this order, so the money goes back like a
/// called-off date's (decisions § 3406). It is marked owed first: from then on
/// the seat guard refuses the order, and the sweep retries the refund.
async function returnUnseatableOrder(
  service: DbClient,
  order: PaidOrder,
  refunds: CancelledOccurrenceRefunds,
): Promise<Response> {
  const { data: marked, error } = await service
    .from('event_orders')
    .update({ refund_owed_at: new Date().toISOString() })
    .eq('id', order.id)
    .eq('status', order.status)
    .select('id')
    .maybeSingle();
  if (error || !marked) {
    // A status that moved is a refund landing: the retry reads it.
    console.error('refund owed mark failed (code):', error?.code ?? 'status_moved', 'order:', order.id);
    return Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  }
  return await refundUnseated(service, refundable(order), refunds, UNSEATABLE);
}

/// The post-CAS cancellation read (decisions § 1839). A read error answers
/// "not cancelled" and is logged: the sweep refunds whatever this misses.
async function recheckOccurrenceCancelled(
  service: DbClient,
  order: { id: string; event_id: string; instance_start: string },
): Promise<boolean> {
  const { data, error } = await service
    .from('event_exceptions')
    .select('event_id')
    .eq('event_id', order.event_id)
    .eq('instance_start', order.instance_start)
    .maybeSingle();
  if (error) {
    console.error(
      'occurrence cancel re-read failed after paid; seating, the refund sweep is the backstop. code:',
      error?.code ?? 'unknown',
      'order:',
      order.id,
    );
    return false;
  }
  return data !== null;
}

interface UnseatedReason {
  log: string;
  body: Record<string, true>;
}

const CANCELLED: UnseatedReason = {
  log: 'CANCELLED OCCURRENCE',
  body: { occurrence_cancelled: true },
};

const UNSEATABLE: UnseatedReason = { log: 'OVERSOLD', body: { oversold: true } };

/// Refund a paid order that gets no seat through the same `refundOrder` as
/// `events-cancel`, over the SDK-free transport. Always a 200: the refund sweep
/// is what tries again, not Stripe. An order this cannot refund stays `paid`
/// with no `refund_initiated_at`, on a cancelled occurrence or marked
/// `refund_owed_at`, which is what `event_orders_owed_refund` lists.
async function refundUnseated(
  service: DbClient,
  order: RefundableOrder,
  refunds: CancelledOccurrenceRefunds,
  reason: UnseatedReason,
): Promise<Response> {
  const answer = (refund: string) =>
    Response.json({ ok: true, ...reason.body, refund, order_id: order.id });
  const stripeSecretKey = refunds.stripeSecretKey;
  if (!stripeSecretKey) {
    console.error(
      `${reason.log}: paid order seats no slot and Stripe is unset; refund owed. order:`,
      order.id,
    );
    return answer('owed');
  }
  const result = await refundOrder(refunds.transport(stripeSecretKey), service, order);
  if (result.outcome === 'failed') {
    console.error(
      `${reason.log}: paid order seats no slot and the refund failed; refund owed. code:`,
      result.code ?? 'unknown',
      'order:',
      order.id,
    );
    return answer('owed');
  }
  return answer(result.outcome);
}
