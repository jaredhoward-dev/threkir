/// Stripe Connect events webhook — the ONE idempotent writer of order
/// status (club_events.md slice P1).
///
/// Handles nine event types; everything else is 200-ignored:
///   checkout.session.completed -> only once `payment_status` says the money
///     arrived: CAS pending->paid, confirm-time capacity recheck, seat the
///     'going' attendee with order_id. If the host cancelled the occurrence
///     while the buyer was paying, seat nothing and refund through the shared
///     `refundOrder` (events-cancel/refund.ts), and the same when the class
///     filled or the buyer already holds a paid seat. A second payment on one
///     order, or one whose order or donation is gone, is listed in
///     unmatched_payments and refunded when this deployment took it
///     (unmatched.ts, decisions § 3406, § 3422).
///     completed.ts holds this arm, donations.ts the donation one.
///   checkout.session.async_payment_succeeded -> the same path, for the
///     delayed-notification methods whose money arrives days after the
///     Session completes.
///   checkout.session.async_payment_failed    -> CAS pending->failed; the
///     money never came, and no seat was ever issued for it. A payment that
///     settles after either of these two still makes the row paid.
///   checkout.session.expired   -> CAS pending->canceled, releasing the
///     soft reservation (the pending row stops counting toward capacity).
///   charge.refunded            -> CAS the donation or the order, releasing
///     the seat only on a full refund (refunded.ts for the order). One that
///     arrives before the completion finds its row by the id on the charge.
///   refund.failed / refund.updated / charge.refund.updated
///                              -> the refund-lifecycle trio. Stripe fires
///     charge.refunded when a refund is CREATED, so on a delayed rail the seat
///     is already released when the bank rejects it days later. Gated on the
///     refund's OWN status (`refundReversed`), then CAS refunded->refund_failed
///     on whichever ledger owns the payment intent. Seats are NOT touched —
///     see decisions § 789 for why re-seating is the wrong answer.
///   account.updated            -> mirror charges_enabled / payouts_enabled
///     / details_submitted into instructor_payout_accounts.
///
/// Auth: config.toml verify_jwt = false (Stripe presents no Supabase
/// JWT). The request is authenticated by HMAC over the RAW body
/// (Stripe-Signature header, STRIPE_EVENTS_WEBHOOK_SECRET) — verified on
/// the wire bytes, never a re-stringified parse.
///
/// Idempotency, defence in depth:
///   1. insert-first into webhook_events (provider='stripe', event.id) under
///      a lease (delivery.ts): a handled event is 200 ok-skipped, one still
///      being handled is a 500 so Stripe comes back, and one whose worker died
///      is taken over.
///   2. orderStatusTransition is a CAS guard, so even if dedupe were bypassed
///      a replayed completed can't re-grant a slot or double-count revenue.
///
/// TEST MODE ONLY in P1. Fails closed (503) if the secret is unset.

import { createClient } from 'npm:@supabase/supabase-js@2.121.0';
import type { Database, DbClient } from '../_shared/database.ts';
import { readTextWithLimit } from '../_shared/body_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import {
  type CheckoutSession,
  type ConnectAccount,
  isDonationSession,
  isReplacedSession,
  isRefundLifecycleEvent,
  orderStatusTransition,
  parseStripeEventEnvelope,
  paymentRefundRecord,
  readCharge,
  readCheckoutSession,
  readConnectAccount,
  readRefund,
  type Refund,
  refundEventsApiEra,
  refundReversed,
  shouldReleaseDedupe,
  STRIPE_EVENT,
  type StripeEventEnvelope,
  verifyStripeSignature,
} from './lib.ts';
import { secretKey } from '../_shared/api_keys.ts';
import { ownEnvironments } from '../_shared/stripe_environment.ts';
import { stripeRefundCheck, stripeRestRefunds } from '../events-cancel/refund.ts';
import { handleCompleted } from './completed.ts';
import { claimDelivery, finishDelivery, releaseDelivery } from './delivery.ts';
import {
  handleDonationCompleted,
  handleDonationNotPaid,
  handleDonationRefunded,
  handleDonationRefundReversed,
} from './donations.ts';
import { handleOrderRefunded, handleOrderRefundReversed } from './refunded.ts';
import { type RefundDeps, takenElsewhere } from './unmatched.ts';

const WEBHOOK_PROVIDER = 'stripe';

