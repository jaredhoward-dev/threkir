/// Pure helpers for the buyer checkout Edge Function (events-checkout).
/// Extracted so the sales-window / fee / capacity / idempotency logic can
/// be unit-tested without Stripe or the Supabase stack.
///
/// Keep this file dependency-free — no `Deno.env`, no `createClient`, no
/// `fetch`, no Stripe import. The Stripe Checkout.Session create call
/// lives in index.ts; this file only shapes its params and decides.
///
/// `capacityDecision` is the SINGLE source of capacity math, shared with
/// stripe-events-webhook/lib.ts (it re-exports from here). The precheck
/// at session-create and the recheck at confirm MUST use identical math
/// or the soft-reservation invariant (never oversell) drifts between the
/// two paths — divergence here is a correctness bug, not a style nit.

/// Is the sales window still open? A buyer may register until
/// `salesCloseOffsetMinutes` before the instance start. Offset 0 means
/// "until the class starts". Closed exactly at the boundary (>=) so a
/// 0-offset class is un-buyable the instant it begins.
export function isSalesWindowOpen(
  startsAtMs: number,
  salesCloseOffsetMinutes: number,
  nowMs: number,
): boolean {
  const closeAtMs = startsAtMs - salesCloseOffsetMinutes * 60 * 1000;
  return nowMs < closeAtMs;
}

/// Is the instant being bought past the end of its series? A series cancel
/// (events-cancel `scope: 'series'`, decisions § 1868) ends a recurring
/// event by moving `recurrence_until` to the moment it was cancelled, and only
/// the occurrences someone had signed up for get an `event_exceptions` row; the
/// rest stop existing. Checkout names its instant directly, so without this an
/// ended series still sold every later week. A series with no end, or an
/// unparseable one, is not past its end (the exception guard still applies).
export function isPastSeriesEnd(
  recurrenceUntil: string | null,
  instanceStartMs: number,
): boolean {
  if (recurrenceUntil === null) return false;
  const untilMs = Date.parse(recurrenceUntil);
  if (!Number.isFinite(untilMs)) return false;
  return instanceStartMs > untilMs;
}

/// The platform's application fee in cents. Floor (never charge a
/// fractional cent), clamped so it can never exceed the amount (a
/// misconfigured 10000 bps = 100% would otherwise leave the host $0; we
/// still cap at the amount, never above). bps = basis points (1/100th of
/// a percent), so 250 bps = 2.5%.
export function computeApplicationFeeCents(
  amountCents: number,
  platformFeeBps: number,
): number {
  // `NaN <= 0` is false, so a non-numeric column value used to fall through
  // both guards and return NaN — which the destination-charge builder then
  // put in `application_fee_amount`. Every other reader in this tier
  // (`readRefund`, `refundedCentsOfCharge`, `validateDonationAmount`) fails
  // closed on a value it cannot use as an integer; this one is the money
  // split and must too. Zero is the safe answer: the platform takes no fee
  // rather than an unknown one.
  if (!Number.isFinite(amountCents) || !Number.isFinite(platformFeeBps)) return 0;
  if (amountCents <= 0 || platformFeeBps <= 0) return 0;
  const fee = Math.floor((amountCents * platformFeeBps) / 10000);
  return Math.min(fee, amountCents);
}

/// When a pending order's soft reservation lapses. Matches Stripe's
/// Checkout Session TTL so the slot release lines up with the session
/// expiring (default 15 min — Stripe's minimum expires_at is 30 min from
/// now, but we hold the local reservation for the tighter window and let
/// the webhook's checkout.session.expired release it definitively).
export function reservationExpiry(nowMs: number, ttlMinutes = 15): Date {
  return new Date(nowMs + ttlMinutes * 60 * 1000);
}

export type CapacityOutcome = 'available' | 'full';

/// The one capacity decision. `capacity === null` means unlimited.
/// `goingCount` = confirmed attendees; `pendingNonExpiredCount` = pending
/// orders still holding a soft reservation. A seat is available only when
/// the sum is strictly below capacity.
export function capacityDecision(
  goingCount: number,
  pendingNonExpiredCount: number,
  capacity: number | null,
): CapacityOutcome {
  if (capacity === null) return 'available';
  return goingCount + pendingNonExpiredCount >= capacity ? 'full' : 'available';
}

/// Stripe request-idempotency key for the Checkout Session create call.
///
/// Stripe joins a key to its request body: replayed with another body it is an
/// error, for the ~24 h the key is kept. So the key names what makes the body
/// this one: the order, the date (a moved event takes its pending order along,
/// decisions § 3386) and the expiry, which is new on every create. A second
/// click does not come through here to find the first one's session; session.ts
/// reads that from the order (§ 3406).
export function checkoutIdempotencyKey(
  orderId: string,
  instanceStart: string,
  expiresAtUnix: number,
): string {
  return `events-checkout:${orderId}:${Date.parse(instanceStart)}:${expiresAtUnix}`;
}

/// The Checkout Session's `expires_at`, measured from the create call. Stripe
/// takes 30 min to 24 h ahead, judged when the request reaches it, so 30 exactly
/// is refused the moment anything is slow (decisions § 3406). The seat is held
/// for the tighter 15 min of `reservationExpiry`.
export function checkoutExpiresAtUnix(nowMs: number, ttlMinutes = 31): number {
  return Math.floor(nowMs / 1000) + ttlMinutes * 60;
}

export interface WaitlistOfferRow {
  user_id: string;
  offer_expires_at: string | null;
}

