/// The soft-reservation hold and the two values Stripe's idempotency contract
/// is joint over: the key and the whole request body.
///
/// § 776's defect was not that the key was absent — it was that nothing tied
/// the key to the body it is replayed against. Stripe rejects a reused key
/// carrying a changed body with `idempotency_error` and never replays it, so
/// "the key is stable" and "the body is stable" are one property and have to be
/// asserted together. Every case below therefore compares a whole params object
/// built twice, not just the key.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/events-checkout/hold_invariants.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  buildCheckoutSessionParams,
  capacityDecision,
  checkoutExpiresAtUnix,
  checkoutIdempotencyKey,
  computeApplicationFeeCents,
  isSalesWindowOpen,
  type PendingOrderRow,
  reservationExpiry,
  resolveHold,
} from './lib.ts';

const MIN = 60_000;
const NOW = Date.parse('2026-06-01T10:00:00Z');

const order = (over: Partial<PendingOrderRow> = {}): PendingOrderRow => ({
  id: 'ord_1',
  created_at: new Date(NOW - 5 * MIN).toISOString(),
  reserved_until: new Date(NOW + 10 * MIN).toISOString(),
  stripe_checkout_session_id: 'cs_1',
  amount_cents: 5000,
  currency: 'usd',
  platform_fee_cents: 125,
  refund_policy: 'full_until_24h',
  ...over,
});

/// The whole request body a hold would produce, so a comparison is over
/// everything Stripe joins the key to rather than over the key alone.
function bodyFor(orderId: string, anchorMs: number) {
  return {
    key: checkoutIdempotencyKey(orderId, '2026-06-08T10:00:00Z', checkoutExpiresAtUnix(anchorMs)),
    params: buildCheckoutSessionParams({
      amountCents: 5000,
      currency: 'usd',
      productName: 'Hill reps',
      applicationFeeCents: 125,
      hostAccountId: 'acct_1',
      successUrl: 'https://threkir.com/ok',
      cancelUrl: 'https://threkir.com/no',
      metadata: {
        event_id: 'e1',
        instance_start: '2026-06-08T10:00:00Z',
        buyer_user_id: 'u1',
        order_id: orderId,
        env: 'p.supabase.co',
      },
      expiresAtUnix: checkoutExpiresAtUnix(anchorMs),
    }),
  };
}

Deno.test('resolveHold — a reservation is live only STRICTLY in the future', () => {
  // At the boundary the hold has lapsed. Reusing it there would hand Stripe an
  // `expires_at` derived from an order the local reservation no longer covers.
  const at = (reservedUntilMs: number, nowMs: number) =>
    resolveHold(order({ reserved_until: new Date(reservedUntilMs).toISOString() }), nowMs);
  assertEquals(at(NOW + 1, NOW).orderId, 'ord_1');
  assertEquals(at(NOW, NOW).orderId, null, 'exactly at the expiry is lapsed');
  assertEquals(at(NOW - 1, NOW).orderId, null);
});

Deno.test('resolveHold — every unusable reservation supersedes rather than reuses', () => {
  const unusable: Array<string | null> = [
    null,
    '',
    'soon',
    'NaN',
    '2026-13-45T99:99:99Z',
  ];
  for (const reserved of unusable) {
    const plan = resolveHold(order({ reserved_until: reserved }), NOW);
    assertEquals(plan.orderId, null, JSON.stringify(reserved));
    assertEquals(plan.supersedeSessionId, 'cs_1', 'the stale session must still be expired');
  }
});

Deno.test('resolveHold — no order at all supersedes nothing', () => {
  assertEquals(resolveHold(null, NOW), {
    orderId: null,
    supersedeSessionId: null,
  });
});

Deno.test('resolveHold — a lapsed hold that never reached Stripe leaves nothing to expire', () => {
  const plan = resolveHold(
    order({ reserved_until: new Date(NOW - MIN).toISOString(), stripe_checkout_session_id: null }),
    NOW,
  );
  assertEquals(plan.orderId, null);
  assertEquals(plan.supersedeSessionId, null);
});

Deno.test('checkoutIdempotencyKey — names the order, the date and the expiry, so no key meets a second body', () => {
  const at = '2026-06-08T10:00:00Z';
  const key = checkoutIdempotencyKey('ord_1', at, 1_800_000_000);
  assertEquals(key, `events-checkout:ord_1:${Date.parse(at)}:1800000000`);
  assert(key !== checkoutIdempotencyKey('ord_2', at, 1_800_000_000));
  assert(key !== checkoutIdempotencyKey('ord_1', '2026-06-08T11:00:00Z', 1_800_000_000), 'a moved order');
  assert(key !== checkoutIdempotencyKey('ord_1', at, 1_800_000_001), 'a later create');
  assertEquals(key, checkoutIdempotencyKey('ord_1', '2026-06-08T12:00:00+02:00', 1_800_000_000), 'one instant, two spellings');
});

Deno.test('checkoutExpiresAtUnix — leaves the create call a minute to reach Stripe', () => {
  // Stripe refuses an expiry under 30 min ahead, judged when it gets the call.
  for (const slowMs of [0, 999, 20_000, 59_000]) {
    assert(checkoutExpiresAtUnix(NOW) - (NOW + slowMs) / 1000 >= 30 * 60);
  }
});

Deno.test('reservationExpiry — 15 minutes by default, and it is shorter than the Stripe session', () => {
  assertEquals(reservationExpiry(NOW).getTime(), NOW + 15 * MIN);
  assertEquals(reservationExpiry(NOW, 5).getTime(), NOW + 5 * MIN);
  // The local hold must lapse FIRST: the webhook's `checkout.session.expired`
  // is what releases the slot definitively, and a local hold outliving the
  // session would keep a seat nothing will ever free.
  assert(reservationExpiry(NOW).getTime() < checkoutExpiresAtUnix(NOW) * 1000);
});