Deno.serve(withSentry('stripe-events-webhook', async (req: Request) => {
  if (req.method !== 'POST') {
    return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  }

  // HMAC must run on the raw wire bytes — JSON.parse won't round-trip.
  const guarded = await readTextWithLimit(req, 64 * 1024);
  if ('tooLarge' in guarded) return guarded.tooLarge;
  const rawBody = guarded.text;

  const secret = Deno.env.get('STRIPE_EVENTS_WEBHOOK_SECRET');
  if (!secret) {
    return Response.json({ error: 'webhook_not_configured' }, { status: 503 });
  }

  const sigHeader = req.headers.get('stripe-signature');
  const valid = await verifyStripeSignature(rawBody, sigHeader, secret, Date.now());
  if (!valid) {
    return Response.json({ error: 'bad_signature' }, { status: 401 });
  }

  const event = parseStripeEventEnvelope(rawBody);
  if (!event) {
    return Response.json({ error: 'invalid_event' }, { status: 400 });
  }

  const service = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    secretKey(),
  );

  // Reserved before the side effect, so two concurrent deliveries cannot both
  // act, and under a lease, so a worker that dies does not take the event with
  // it (delivery.ts). `in_progress` must be a 5xx: Stripe retries nothing it
  // was told succeeded, and the delivery holding the lease may yet die.
  const claim = await claimDelivery(service, WEBHOOK_PROVIDER, event.id, Date.now());
  if (claim.kind === 'done') {
    return Response.json({ ok: true, skipped: 'duplicate_event' });
  }
  if (claim.kind === 'in_progress') {
    return Response.json({ ok: false, error: 'event_in_progress' }, { status: 500 });
  }
  if (claim.kind === 'failed') {
    return Response.json({ ok: false, error: 'dedupe_failed' }, { status: 500 });
  }

  // A handler that fails gives the row back at once, so Stripe's next retry
  // does not wait for the lease.
  let res: Response;
  try {
    res = await dispatchStripeEvent(service, event);
  } catch (err) {
    await releaseDelivery(service, WEBHOOK_PROVIDER, event.id, claim.lease);
    throw err;
  }
  if (shouldReleaseDedupe(res.status)) {
    await releaseDelivery(service, WEBHOOK_PROVIDER, event.id, claim.lease);
  } else {
    await finishDelivery(service, WEBHOOK_PROVIDER, event.id, claim.lease);
  }
  return res;
}));

