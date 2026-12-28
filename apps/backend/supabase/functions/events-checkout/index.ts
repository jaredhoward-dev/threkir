/// Buyer checkout for a paid in-person event (club_events.md slice P1).
///
/// Validates, then opens a Stripe-hosted Checkout Session as a
/// DESTINATION charge against the host's connected account, and inserts a
/// `pending` event_orders row that holds a soft capacity reservation for
/// ~15 min. The webhook (stripe-events-webhook) confirms the order and
/// seats the attendee on checkout.session.completed; expiry releases the
/// slot.
///
/// Validation gates (each fails closed):
///   - caller is signed in (JWT-gated; a logged-out stranger is 401'd —
///     "sign up before paying"),
///   - the event is visible to the caller,
///   - on a posted run, no block between the host and the caller refuses them
///     this date (404 event_not_found, `gateBlock`, decisions § 3386),
///   - there is event_pricing for (event, instance) with modality
///     'in_person' (a 'virtual' price is reserved for P4 -> 400),
///   - the instance is a real occurrence of the event (404
///     instance_not_found — `event_occurrence_exists`, decisions § 1921),
///     not a cancelled one (event_exceptions) and not past the series end,
///   - the sales window is still open,
///   - the host has a charges-enabled payout account (else 409),
///   - capacity is not already full counting everybody else who is going, has a
///     non-expired pending order or holds a waitlist offer (20270726000002),
///     each once (`event_place_open`, decisions § 3491). A caller already going
///     on the date holds a place and is not counted out of it (§ 3470).
///     A waitlister who has been OFFERED a seat claims it here: their own
///     offer is the one hold the count leaves out,
///   - the price and refund policy the buyer's page showed, when it sent them,
///     are the ones in force (409 checkout_changed, decisions § 3517).
///
/// PCI: Checkout is fully Stripe-hosted — SAQ A. No card form here.
/// One payable session per buyer and date (decisions § 3406, session.ts): a
/// second click is given the session already open, a new one is handed over only
/// once the old one can no longer be paid, and a buyer who has paid is refused.
///
/// TEST MODE ONLY in P1: STRIPE_SECRET_KEY must be an sk_test_ key.

import Stripe, {
  type AssertNoUnknownParamKeys,
  type UnknownParamKeys,
} from '../_shared/stripe.ts';
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database } from '../_shared/database.ts';
import { readJsonWithLimit } from '../_shared/body_limit.ts';
import { selectEffectivePricing } from '../_shared/event_instance.ts';
import { readPlatformFeeBps } from '../_shared/platform_fees.ts';
import { isValidTimestamptz, isValidUuid } from '../_shared/input_validation.ts';
import { checkRateLimit } from '../_shared/rate_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import { withCors } from '../_shared/cors.ts';
import {
  buildCheckoutSessionParams,
  checkoutExpiresAtUnix,
  checkoutIdempotencyKey,
  computeApplicationFeeCents,
  isSalesWindowOpen,
  type PendingOrderRow,
  reservationExpiry,
  resolveHold,
} from './lib.ts';
import { validateReturnUrl } from '../events-connect-onboard/lib.ts';
import { precheckCapacity } from './capacity.ts';
import { gateAlreadyPaid, gateShownTerms, openCheckout } from './session.ts';
import { gateBlock, gateOccurrence } from './occurrence.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { parseRedirectAllowlist } from '../_shared/redirect_allowlist.ts';
import { stripeEnvironment } from '../_shared/stripe_environment.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';

/// Every key of the hand-shaped params must be one Stripe declares.
/// Assignability at the call site does not check that: what is handed to
/// `create` is a function return, not a fresh object literal, so no
/// excess-property check runs and a misspelled optional field would
/// compile and come back from Stripe as `Received unknown parameter`.
/// Nothing references the alias — declaring it is the check.
type CheckoutParamsAreStripeParams = AssertNoUnknownParamKeys<
  UnknownParamKeys<
    ReturnType<typeof buildCheckoutSessionParams>,
    Stripe.Checkout.SessionCreateParams
  >
