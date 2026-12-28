/// The seat confirm arm of `stripe-events-webhook`:
/// `checkout.session.completed` and `checkout.session.async_payment_succeeded`
/// for an event order (club_events.md slice P1; decisions § 1833, § 1839).
///
/// Its own module so a deno test can drive every branch against a fake
/// database client and a fake refund transport: the settlement gate, the
/// `pending -> paid` CAS, the cancelled-occurrence reads on both sides of it,
/// the refund that branch issues, the capacity recheck and the seat. index.ts
/// passes the real Stripe key and `stripeRestRefunds`; nothing here reads
/// the environment or reaches the network.
///
/// Keep this file free of a value import of Stripe, for the reason
/// events-cancel/refund.ts gives: the webhook bundles it.

import type { DbClient } from '../_shared/database.ts';
import { capacityDecision } from '../events-checkout/lib.ts';
import {
  markRefundOwed,
  type RefundableOrder,
  refundOrder,
  type UnseatedReason,
} from '../events-cancel/refund.ts';
import {
  attendeeRowFromSession,
  type CheckoutSession,
  isPaymentSettled,
  orderStatusTransition,
} from './lib.ts';
import { type RefundDeps, returnUnmatchedPayment, takenElsewhere } from './unmatched.ts';

export async function handleCompleted(
  service: DbClient,
  session: CheckoutSession,
  eventType: string,
  refunds: RefundDeps,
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

  const elsewhere = takenElsewhere(session.metadata, refunds.environments);
  if (elsewhere) return elsewhere;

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
  const paymentIntent = session.paymentIntentId;
  // The buyer erased their account, or the club its event, while this payment was
  // on its way, and the order went too: before this read, or at any step after it.
  // Nobody can be seated, so the money goes back, if it was paid to us.
  const orderGone = async () => {
    if (paymentIntent === null) {
      console.error('checkout.session.completed for unknown order, no payment');
      return Response.json({ ok: true, skipped: 'unknown_order' });
    }
    return await returnUnmatchedPayment(
      service,
      session,
      { paymentIntent, subject: attendee.order_id },
      refunds,
      'unknown_order',
    );
  };
  if (!order) return await orderGone();
  const deps: SeatDeps = { ...refunds, orderGone };

  const secondPayment = (paid: string) =>
    returnUnmatchedPayment(service, session, { paymentIntent: paid, subject: order.id }, refunds, 'second_payment');
  if (isSecondPayment(order.stripe_payment_intent_id, paymentIntent)) return await secondPayment(paymentIntent);

  if (isSeatBearing(order.status)) {
    return await resumePaidOrder(service, order, paymentIntent, deps);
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
    if (isSecondPayment(kept, paymentIntent)) return await secondPayment(paymentIntent);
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
  }, deps, cancelled !== null);
}

/// The two statuses whose money the host holds and whose buyer is owed a seat.
function isSeatBearing(status: string): boolean {
  return status === 'paid' || status === 'partially_refunded';
}

function isSecondPayment(kept: string | null, arrived: string | null): arrived is string {
  return kept !== null && arrived !== null && kept !== arrived;
}

/// What seating an order needs besides the refunds: the answer for an order that
/// is deleted under it.
interface SeatDeps extends RefundDeps {
  orderGone: () => Promise<Response>;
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
  refunds: SeatDeps,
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
    return await stampSeated(service, order.id) ?? Response.json({ ok: true, skipped: 'no_transition' });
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
    return await refundUnseated(service, refundable(paid), refunds, FULL);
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
  refunds: SeatDeps,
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
    if (outcome === 'full' || outcome === 'already_paid') {
      if (outcome === 'full' && !await leaveInQueue(service, order.id)) {
        return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
      }
      return await refundUnseated(service, refundable(order), refunds, outcome === 'full' ? FULL : ALREADY_PAID);
    }