/// Seats held for SOMEONE ELSE by a waitlist offer on a paid occurrence
/// (migration 20270726000002), to be added to the pending count before
/// `capacityDecision`. The database counts the same holds in
/// `enforce_event_capacity`; this is the half that stops a stranger from
/// starting to pay for the seat in the first place.
///
///   - The caller's own offer is never counted: it is the seat they are
///     here to claim.
///   - A holder with a live pending order is already in the pending count,
///     whether or not their deadline has passed, so they are not counted twice.
///   - A lapsed deadline with no checkout in flight holds nothing; the mover
///     removes it within minutes and offers the seat on.
///   - An unreadable deadline holds the seat. Over-counting refuses one sale;
///     under-counting sells a seat promised to someone else.
export function heldOfferCount(
  offers: readonly WaitlistOfferRow[],
  livePendingBuyerIds: ReadonlySet<string>,
  callerId: string,
  nowMs: number,
): number {
  let held = 0;
  for (const offer of offers) {
    if (offer.offer_expires_at === null) continue;
    if (offer.user_id === callerId) continue;
    if (livePendingBuyerIds.has(offer.user_id)) continue;
    const deadlineMs = Date.parse(offer.offer_expires_at);
    if (Number.isFinite(deadlineMs) && deadlineMs <= nowMs) continue;
    held += 1;
  }
  return held;
}

export interface PendingOrderRow {
  id: string;
  created_at: string;
  reserved_until: string | null;
  stripe_checkout_session_id: string | null;
  amount_cents: number;
  currency: string;
  platform_fee_cents: number;
}

export interface HoldPlan {
  /// The order to reuse, or null to mint a new one.
  orderId: string | null;
  /// A superseded hold's Checkout Session that must be expired at Stripe
  /// before a replacement is opened.
  supersedeSessionId: string | null;
}

/// What to do with the buyer's newest pending order for this (event,
/// instance) before opening a Checkout Session.
///
/// A still-live reservation is REUSED: the same order, and its session while
/// that still sells this date at this price (session.ts).
///
/// A lapsed reservation is SUPERSEDED. Its session outlives the 15 min hold, so
/// it has to be closed before a replacement opens, or one buyer can be charged
/// twice for one registration. Closing it makes the webhook, still the sole
/// status writer, CAS that order pending->canceled off the resulting
/// `checkout.session.expired`.
export function resolveHold(
  order: PendingOrderRow | null,
  nowMs: number,
): HoldPlan {
  if (!order) return { orderId: null, supersedeSessionId: null };
  const live = order.reserved_until !== null && Date.parse(order.reserved_until) > nowMs;
  return live
    ? { orderId: order.id, supersedeSessionId: null }
    : { orderId: null, supersedeSessionId: order.stripe_checkout_session_id };
}

/// A type ALIAS, not an interface. Stripe's `MetadataParam` is an index
/// signature (`{ [k: string]: string | number | null }`), and TypeScript
/// gives an object-literal type alias an implicit index signature while
/// an interface gets none — so as an interface this was not assignable
/// to the `metadata` field of the params it is built into, the same
/// shape decisions § 762 found on `delete-account`'s `ThirdPartyOutcomes`.
/// Nothing about the values changed; they were always four strings.
export type CheckoutSessionMetadata = {
  event_id: string;
  instance_start: string;
  buyer_user_id: string;
  order_id: string;
  /// Which deployment took the payment (_shared/stripe_environment.ts).
  env: string;
};

export interface BuildCheckoutSessionArgs {
  amountCents: number;
  currency: string;
  productName: string;
  applicationFeeCents: number;
  hostAccountId: string;
  successUrl: string;
  cancelUrl: string;
  metadata: CheckoutSessionMetadata;
  expiresAtUnix: number;
}

/// Shape the `stripe.checkout.sessions.create` params for a DESTINATION
/// charge: the buyer's card is charged on the platform account,
/// `application_fee_amount` is the platform's cut, and
/// `transfer_data.destination` routes the rest to the host's connected
/// account. `mode: 'payment'` is a one-off charge (not a subscription).
///
/// This does NOT make the host the merchant of record, which is what these
/// params were documented as doing. That is `on_behalf_of`, which is absent
/// here, and Stripe is explicit: "If `on_behalf_of` is omitted, the platform is
/// the business of record for the payment." So the buyer sees the PLATFORM's
/// statement descriptor, the charge settles in the platform's country and fee
/// structure, and — independently of the parameter — "For destination charges,
/// with or without `on_behalf_of`, Stripe debits dispute amounts and fees from
/// your platform account." Whether to become the host's settlement merchant is
/// a live sign-off question, not an oversight to patch in silently: it moves
/// settlement currency and card-statement identity. It is also REQUIRED for a
/// host outside the platform's region, which `buildAccountCreateParams`
/// already lets a caller onboard. decisions § 769.
export function buildCheckoutSessionParams(args: BuildCheckoutSessionArgs) {
  return {
    mode: 'payment' as const,
    line_items: [
      {
        price_data: {
          currency: args.currency,
          unit_amount: args.amountCents,
          product_data: { name: args.productName },
        },
        quantity: 1,
      },
    ],
    payment_intent_data: {
      application_fee_amount: args.applicationFeeCents,
      transfer_data: { destination: args.hostAccountId },
      // Stripe copies these onto the charge. A refund made in its dashboard can
      // be delivered before the completion that ties the payment to the order,
      // and this is then the only way to find it (decisions § 3406).
      metadata: args.metadata,
    },
    success_url: args.successUrl,
    cancel_url: args.cancelUrl,
    expires_at: args.expiresAtUnix,
    metadata: args.metadata,
  };
}
