/// Run with `cd apps/backend && deno test --allow-read supabase/functions/events-checkout/wiring.test.ts`.
///
/// Source-grep guards in the `delete-account/wiring.test.ts` idiom. The
/// handler itself needs a live Supabase plus operator `sk_test_` keys to
/// exercise, but the idempotency contract is positional and readable off
/// the source — and it is the half `lib.test.ts` cannot see.

import { assert } from 'https://deno.land/std@0.224.0/assert/mod.ts';

const SRC = await Deno.readTextFile(new URL('./index.ts', import.meta.url));

Deno.test('one expiry goes into the body and into the key', () => {
  // Stripe joins an idempotency key to its body, so an expiry sampled twice
  // could send one key with two bodies.
  assert(/const expiresAtUnix = checkoutExpiresAtUnix\(Date\.now\(\)\);/.test(SRC));
  assert(/^\s*expiresAtUnix,$/m.test(SRC), 'the body must carry that expiry');
  assert(/idempotencyKey: checkoutIdempotencyKey\(orderId, instanceStart, expiresAtUnix\)/.test(SRC));
});

Deno.test('every session is opened and closed by session.ts', () => {
  // The branches are driven in session.test.ts. What a fake cannot see is that
  // the handler has no path of its own around them.
  assert(!SRC.includes('sessions.expire(') && !SRC.includes('sessions.retrieve('));
  assert(!/from\('event_orders'\)\s*\.(insert|update)\(/.test(SRC), 'index.ts writes no order itself');
  const create = SRC.indexOf('stripe.checkout.sessions.create(');
  assert(create > SRC.indexOf('create: () => {'), 'the create call belongs to the request openCheckout runs');
  assert(/if \('error' in outcome\) \{\s*return Response\.json\(\{ error: outcome\.error \}/.test(SRC));
});

Deno.test('a buyer who has paid for the date is refused before any hold is read or session opened', () => {
  const at = SRC.indexOf('await gateAlreadyPaid(service, eventId, instanceStart, user.id)');
  assert(at !== -1, 'the paid gate is gone, or asks about somebody else');
  assert(at < SRC.indexOf("from('event_orders')") && at < SRC.indexOf('await openCheckout('));
  assert(/if \(paid && 'error' in paid\) \{\s*return Response\.json/.test(SRC));
});

Deno.test('a pending order that cannot be read is a refusal, not "no hold"', () => {
  assert(/if \(pendingErr\) \{[^}]*return Response\.json\(\{ error: 'checkout_failed' \}, \{ status: 500 \}\);/.test(SRC));
});

Deno.test('the sales window is graded on the occurrence being bought', () => {
  // `events.starts_at` is the SERIES row — the first occurrence. Grading the
  // window on it closed every later occurrence of a recurring class the
  // instant the first one began, so a weekly paid class was permanently
  // `sales_closed` from week two on while its pricing, capacity and refund
  // policy all resolved per instance. `events-cancel` already measures its
  // refund cutoff from `instanceStart`.
  const call = SRC.match(/isSalesWindowOpen\(\s*([^\n,]+),/);
  assert(call, 'no isSalesWindowOpen call found — has the gate moved?');
  assert(
    call[1].trim() === 'Date.parse(instanceStart)',
    `the window must bound the requested occurrence, got: ${call[1]}`,
  );
  // The series column is what the bug read; nothing in the handler may go
  // back to it. Paired with the positive above so an emptied file cannot
  // satisfy this on its own.
  assert(
    !SRC.includes('event.starts_at'),
    'the handler must not grade or price anything off the series starts_at',
  );
});

Deno.test('the capacity precheck is handed the caller, so their own offer is left out', () => {
  // The precheck itself is driven against a fake client in capacity.test.ts;
  // the call site is what a fake cannot see.
  assert(
    /precheckCapacity\(\s*service,\s*eventId,\s*instanceStart,[\s\S]*?user\.id,\s*\);/.test(SRC),
    'the caller id must be passed so their own offer is excluded',
  );
  assert(/from '\.\/capacity\.ts'/.test(SRC), 'index.ts no longer uses the shared precheck');
});

Deno.test('an unreadable hold refuses the sale instead of selling the seat', () => {
  const call = SRC.indexOf("if (capacityOutcome === 'unknown')");
  assert(call !== -1, "the 'unknown' precheck outcome is not handled");
  assert(
    call < SRC.indexOf('checkout.sessions.create('),
    'the refusal must come before a session is opened',
  );
});

Deno.test('the occurrence gate runs on the request instant before pricing, any hold or any session', () => {
  // `instance_start` is client-supplied. Pricing resolves to the series
  // default for any instant, so the gate has to stand ahead of it, and ahead
  // of the capacity count, the Stripe create and the order write (§ 1921).
  // The gate's own behaviour is driven against a fake client in
  // occurrence.test.ts; where it is called is what a fake cannot see.
  const call = SRC.match(/await gateOccurrence\(([^)]*)\)/);
  assert(call, 'events-checkout no longer asks whether the instant is an occurrence');
  assert(
    call[1].replace(/\s+/g, ' ').trim() ===
      'service, eventId, instanceStart, event.recurrence_until',
    `the gate must grade the requested instant, got: ${call[1]}`,
  );
  const at = SRC.indexOf('await gateOccurrence(');
  for (const later of [
    "from('event_pricing')",
    'precheckCapacity(',
    'checkout.sessions.create(',
    "from('event_orders')",
  ]) {
    const idx = SRC.indexOf(later);
    assert(idx !== -1, `${later} is gone from the handler — has the flow changed?`);
    assert(at < idx, `the occurrence gate must run before ${later}`);
  }
  assert(
    /if \(refusal\) \{\s*return Response\.json\(\{ error: refusal\.error \}, \{ status: refusal\.status \}\);/
      .test(SRC),
    'a refusal from the gate must end the request',
  );
});

Deno.test('the block gate asks about the signed-in caller, before any service-role read or any charge', () => {
  const call = SRC.match(/await gateBlock\(([^)]*)\)/);
  assert(call, 'events-checkout no longer asks whether a block refuses this buyer');
  assert(
    call[1].replace(/\s+/g, ' ').trim() === 'service, eventId, instanceStart, user.id',
    `the gate must grade the caller and the requested date, got: ${call[1]}`,
  );
  const at = SRC.indexOf('await gateBlock(');
  for (const later of ["select('host_user_id", 'await gateOccurrence(', 'checkout.sessions.create(']) {
    const idx = SRC.indexOf(later);
    assert(idx !== -1, `${later} is gone from the handler`);
    assert(at < idx, `the block gate must run before ${later}`);
  }
  assert(
    /if \(blocked\) \{\s*return Response\.json\(\{ error: blocked\.error \}, \{ status: blocked\.status \}\);/
      .test(SRC),
    'a refusal from the gate must end the request',
  );
});

Deno.test('the metadata spells the instant one way, as the key does', () => {
  assert(/instance_start: new Date\(instanceStart\)\.toISOString\(\),\s*buyer_user_id/.test(SRC));
});

Deno.test('the refund policy read with the price goes on the order, and a held order is read with its own', () => {
  assert(/\.select\('instance_start, [^']*\brefund_policy\b[^']*'\)\s*\.eq\('event_id', eventId\)/.test(SRC));
  assert(/terms: \{[^}]*\brefund_policy: pricing\.refund_policy,/.test(SRC));
  assert(/'id, created_at, reserved_until, [^']*\brefund_policy\b[^']*'/.test(SRC));
});

Deno.test('the terms shown are graded against the price row sold from, before any hold is read or session opened', () => {
  const at = SRC.indexOf('gateShownTerms(body.shown, pricing)');
  assert(at !== -1, 'the handler no longer asks what the buyer was shown');
  assert(at > SRC.indexOf('selectEffectivePricing(rows, instanceStart)'));
  // A buyer who has paid is told that first, whatever their page shows.
  assert(at > SRC.indexOf('await gateAlreadyPaid('));
  // A resumed checkout goes through the same gate as a new one.
  assert(at < SRC.indexOf("from('event_orders')") && at < SRC.indexOf('await openCheckout('));
  assert(/if \(changed\) \{\s*return Response\.json\(\{ error: changed\.error \}, \{ status: changed\.status \}\);/.test(SRC));
});