async function dispatchStripeEvent(
  service: DbClient,
  event: StripeEventEnvelope,
): Promise<Response> {
  const obj = event.data.object;
  const environments = ownEnvironments(Deno.env.get('SUPABASE_URL'), Deno.env.get('STRIPE_FORMER_HOSTS'));
  const stripeKey = Deno.env.get('STRIPE_SECRET_KEY') || null;
  const check = stripeKey === null ? null : stripeRefundCheck(stripeKey, environments);

  if (
    event.type === STRIPE_EVENT.checkoutCompleted ||
    event.type === STRIPE_EVENT.checkoutAsyncPaid
  ) {
    // One webhook, one secret. A donation session (metadata.kind='donation')
    // confirms a donations row; a seat session confirms an event_orders row.
    // The two event types share a handler because they mean the same thing —
    // this Session's money has arrived — and `isPaymentSettled` is what
    // decides whether it has, not which of them delivered the news.
    const session = readCheckoutSession(obj);
    const refunds: RefundDeps = {
      stripeSecretKey: stripeKey,
      transport: (stripeSecretKey) => stripeRestRefunds(stripeSecretKey, environments),
      environments,
    };
    return isDonationSession(session)
      ? await handleDonationCompleted(service, session, event.type, refunds)
      : await handleCompleted(service, session, event.type, refunds);
  }
  if (
    event.type === STRIPE_EVENT.checkoutExpired ||
    event.type === STRIPE_EVENT.checkoutAsyncFailed
  ) {
    const session = readCheckoutSession(obj);
    const elsewhere = takenElsewhere(session.metadata, environments);
    if (elsewhere) return elsewhere;
    return isDonationSession(session)
      ? await handleDonationNotPaid(service, session, event.type)
      : await handleNotPaid(service, session, event.type);
  }
  if (event.type === STRIPE_EVENT.accountUpdated) {
    return await handleAccountUpdated(service, readConnectAccount(obj));
  }
  if (event.type === STRIPE_EVENT.chargeRefunded) {
    // One charge.refunded handler for both ledgers, resolved by payment
    // intent. A donation refund CAS's the donations row (fundraising.md); a
    // paid-event refund (P2 buyer self-cancel) CAS's the event_orders row and
    // releases the seat. Try the donation ledger first; null = "this charge is
    // not a donation" -> fall through to the event-order refund path.
    const charge = readCharge(obj);
    const elsewhere = takenElsewhere(charge.metadata, environments);
    if (elsewhere) return elsewhere;
    const donationRes = await handleDonationRefunded(service, charge, event.createdAt, check);
    return donationRes ?? await handleOrderRefunded(service, charge, event.createdAt, check);
  }
  if (isRefundLifecycleEvent(event.type)) {
    // Say, once per refund delivery, which era this endpoint is configured
    // for. § 789 handled both because a webhook endpoint's pinned API version
    // is dashboard configuration this repo cannot read — but the delivery
    // carries it, so the unreadable half is only unreadable at BUILD time. A
    // `legacy` line means the endpoint predates 2024-10-28.acacia and is
    // receiving only the deprecated `charge.refund.updated`; an `unknown` one
    // means Stripe sent no version we could parse. Logged on this branch alone
    // because this is the only branch whose behaviour the version decides.
    // decisions § 826.
    console.log(
      'stripe refund event era:',
      refundEventsApiEra(event.apiVersion),
      'api_version:',
      event.apiVersion ?? 'absent',
      'type:',
      event.type,
    );
    // All three carry a Refund, and NONE of them means a failure by itself:
    // `refund.updated` fires whenever Stripe attaches an acquirer reference
    // number, and acting on the event type alone would walk a correctly
    // refunded order back the moment that happened. The refund's own status is
    // the discriminator, and anything but an explicit `failed` / `canceled`
    // leaves every ledger untouched.
    const refund = readRefund(obj);
    // Record the refund itself BEFORE any status decision, and for every
    // status — not only the reversed ones. This is the row that makes a failed
    // PARTIAL refund queryable, which is the one case neither ledger's
    // `refund_failed` status can represent (§ 789, § 823), and recording the
    // succeeded ones too is what lets an operator read one refund's whole
    // lifecycle instead of only its worst moment.
    const recorded = await recordPaymentRefund(service, refund, event.createdAt);
    if (recorded !== null) return recorded;
    if (!refundReversed(refund)) {
      return Response.json({ ok: true, ignored: event.type, refund_status: refund.status });
    }
    const donationRes = await handleDonationRefundReversed(service, refund, event.createdAt, check);
    return donationRes ?? await handleOrderRefundReversed(service, refund, event.createdAt, check);
  }

  // Unhandled types — recorded (dedupe) but no side effect.
  return Response.json({ ok: true, ignored: event.type });
}

/// Write the `payment_refunds` row for one refund-lifecycle delivery.
///
/// Returns a Response only when the caller must stop — a 500 the dispatcher
/// hands back so Stripe retries. `null` means "carry on to the status
/// decision", which covers both a successful write and every fail-closed skip.
///
/// The upsert is the idempotency proof. `payment_refunds.stripe_refund_id` is
/// unique, so N redeliveries of one refund leave exactly one row and the
/// reversal sum `fundraiser_totals` subtracts does not move — where the
/// alternative § 789 refused, `refunded_cents = refunded_cents - amount`,
/// moves once per delivery. Out-of-order deliveries are handled in the
/// database rather than here: `lock_payment_refund_writes` latches a terminal
/// status so a benign `refund.updated` carrying `pending` cannot un-say a
/// `refund.failed` that arrived first.
///
/// Resolving the parent costs two indexed reads on a `refund.updated` that
/// changes nothing (`donations_payment_intent_idx` /
/// `event_orders_payment_intent_idx`, both 20270620_001). A refund on a charge
/// neither ledger knows — a dashboard refund for something else — writes
/// nothing: `payment_refunds_one_ledger_check` requires exactly one parent,
/// and an orphan row would be a refund we cannot attribute to any money we
/// took.
async function recordPaymentRefund(
  service: DbClient,
  refund: Refund,
  at: Date | null,
): Promise<Response | null> {
  const record = paymentRefundRecord(refund);
  if (record === null || refund.paymentIntentId === null) return null;

  const { data: donation, error: donationErr } = await service
    .from('donations')
    .select('id')
    .eq('stripe_payment_intent_id', refund.paymentIntentId)
    .maybeSingle();
  if (donationErr) {
    console.error('refund-record donation read failed (code):', donationErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'donation_read_failed' }, { status: 500 });
  }

  let orderId: string | null = null;
  if (!donation) {
    const { data: order, error: orderErr } = await service
      .from('event_orders')
      .select('id')
      .eq('stripe_payment_intent_id', refund.paymentIntentId)
      .maybeSingle();
    if (orderErr) {
      console.error('refund-record order read failed (code):', orderErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
    }
    if (!order) return null;
    orderId = order.id;
  }

  const { error: upsertErr } = await service
    .from('payment_refunds')
    .upsert({
      ...record,
      failed_at: refundReversed(refund) ? (at ?? new Date()).toISOString() : null,
      donation_id: donation?.id ?? null,
      event_order_id: orderId,
    }, { onConflict: 'stripe_refund_id' });
  if (upsertErr) {
    console.error('payment_refunds upsert failed (code):', upsertErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'refund_record_failed' }, { status: 500 });
  }
  return null;
}

