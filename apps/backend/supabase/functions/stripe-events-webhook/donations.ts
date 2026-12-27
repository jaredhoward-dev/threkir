/// The donation arms of `stripe-events-webhook` that follow a payment: paid,
/// not paid, refunded (docs/features/fundraising.md).
///
/// Its own module, like completed.ts, so a test can drive it with a fake
/// database client.

import type { DbClient } from '../_shared/database.ts';
import type { RefundCheck } from '../events-cancel/refund.ts';
import {
  type Charge,
  type CheckoutSession,
  donationIdFromSession,
  donationStatusTransition,
  isPaymentSettled,
  type Refund,
  refundedCentsOfCharge,
  refundScopeOfCharge,
  STRIPE_EVENT,
} from './lib.ts';
import { askAgain } from './refund_timing.ts';
import { closeReplacedFailure, laterTime, placeRefund, refundReplaced, stampLaterRefund } from './refunded.ts';
import { type RefundDeps, returnUnmatchedPayment, takenElsewhere } from './unmatched.ts';

export async function handleDonationCompleted(
  service: DbClient,
  session: CheckoutSession,
  eventType: string,
  refunds: RefundDeps,
): Promise<Response> {
  if (!isPaymentSettled(session.paymentStatus)) {
    // A delayed-notification method: the Session completed, the money has not
    // arrived. Recording the donation as paid here would put it on the
    // charity's thermometer before it exists, and if the payment then fails
    // nothing takes it back off.
    console.error(
      'donation checkout session completed unpaid; awaiting async outcome. payment_status:',
      session.paymentStatus ?? 'absent',
    );
    return Response.json({ ok: true, skipped: 'payment_not_settled' });
  }

  const elsewhere = takenElsewhere(session.metadata, refunds.environments);
  if (elsewhere) return elsewhere;

  const donationId = donationIdFromSession(session);
  if (!donationId) {
    console.error('donation checkout.session.completed missing donation_id');
    return Response.json({ ok: true, skipped: 'missing_metadata' });
  }

  const { data: donation, error: readErr } = await service
    .from('donations')
    .select('id, status')
    .eq('id', donationId)
    .maybeSingle();
  if (readErr) {
    console.error('donation read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_read_failed' }, { status: 500 });
  }
  if (!donation) {
    // The page's owner erased their account while the donor was paying, and the
    // donation went with it. There is no charity page left to credit, so the
    // donor gets the money back.
    if (session.paymentIntentId === null) {
      console.error('donation checkout.session.completed for unknown donation, no payment');
      return Response.json({ ok: true, skipped: 'unknown_donation' });
    }
    return await returnUnmatchedPayment(
      service,
      session,
      { paymentIntent: session.paymentIntentId, subject: donationId },
      refunds,
      'unknown_donation',
    );
  }

  if (donationStatusTransition(donation.status, eventType) === null) {
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  const paymentIntent = session.paymentIntentId;

  // Matching the status we read makes the UPDATE itself the CAS — a replayed
  // delivery can't double-count.
  const { data: updated, error: updErr } = await service
    .from('donations')
    .update({
      status: 'paid',
      paid_at: new Date().toISOString(),
      stripe_payment_intent_id: paymentIntent,
    })
    .eq('id', donationId)
    .eq('status', donation.status)
    .select('id')
    .maybeSingle();
  if (updErr) {
    console.error('donation paid update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_update_failed' }, { status: 500 });
  }
  if (!updated) {
    // It moved since the read: the session's expiry, or a refund of this very
    // payment. The retry reads where it is now.
    return Response.json({ ok: false, error: 'donation_changed' }, { status: 500 });
  }
  return Response.json({ ok: true, donation_paid: true, donation_id: donationId });
}

export async function handleDonationNotPaid(
  service: DbClient,
  session: CheckoutSession,
  eventType: string,
): Promise<Response> {
  const donationId = donationIdFromSession(session);
  if (!donationId) {
    return Response.json({ ok: true, skipped: 'missing_donation_id' });
  }
  const { data: donation, error: readErr } = await service
    .from('donations')
    .select('status')
    .eq('id', donationId)
    .maybeSingle();
  if (readErr) {
    // A failed read is not "no such donation". Reporting 200 here closed the
    // delivery for good and left the donation `pending` forever, because
    // nothing sweeps a lapsed donation reservation.
    console.error('donation expiry read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_read_failed' }, { status: 500 });
  }
  if (!donation) {
    return Response.json({ ok: true, skipped: 'unknown_donation' });
  }
  const next = donationStatusTransition(donation.status, eventType);
  if (next === null) {
    return Response.json({ ok: true, skipped: 'no_transition' });
  }
  const { error: updErr } = await service
    .from('donations')
    .update({ status: next })
    .eq('id', donationId)
    .eq('status', 'pending');
  if (updErr) {
    console.error('donation cancel update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_update_failed' }, { status: 500 });
  }
  return Response.json({ ok: true, donation_status: next });
}

