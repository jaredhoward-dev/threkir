/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/_shared/stripe_environment.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { buildCheckoutSessionParams } from '../events-checkout/lib.ts';
import { buildDonationSessionParams } from '../donations-checkout/lib.ts';
import { LOCAL_ENVIRONMENT, ownEnvironments, paymentOrigin, stripeEnvironment } from './stripe_environment.ts';

Deno.test('a hosted project is its own mark; every local address is the same one', () => {
  assertEquals(stripeEnvironment('https://abcdefgh.supabase.co'), 'abcdefgh.supabase.co');
  for (const url of ['http://kong:8000', 'http://127.0.0.1:24321', 'https://127.0.0.1', 'https://mac.local', 'https://kong', 'nonsense', '', undefined]) {
    assertEquals(stripeEnvironment(url), LOCAL_ENVIRONMENT, String(url));
  }
});

Deno.test('only a payment carrying this deployment\'s own mark is ours', () => {
  assertEquals(paymentOrigin({ env: 'a.co' }, ['a.co']), 'ours');
  assertEquals(paymentOrigin({ env: 'b.co' }, ['a.co']), 'other');
  assertEquals(paymentOrigin({ env: LOCAL_ENVIRONMENT }, ['a.co']), 'other');
  assertEquals(paymentOrigin({ env: 'a.co' }, [LOCAL_ENVIRONMENT]), 'other');
  assertEquals(paymentOrigin({ env: LOCAL_ENVIRONMENT }, [LOCAL_ENVIRONMENT]), 'unknown');
  assertEquals(paymentOrigin({}, ['a.co']), 'unknown');
  assertEquals(paymentOrigin({ env: '' }, ['a.co']), 'unknown');
});

Deno.test('after a move, payments with a former host\'s mark are still ours', async () => {
  const now = 'https://new.supabase.co';
  const own = ownEnvironments(now, ' Old.supabase.co,,older.supabase.co , local');
  assertEquals(own, ['new.supabase.co', 'old.supabase.co', 'older.supabase.co']);
  assertEquals(paymentOrigin({ env: 'old.supabase.co' }, own), 'ours');
  assertEquals(paymentOrigin({ env: 'preview.supabase.co' }, own), 'other');
  assertEquals(paymentOrigin({ env: LOCAL_ENVIRONMENT }, own), 'other');
  for (const unset of [undefined, '']) assertEquals(ownEnvironments(now, unset), ['new.supabase.co']);
  assertEquals(ownEnvironments('http://kong:8000', 'old.supabase.co'), [LOCAL_ENVIRONMENT], 'a local copy of us is not us');
  for (const fn of ['stripe-events-webhook', 'events-cancel', 'events-refund-sweep']) {
    const src = await Deno.readTextFile(new URL(`../${fn}/index.ts`, import.meta.url));
    assert(src.includes("ownEnvironments(Deno.env.get('SUPABASE_URL'), Deno.env.get('STRIPE_FORMER_HOSTS'))"), fn);
  }
});

Deno.test('both checkouts mark the session and the payment', async () => {
  const common = { amountCents: 1, currency: 'usd', productName: 'x', applicationFeeCents: 0, successUrl: 's', cancelUrl: 'c' };
  const seat = buildCheckoutSessionParams({
    ...common,
    hostAccountId: 'acct',
    expiresAtUnix: 1,
    metadata: { event_id: 'e', instance_start: 'i', buyer_user_id: 'b', order_id: 'o', env: 'a.co' },
  });
  const gift = buildDonationSessionParams({
    ...common,
    ownerAccountId: 'acct',
    metadata: { kind: 'donation', donation_id: 'd', fundraiser_id: 'f', env: 'a.co' },
  });
  for (const p of [seat, gift]) assertEquals([p.metadata.env, p.payment_intent_data.metadata.env], ['a.co', 'a.co']);
  for (const fn of ['events-checkout', 'donations-checkout']) {
    const src = await Deno.readTextFile(new URL(`../${fn}/index.ts`, import.meta.url));
    assert(src.includes("env: stripeEnvironment(Deno.env.get('SUPABASE_URL'))"), `${fn} does not mark its payments`);
  }
});