>;

interface CheckoutBody {
  event_id?: string;
  instance_start?: string;
  success_url?: string;
  cancel_url?: string;
  /// The price and refund policy on the buyer's screen.
  shown?: unknown;
}

Deno.serve(withCors(refuseConnectorTokens(withSentry('events-checkout', async (req: Request) => {
  if (req.method !== 'POST') {
    return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  }

  const stripeSecretKey = Deno.env.get('STRIPE_SECRET_KEY');
  if (!stripeSecretKey) {
    return Response.json({ error: 'stripe_not_configured' }, { status: 503 });
  }
  const allowlist = parseRedirectAllowlist(Deno.env.get('STRIPE_EVENTS_ALLOWED_REDIRECTS'));
  if (allowlist.length === 0) {
    return Response.json({ error: 'stripe_not_configured' }, { status: 503 });
  }

  const guarded = await readJsonWithLimit<CheckoutBody>(req, 4 * 1024);
  if ('tooLarge' in guarded) return guarded.tooLarge;
  const body = guarded.body ?? {};
  const eventId = typeof body.event_id === 'string' ? body.event_id : null;
  const instanceStart = typeof body.instance_start === 'string' ? body.instance_start : null;
  if (!eventId || !instanceStart) {
    return Response.json({ error: 'missing_event_or_instance' }, { status: 400 });
  }
  if (!isValidUuid(eventId)) {
    return Response.json({ error: 'invalid_event_id' }, { status: 400 });
  }
  // Stricter than the `Date.parse` this replaces: that accepted forms
  // Postgres rejects, so the value passed validation and 22007'd on the
  // `.eq('instance_start', …)` below.
  if (!isValidTimestamptz(instanceStart)) {
    return Response.json({ error: 'invalid_instance_start' }, { status: 400 });
  }

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }
  const userClient = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    publishableKey(),
    { global: { headers: { Authorization: authHeader } } },
  );
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) {
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }

  const service = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    secretKey(),
  );
  const denied = await checkRateLimit(
    service,
    user.id,
    'events-checkout',
    20,
    3600,
    { failClosed: true },
  );
  if (denied) return denied;

  // Visibility gate AS THE USER (RLS): a non-visible event reads as
  // not-found. Select only a column-granted field — `events` is
  // column-locked and `host_user_id` is REVOKED from authenticated
  // (20261228_001), so the user client may not read it.
  const { data: visible, error: visibleErr } = await userClient
    .from('events')
    .select('id')
    .eq('id', eventId)
    .maybeSingle();
  if (visibleErr) {
    console.error('event visibility read failed (code):', visibleErr?.code ?? 'unknown');
    return Response.json({ error: 'checkout_failed' }, { status: 500 });
  }
  if (!visible) {
    return Response.json({ error: 'event_not_found' }, { status: 404 });
  }

  const blocked = await gateBlock(service, eventId, instanceStart, user.id);
  if (blocked) {
    return Response.json({ error: blocked.error }, { status: blocked.status });
  }

  // The gating columns (host_user_id is revoked from client roles) are
  // read via the service role, scoped to the already-visibility-checked
  // event id.
  const { data: event, error: eventErr } = await service
    .from('events')
    .select('host_user_id, title, recurrence_until')
    .eq('id', eventId)
    .maybeSingle();
  if (eventErr || !event) {
    console.error('event detail read failed (code):', eventErr?.code ?? 'missing');
    return Response.json({ error: 'checkout_failed' }, { status: 500 });
  }
  const hostUserId = event.host_user_id as string | null;
  if (!hostUserId) {
    return Response.json({ error: 'event_has_no_host' }, { status: 409 });
  }

  // The instant must be a live occurrence of the series, asked before
  // pricing: pricing resolves to the series default for ANY instant, so a
  // fabricated session would otherwise price, pass an open sales window and
  // be sold (decisions § 1921).
  const refusal = await gateOccurrence(service, eventId, instanceStart, event.recurrence_until);
  if (refusal) {
    return Response.json({ error: refusal.error }, { status: refusal.status });
  }

  // Pricing for this (event, instance): per-instance override wins, else
  // the series default (instance_start is null). Read as the user (RLS
  // allows reading pricing with the event).
  const { data: pricingRows, error: pricingErr } = await userClient
    .from('event_pricing')
    .select('instance_start, price_cents, currency, modality, refund_policy, sales_close_offset_minutes')
    .eq('event_id', eventId);
  if (pricingErr) {
    console.error('pricing read failed (code):', pricingErr?.code ?? 'unknown');
    return Response.json({ error: 'checkout_failed' }, { status: 500 });
  }
  const rows = (pricingRows ?? []) as Array<{
    instance_start: string | null;
    price_cents: number;
    currency: string;
    modality: string;
    refund_policy: string;
    sales_close_offset_minutes: number;
  }>;
  const pricing = selectEffectivePricing(rows, instanceStart);
  if (!pricing) {
    return Response.json({ error: 'event_not_priced' }, { status: 404 });
  }
  if (pricing.modality !== 'in_person') {
    // 'virtual' is reserved for P4 (digital-good IAP decision).
    return Response.json({ error: 'modality_not_supported' }, { status: 400 });
  }

  // Read before anything is reserved, so a refusal here holds no seat.
  const platformFeeBps = await readPlatformFeeBps(service, 'event');
  if (platformFeeBps === null) {
    return Response.json({ error: 'platform_fee_not_configured' }, { status: 503 });
  }

  // Sales window, graded against the OCCURRENCE being bought. `events.
  // starts_at` is the SERIES row — the first occurrence — so grading on it
  // closed every later occurrence of a recurring class the moment the first
  // one began, and a weekly class was permanently `sales_closed` from week
  // two on. `events-cancel` already measures its refund cutoff from
  // `instanceStart`; the two now bound the same instant.
  if (!isSalesWindowOpen(
    Date.parse(instanceStart),
    pricing.sales_close_offset_minutes,
    Date.now(),
  )) {
    return Response.json({ error: 'sales_closed' }, { status: 409 });
  }

  // Host capability — block a charge the host can't receive (a stale
  // charges_enabled would create money the host can't be paid).
  const { data: canTake, error: canTakeErr } = await service.rpc(
    'host_can_take_payment',
    { p_user_id: hostUserId },
  );
  if (canTakeErr) {
    console.error('host_can_take_payment failed (code):', canTakeErr?.code ?? 'unknown');
    return Response.json({ error: 'checkout_failed' }, { status: 500 });
  }
  if (canTake !== true) {
    return Response.json({ error: 'host_cannot_take_payment' }, { status: 409 });
  }
  const { data: hostAccount, error: hostAccountErr } = await service
    .from('instructor_payout_accounts')
    .select('stripe_connect_account_id')
    .eq('user_id', hostUserId)
    .maybeSingle();
  if (hostAccountErr || !hostAccount?.stripe_connect_account_id) {
    console.error('host account read failed (code):', hostAccountErr?.code ?? 'missing');
    return Response.json({ error: 'host_cannot_take_payment' }, { status: 409 });
  }
  const hostAccountId = hostAccount.stripe_connect_account_id as string;

  const paid = await gateAlreadyPaid(service, eventId, instanceStart, user.id);
  if (paid && 'error' in paid) {
    return Response.json({ error: paid.error }, { status: paid.status });
  }

  // Ahead of the hold, so a resumed checkout is asked too and a refusal leaves
  // its session as it was, still selling what that buyer was shown.
  const changed = gateShownTerms(body.shown, pricing);
  if (changed) {
    return Response.json({ error: changed.error }, { status: changed.status });
  }

  // The buyer's newest pending order for this instance. A still-live
  // reservation is reused (same order, same session); a lapsed one is
  // superseded below.
  const nowMs = Date.now();
  const reservedUntil = reservationExpiry(nowMs);
  const { data: newestPending, error: pendingErr } = await service
    .from('event_orders')
    .select(
      'id, created_at, reserved_until, stripe_checkout_session_id, amount_cents, currency, platform_fee_cents, refund_policy',
    )
    .eq('buyer_user_id', user.id)
    .eq('event_id', eventId)
    .eq('instance_start', instanceStart)
    .eq('status', 'pending')
    .order('created_at', { ascending: false })
    .limit(1)
    .maybeSingle();

  if (pendingErr) {
    // Read as "no hold", this would open a second session beside the first.
    console.error('pending order read failed (code):', pendingErr?.code ?? 'unknown');
    return Response.json({ error: 'checkout_failed' }, { status: 500 });
  }

  const hold = resolveHold(newestPending as PendingOrderRow | null, nowMs);
  const orderId = hold.orderId ?? crypto.randomUUID();

  // Capacity precheck (service role — counts every buyer's pending
  // reservation, not just the caller's). Skipped when reusing a live hold:
  // that reservation is a place the caller already has.
  if (!hold.orderId) {
    const capacityOutcome = await precheckCapacity(
      service,
      eventId,
      instanceStart,
      user.id,
    );
    if (capacityOutcome === 'unknown') {
      return Response.json({ error: 'checkout_failed' }, { status: 500 });
    }
    if (capacityOutcome === 'full') {
      return Response.json({ error: 'event_full' }, { status: 409 });
    }
  }

  const applicationFee = computeApplicationFeeCents(pricing.price_cents, platformFeeBps);

  const successUrl = body.success_url && validateReturnUrl(body.success_url, allowlist)
    ? body.success_url
    : `${new URL(allowlist[0]).origin}/clubs?checkout=success`;
  const cancelUrl = body.cancel_url && validateReturnUrl(body.cancel_url, allowlist)
    ? body.cancel_url
    : `${new URL(allowlist[0]).origin}/clubs?checkout=cancel`;

  const stripe = new Stripe(stripeSecretKey, {
    httpClient: Stripe.createFetchHttpClient(),
  });

  const outcome = await openCheckout(service, stripe.checkout.sessions, {
    orderId,
    held: hold.orderId ? newestPending as PendingOrderRow : null,
    supersedeSessionId: hold.supersedeSessionId,
    instanceStart,
    terms: {
      amount_cents: pricing.price_cents,
      currency: pricing.currency,
      platform_fee_cents: applicationFee,
      refund_policy: pricing.refund_policy,
    },
    newOrder: {
      created_at: new Date(nowMs).toISOString(),
      event_id: eventId,
      buyer_user_id: user.id,
      host_user_id: hostUserId,
      status: 'pending',
      reserved_until: reservedUntil.toISOString(),
    },
    create: () => {
      const expiresAtUnix = checkoutExpiresAtUnix(Date.now());
      return stripe.checkout.sessions.create(
        buildCheckoutSessionParams({
          amountCents: pricing.price_cents,
          currency: pricing.currency,
          productName: (event.title as string) ?? 'Event registration',
          applicationFeeCents: applicationFee,
          hostAccountId,
          successUrl,
          cancelUrl,
          metadata: {
            event_id: eventId,
            // One spelling per instant: the key has one, and Stripe joins them.
            instance_start: new Date(instanceStart).toISOString(),
            buyer_user_id: user.id,
            order_id: orderId,
            env: stripeEnvironment(Deno.env.get('SUPABASE_URL')),
          },
          expiresAtUnix,
        }),
        { idempotencyKey: checkoutIdempotencyKey(orderId, instanceStart, expiresAtUnix) },
      );
    },
  });
  if ('error' in outcome) {
    return Response.json({ error: outcome.error }, { status: outcome.status });
  }

  return Response.json({ checkout_url: outcome.url, order_id: orderId });
}))));