/// Returns a Response when the charge IS a donation (handled, terminally),
/// or `null` when the charge is not a donation — the dispatcher then falls
/// through to handleOrderRefunded. (A missing payment_intent is a donation-
/// ledger no-op AND an event-ledger no-op, so it's terminal here too.)
export async function handleDonationRefunded(
  service: DbClient,
  charge: Charge,
  refundedAt: Date | null,
  check: RefundCheck | null = null,
): Promise<Response | null> {
  // A charge.refunded object carries the payment_intent; resolve the donation
  // through stripe_payment_intent_id (set when the donation was marked paid).
  const paymentIntent = charge.paymentIntentId;
  if (!paymentIntent) {
    return Response.json({ ok: true, skipped: 'missing_payment_intent' });
  }
  // Found by the payment, or by the id checkout put on it when the completion
  // that records the payment has not been delivered yet (decisions § 3406).
  const donations = () =>
    service.from('donations').select('id, status, amount_cents, stripe_payment_intent_id, refunded_at');
  const donationId = charge.metadata.donation_id ?? null;
  const byPayment = await donations().eq('stripe_payment_intent_id', paymentIntent).maybeSingle();
  const { data: donation, error: readErr } = byPayment.data || byPayment.error || donationId === null
    ? byPayment
    : await donations().eq('id', donationId).is('stripe_payment_intent_id', null).maybeSingle();
  if (readErr) {
    // A failed read is not "not a donation". Falling through on it handed the
    // charge to the event-order path, which found no order either and answered
    // 200 — so a transient database error looked to Stripe like a refund we had
    // processed, and no retry ever came.
    console.error('donation refund read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_read_failed' }, { status: 500 });
  }
  if (!donation) {
    // Not a donation charge — fall through to the paid-event refund path.
    return null;
  }
  const scope = refundScopeOfCharge(charge);
  const nextStatus = donationStatusTransition(donation.status, STRIPE_EVENT.chargeRefunded, scope);
  if (nextStatus === null) {
    if (donation.status === 'refunded' && scope === 'full') {
      const failed = await stampLaterRefund(service, 'donations', donation, refundedAt);
      if (failed) return failed;
    }
    return Response.json({ ok: true, skipped: 'no_transition' });
  }
  const refundedCents = refundedCentsOfCharge(charge, donation.amount_cents, scope);
  if (refundedCents === null) {
    // The charge reports no amount this column can hold. Recording the status
    // without the amount would state that money came back and then count all
    // of it as raised, which is the § 769 overstatement again.
    console.error(
      'donation refund carried no usable amount; nothing recorded. donation:',
      donation.id,
    );
    return Response.json({ ok: true, skipped: 'unreadable_refund_amount' });
  }

  // Compound CAS. `.eq('status', …)` is the status we READ, not a hardcoded
  // 'paid', so a completing refund can move a partially-refunded donation on.
  // `.lte('refunded_cents', …)` is the second half and it is what makes two
  // instalments order-insensitive: `amount_refunded` is a running total, so a
  // delivery carrying a SMALLER total than the ledger already holds is a stale
  // one and must not walk the figure back.
  const placed = nextStatus === 'refunded'
    ? await placeRefund(service, 'donation_id', donation, paymentIntent, refundedAt, check)
    : { bounced: false, at: refundedAt, retry: false };
  if (placed === 'failed') {
    return Response.json({ ok: false, error: 'refund_read_failed' }, { status: 500 });
  }
  const { bounced, at, retry } = placed;
  if (bounced && donation.status === 'refund_failed') {
    const failed = await stampLaterRefund(service, 'donations', donation, at);
    if (failed) return failed;
    if (retry) return askAgain();
    return Response.json({ ok: true, skipped: 'refund_failure_known' });
  }
  const now = new Date().toISOString();
  const { data: updated, error: updErr } = await service
    .from('donations')
    .update({
      status: bounced ? 'refund_failed' : nextStatus,
      refunded_cents: refundedCents,
      refunded_at: at?.toISOString() ?? now,
      ...(donation.stripe_payment_intent_id === null
        ? { stripe_payment_intent_id: paymentIntent, paid_at: now }
        : {}),
    })
    .eq('id', donation.id)
    .eq('status', donation.status)
    .lte('refunded_cents', refundedCents)
    .select('id')
    .maybeSingle();
  if (updErr) {
    console.error('donation refund update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_update_failed' }, { status: 500 });
  }
  if (!updated) {
    // A completion of this payment landed in between, or the row was moved or
    // erased under a full refund, whose total nothing on file can exceed: the
    // retry records the refund where the payment is now.
    if (donation.stripe_payment_intent_id === null || nextStatus === 'refunded') {
      return Response.json({ ok: false, error: 'donation_changed' }, { status: 500 });
    }
    // Either a concurrent delivery recorded it, or this one arrived out of
    // order carrying a smaller cumulative total than the ledger already holds.
    return Response.json({ ok: true, skipped: 'cas_lost' });
  }
  if (nextStatus === 'partially_refunded') {
    return Response.json({
      ok: true,
      donation_partially_refunded: true,
      donation_id: donation.id,
    });
  }
  if (retry) return askAgain();
  return Response.json({ ok: true, donation_refunded: true, donation_id: donation.id });
}

