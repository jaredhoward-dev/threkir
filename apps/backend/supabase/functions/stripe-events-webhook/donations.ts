/// The donation arms of `stripe-events-webhook` that follow a payment: paid,
/// not paid, refunded (docs/features/fundraising.md).
///
/// Its own module, like completed.ts, so a test can drive it with a fake
/// database client.

import type { DbClient } from '../_shared/database.ts';
import {
  type Charge,
  type CheckoutSession,
  donationIdFromSession,
  donationStatusTransition,
  isPaymentSettled,
  refundedCentsOfCharge,
  refundScopeOfCharge,
  STRIPE_EVENT,
} from './lib.ts';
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

  const elsewhere = takenElsewhere(session.metadata, refunds.environment);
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
    service.from('donations').select('id, status, amount_cents, stripe_payment_intent_id');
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
  const now = new Date().toISOString();
  const { data: updated, error: updErr } = await service
    .from('donations')
    .update({
      status: nextStatus,
      refunded_cents: refundedCents,
      refunded_at: now,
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
    // A completion of this payment landed in between: the retry records the
    // refund on the paid row.
    if (donation.stripe_payment_intent_id === null) {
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
  return Response.json({ ok: true, donation_refunded: true, donation_id: donation.id });
}