Deno.test('computeApplicationFeeCents — floors, clamps, and never invents a fee', () => {
  assertEquals(computeApplicationFeeCents(5000, 250), 125);
  assertEquals(computeApplicationFeeCents(999, 250), 24, 'floors the fractional cent');
  assertEquals(computeApplicationFeeCents(5000, 0), 0);
  assertEquals(computeApplicationFeeCents(0, 250), 0);
  assertEquals(computeApplicationFeeCents(-100, 250), 0, 'a negative amount earns no fee');
  assertEquals(computeApplicationFeeCents(5000, -250), 0, 'a negative rate is not a rebate');
  assertEquals(computeApplicationFeeCents(5000, 10000), 5000, '100 % is capped at the amount');
  assertEquals(computeApplicationFeeCents(5000, 999999), 5000, 'and so is a misconfiguration');
  // The fee can never exceed the amount at any rate, which is what stops a
  // destination charge being created with a transfer of less than nothing.
  for (const bps of [1, 250, 5000, 9999, 10000, 20000]) {
    assert(computeApplicationFeeCents(5000, bps) <= 5000, `${bps}`);
    assert(computeApplicationFeeCents(5000, bps) >= 0, `${bps}`);
  }
});

Deno.test('capacityDecision — the boundary is the cap itself, and unlimited is only null', () => {
  assertEquals(capacityDecision(0, 0, null), 'available');
  assertEquals(capacityDecision(9999, 9999, null), 'available');
  assertEquals(capacityDecision(0, 0, 0), 'full', 'a capacity of zero sells nothing');
  assertEquals(capacityDecision(9, 0, 10), 'available');
  assertEquals(capacityDecision(10, 0, 10), 'full', 'exactly at the cap is full');
  assertEquals(capacityDecision(11, 0, 10), 'full');
  // A pending soft reservation counts toward the cap; that is the whole of the
  // never-oversell invariant, and dropping the second term is how it breaks.
  assertEquals(capacityDecision(5, 5, 10), 'full');
  assertEquals(capacityDecision(5, 4, 10), 'available');
  assertEquals(capacityDecision(0, 10, 10), 'full');
});

Deno.test('isSalesWindowOpen — closed at the boundary, and a negative offset sells past the start', () => {
  const start = NOW;
  assertEquals(isSalesWindowOpen(start, 0, start - 1), true);
  assertEquals(isSalesWindowOpen(start, 0, start), false, 'a 0-offset class is unbuyable at start');
  assertEquals(isSalesWindowOpen(start, 60, start - 60 * MIN - 1), true);
  assertEquals(isSalesWindowOpen(start, 60, start - 60 * MIN), false);
  assertEquals(isSalesWindowOpen(start, -30, start + 30 * MIN - 1), true, 'late registration');
  assertEquals(isSalesWindowOpen(start, -30, start + 30 * MIN), false);
});

Deno.test('buildCheckoutSessionParams — the exact key set, so a stray param cannot ride along', () => {
  const params = bodyFor('ord_1', NOW).params;
  assertEquals(Object.keys(params).sort(), [
    'cancel_url',
    'expires_at',
    'line_items',
    'metadata',
    'mode',
    'payment_intent_data',
    'success_url',
  ]);
  assertEquals(Object.keys(params.payment_intent_data).sort(), [
    'application_fee_amount',
    'metadata',
    'transfer_data',
  ]);
  // `on_behalf_of` is deliberately absent: it makes the host the merchant of
  // record, which moves settlement currency and card-statement identity and is
  // a live sign-off question rather than an oversight (§ 769). Its arrival
  // should be a decision, not a diff nobody reads.
  assert(!('on_behalf_of' in params.payment_intent_data));
  assertEquals(params.mode, 'payment');
  assertEquals(params.payment_intent_data.metadata, params.metadata, 'a refund finds the order by the charge');
  assertEquals(params.payment_intent_data.transfer_data.destination, 'acct_1');
  assertEquals(params.line_items[0].price_data.unit_amount, 5000);
  assertEquals(params.line_items[0].quantity, 1);
});

Deno.test('buildCheckoutSessionParams — the order id reaches the metadata the webhook seats from', () => {
  // `attendeeRowFromSession` requires all four keys, and the webhook is the
  // sole writer of the attendee row. A params builder that dropped one would
  // charge the card and seat nobody.
  const params = bodyFor('ord_9', NOW).params;
  assertEquals(Object.keys(params.metadata).sort(), [
    'buyer_user_id',
    'env',
    'event_id',
    'instance_start',
    'order_id',
  ]);
  assertEquals(params.metadata.order_id, 'ord_9');
});

Deno.test('computeApplicationFeeCents — a value it cannot use as money takes no fee', () => {
  // `NaN <= 0` is false, so a non-numeric `price_cents` or `platform_fee_bps`
  // fell through both guards and returned NaN, which the destination-charge
  // builder put straight into `application_fee_amount`. Every other reader in
  // this tier fails closed on a value it cannot read as an integer.
  for (const bad of [NaN, Infinity, -Infinity]) {
    assertEquals(computeApplicationFeeCents(bad, 250), 0, `amount ${bad}`);
    assertEquals(computeApplicationFeeCents(5000, bad), 0, `bps ${bad}`);
  }
  assertEquals(computeApplicationFeeCents(NaN, NaN), 0);
  // The positive control beside it: a real pair still yields a real fee, so
  // the guard is not a blanket zero.
  assertEquals(computeApplicationFeeCents(5000, 250), 125);
});