/// A refund the bank sent back, on the donation ledger. Mirrors
/// handleDonationRefunded's resolve-by-payment-intent + CAS shape, and returns
/// `null` when the charge is not a donation so the dispatcher falls through to
/// the event-order ledger.
///
/// `refunded_cents` is deliberately NOT walked back. It is Stripe's cumulative
/// `charge.amount_refunded` as last reported, and subtracting this refund's
/// amount from it would be arithmetic on a running total — the exact thing
/// § 769 avoided so an at-least-once redelivery cannot double-apply. On a
/// `refund_failed` row the figure reads as the amount that came back to us and
/// is owed to the donor, which is what an operator settling it needs.
export async function handleDonationRefundReversed(
  service: DbClient,
  refund: Refund,
  failedAt: Date | null,
  check: RefundCheck | null = null,
): Promise<Response | null> {
  const paymentIntent = refund.paymentIntentId;
  if (!paymentIntent) {
    return Response.json({ ok: true, skipped: 'missing_payment_intent' });
  }
  const { data: donation, error: readErr } = await service
    .from('donations')
    .select('id, status, refunded_at')
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (readErr) {
    // A failed read is not "not a donation" — falling through on it would hand
    // the refund to the order ledger, find no order either, and answer 200,
    // closing the delivery on the one event that says the money never left.
    console.error('donation refund-reversal read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_read_failed' }, { status: 500 });
  }
  if (!donation) return null;

  const nextStatus = donationStatusTransition(donation.status, STRIPE_EVENT.refundFailed);
  if (nextStatus === null) {
    const closed = await closeReplacedFailure(service, 'donations', donation, paymentIntent, check);
    if (closed) return closed;
    // Not a fully-refunded donation. A failed PARTIAL refund lands here: the
    // ledger keeps `partially_refunded`, which understates what the charity
    // raised rather than erasing the part that was never returned, and
    // payment_problems lists the refund's own row (decisions § 3431).
    console.error(
      'refund reversal on a donation that is not fully refunded; reconcile by hand. donation:',
      donation.id,
      'status:',
      donation.status,
      'refund:',
      refund.id ?? 'unknown',
    );
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  const replaced = await refundReplaced(service, { ...refund, paymentIntentId: paymentIntent }, failedAt, donation.refunded_at, check);
  if (replaced === 'failed') {
    return Response.json({ ok: false, error: 'refund_read_failed' }, { status: 500 });
  }
  if (replaced.replaced) {
    return await stampLaterRefund(service, 'donations', donation, laterTime(replaced.set)) ??
      Response.json({ ok: true, skipped: 'refund_replaced' });
  }

  const { data: updated, error: updErr } = await service
    .from('donations')
    .update({ status: nextStatus, ...replaced.set })
    .eq('id', donation.id)
    .eq('status', donation.status)
    .select('id')
    .maybeSingle();
  if (updErr) {
    console.error('donation refund-reversal update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_update_failed' }, { status: 500 });
  }
  if (!updated) {
    // It moved or was deleted since the read. The retry finds where it is now:
    // failed already, or the record its deletion left.
    return Response.json({ ok: false, error: 'donation_changed' }, { status: 500 });
  }
  console.error(
    'REFUND FAILED: donation money is still ours and the donor is owed it. donation:',
    donation.id,
    'refund:',
    refund.id ?? 'unknown',
    'reason:',
    refund.failureReason ?? 'unknown',
  );
  if (replaced.retry) return askAgain();
  return Response.json({ ok: true, donation_refund_failed: true, donation_id: donation.id });
}