    const { data: now, error: nowErr } = await service
      .from('event_orders')
      .select('status, instance_start, refund_initiated_at')
      .eq('id', order.id)
      .maybeSingle();
    if (nowErr) {
      console.error('order re-read after seat failure failed (code):', nowErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
    if (!now) return await refunds.orderGone();
    if (!isSeatBearing(now.status)) {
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
/// when the database would not write the row, or why no attempt can help: the
/// class is full, or another paid order holds this buyer's seat.
async function writeSeat(
  service: DbClient,
  order: PaidOrder,
  instanceStart: string,
): Promise<Response | 'refused' | 'full' | 'already_paid'> {
  // The buyer's own row on this date. One already `going` holds a place, which
  // the class being full or over-full does not take away: enforce_event_capacity
  // keeps it too (decisions § 3458, § 3470). One on the waitlist is taken over by
  // the upsert below, and a buyer who then loses the seat keeps that place. A
  // failed read says neither, so Stripe asks again.
  const { data: before, error: beforeErr } = await service
    .from('event_attendees')
    .select('status')
    .eq('event_id', order.event_id)
    .eq('instance_start', instanceStart)
    .eq('user_id', order.buyer_user_id)
    .maybeSingle();
  if (beforeErr) {
    console.error('own place read failed (code):', beforeErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
  }

  // Confirm-time capacity recheck against the event's hard cap.
  const { data: event } = await service
    .from('events')
    .select('capacity')
    .eq('id', order.event_id)
    .maybeSingle();
  const capacity = event?.capacity ?? null;

  if (capacity !== null && before?.status !== 'going') {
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
      return 'full';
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
    if (seatErr.message === 'event_seat_already_paid') return 'already_paid';
    console.error('attendee seat failed (code):', seatErr?.code ?? 'unknown');
    return 'refused';
  }

  // The buyer paid but the capacity trigger demoted them: they lost the last
  // seat to a concurrent paid order the recheck couldn't see. Somebody who was
  // on the waitlist stays on it, at the place they had (decisions § 3422).
  // Anybody else never asked to queue, so the row is taken back. Either way a
  // place that opened in between has been given to them by the trigger, and then
  // neither write finds a waitlisted row.
  if (seated?.status === 'waitlisted') {
    const queued = before?.status === 'waitlisted';
    const { data: removed, error: removeErr } = await (queued
      ? service.from('event_attendees').update({ order_id: null })
      : service.from('event_attendees').delete())
      .eq('order_id', order.id)
      .eq('status', 'waitlisted')
      .select('status');
    if (removeErr) {
      console.error('demoted seat removal failed (code):', removeErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'seat_failed' }, { status: 500 });
    }
    if ((removed ?? []).length > 0) return 'full';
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

  return await stampSeated(service, order.id) ??
    Response.json({ ok: true, seated: true, order_id: order.id });
}

/// Take the order off a waitlisted row, so its refund cannot take the place
/// with it (refunded.ts deletes the row an order paid for). Only a delivery that
/// died between the demotion and its undoing leaves one.
async function leaveInQueue(service: DbClient, orderId: string): Promise<boolean> {
  const { error } = await service
    .from('event_attendees')
    .update({ order_id: null })
    .eq('order_id', orderId)
    .eq('status', 'waitlisted');
  if (error) console.error('waitlist place keep failed (code):', error?.code ?? 'unknown', 'order:', orderId);
  return !error;
}

/// Note that the order bought its seat. `payment_problems` lists a paid order
/// with neither this nor a seat once Stripe has stopped retrying, so a buyer who
/// later removes themselves from the event is not taken for one, and an erasure
/// gives back a payment that never had one. So a stamp that does not land is a
/// 500: the retry finds the seat and writes it.
async function stampSeated(service: DbClient, orderId: string): Promise<Response | null> {
  const { error } = await service
    .from('event_orders')
    .update({ seated_at: new Date().toISOString() })
    .eq('id', orderId)
    .is('seated_at', null);
  if (!error) return null;
  console.error('seated stamp failed (code):', error?.code ?? 'unknown', 'order:', orderId);
  return Response.json({ ok: false, error: 'seated_stamp_failed' }, { status: 500 });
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

interface Unseated {
  /// Stored on the order: the buyer is told this one.
  reason: UnseatedReason;
  log: string;
  body: Record<string, true>;
}

const CANCELLED: Unseated = {
  reason: 'called_off',
  log: 'CANCELLED OCCURRENCE',
  body: { occurrence_cancelled: true },
};

const FULL: Unseated = { reason: 'full', log: 'OVERSOLD', body: { oversold: true } };

const ALREADY_PAID: Unseated = { reason: 'already_paid', log: 'ALREADY PAID', body: { oversold: true } };

/// Refund a paid order that gets no seat through the same `refundOrder` as
/// `events-cancel`, over the SDK-free transport. A refund that fails is still a
/// 200: the order is marked `refund_owed_at` first, which bars it from every
/// seat and keeps it on the sweep's worklist even if a called-off date is put
/// back on (decisions § 3406). Only a mark that did not land is a 500, because
/// then nothing but Stripe's retry remembers it. An order deleted in between goes
/// down the way of a payment that never had one.
async function refundUnseated(
  service: DbClient,
  order: RefundableOrder,
  refunds: SeatDeps,
  reason: Unseated,
): Promise<Response> {
  const answer = (refund: string) =>
    Response.json({ ok: true, ...reason.body, refund, order_id: order.id });
  const unmarked = () => Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  const stripeSecretKey = refunds.stripeSecretKey;
  if (!stripeSecretKey) {
    const mark = await markRefundOwed(service, order.id, reason.reason);
    if (mark === 'gone') return await refunds.orderGone();
    if (mark === 'failed') return unmarked();
    if (mark === 'refunded') return answer('already_refunded');
    console.error(
      `${reason.log}: paid order seats no slot and Stripe is unset; refund owed. order:`,
      order.id,
    );
    return answer('owed');
  }
  const result = await refundOrder(refunds.transport(stripeSecretKey), service, order, reason.reason);
  if (result.code === 'order_gone') return await refunds.orderGone();
  if (result.code === 'owed_mark_failed') return unmarked();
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