// ── donation handlers (fundraising.md) ─────────────────────────────────────
// The donation ledger mirrors event_orders: status is CAS-only, the webhook is
// the sole writer. A donation has no seat, so the completed handler just marks
// it paid (no capacity recheck, no attendee seat).
// donations.ts holds the payment, expiry and refund arms.

async function handleNotPaid(
  service: DbClient,
  session: CheckoutSession,
  eventType: string,
): Promise<Response> {
  const orderId = session.metadata.order_id ?? null;
  if (!orderId) {
    return Response.json({ ok: true, skipped: 'missing_order_id' });
  }

  const { data: order, error: readErr } = await service
    .from('event_orders')
    .select('status, stripe_checkout_session_id')
    .eq('id', orderId)
    .maybeSingle();
  if (readErr) {
    // A failed read is not "no such order". Answering 200 here closed the
    // delivery for good and left the order `pending` forever, holding a seat
    // nobody bought — nothing sweeps a lapsed reservation. The donation twin
    // of this read was hardened; this one was left.
    console.error('order expiry read failed (code):', readErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_read_failed' }, { status: 500 });
  }
  if (!order) {
    return Response.json({ ok: true, skipped: 'unknown_order' });
  }
  if (isReplacedSession(session, order.stripe_checkout_session_id)) {
    return Response.json({ ok: true, skipped: 'session_replaced' });
  }
  const next = orderStatusTransition(order.status, eventType);
  if (next === null) {
    return Response.json({ ok: true, skipped: 'no_transition' });
  }

  // CAS pending->canceled (expired) or pending->failed (the async payment
  // never landed); either releases the soft reservation, since the sweep
  // index and the capacity count both key on status='pending'.
  const { error: updErr } = await service
    .from('event_orders')
    .update({ status: next })
    .eq('id', orderId)
    .eq('status', 'pending');
  if (updErr) {
    console.error('order cancel update failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'order_update_failed' }, { status: 500 });
  }
  return Response.json({ ok: true, order_status: next });
}

async function handleAccountUpdated(
  service: DbClient,
  account: ConnectAccount,
): Promise<Response> {
  const accountId = account.id;
  if (!accountId) {
    return Response.json({ ok: true, skipped: 'missing_account_id' });
  }

  // account.updated fires on ANY connected-account change (a new bank, a
  // capability flip, a periodic refresh) — so the capability flags are
  // re-mirrored on every delivery to reflect Stripe's latest.
  const { error: updErr } = await service
    .from('instructor_payout_accounts')
    .update({
      charges_enabled: account.chargesEnabled,
      payouts_enabled: account.payoutsEnabled,
      details_submitted: account.detailsSubmitted,
      // An event without them must not blank what an earlier one recorded.
      ...(account.country ? { country: account.country } : {}),
      ...(account.defaultCurrency ? { default_currency: account.defaultCurrency } : {}),
      updated_at: new Date().toISOString(),
    })
    .eq('stripe_connect_account_id', accountId);
  if (updErr) {
    console.error('account.updated sync failed (code):', updErr?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'account_sync_failed' }, { status: 500 });
  }

  // onboarded_at is set-once: the FIRST time details_submitted is true and
  // never again. Because account.updated re-fires on later account edits, an
  // unconditional stamp would keep rewriting "onboarded at" to now(). The
  // `.is('onboarded_at', null)` filter makes the UPDATE itself the guard — a
  // later delivery finds it non-null and no-ops, and a second concurrent
  // first-onboarding delivery can't race it either.
  if (account.detailsSubmitted) {
    const { error: stampErr } = await service
      .from('instructor_payout_accounts')
      .update({ onboarded_at: new Date().toISOString() })
      .eq('stripe_connect_account_id', accountId)
      .is('onboarded_at', null);
    if (stampErr) {
      console.error('account.updated onboarded_at stamp failed (code):', stampErr?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'account_sync_failed' }, { status: 500 });
    }
  }

  return Response.json({ ok: true, account_synced: true });
}

