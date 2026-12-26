/// Run with `cd apps/backend && deno test --allow-read supabase/functions/events-checkout/moved_session.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { retireMovedSession } from './moved_session.ts';

const IDS = { orderId: 'order-1', oldSessionId: 'cs_old', newSessionId: 'cs_new' };

function run(expire: () => Promise<unknown>, retrieve: () => Promise<{ status: string | null }>) {
  const writes: unknown[][] = [];
  const chain = {
    update: (v: unknown) => (writes.push(['update', v]), chain),
    eq: (c: string, v: unknown) => (writes.push(['eq', c, v]), chain),
    then: (ok: (r: unknown) => void) => ok({ error: null }),
  };
  const service = { from: () => chain } as unknown as DbClient;
  const expired: string[] = [];
  const result = retireMovedSession(service, {
    expire: (id) => (expired.push(id), expire()),
    retrieve,
  }, IDS);
  return { result, writes, expired };
}

const refuse = () => Promise.reject(new Error('only open sessions can be expired'));
const RESTORED = [
  ['update', { stripe_checkout_session_id: 'cs_old' }],
  ['eq', 'id', 'order-1'],
  ['eq', 'stripe_checkout_session_id', 'cs_new'],
];

Deno.test('the old session is closed and the order keeps its new one', async () => {
  const r = run(() => Promise.resolve({}), refuse);
  assertEquals(await r.result, true);
  assertEquals(r.expired, ['cs_old']);
  assertEquals(r.writes, []);
});

Deno.test('a racing click that closed it first is a success', async () => {
  const r = run(refuse, () => Promise.resolve({ status: 'expired' }));
  assertEquals(await r.result, true);
  assertEquals(r.writes, []);
});

Deno.test('an old session just paid refuses the new one and goes back on the order', async () => {
  const r = run(refuse, () => Promise.resolve({ status: 'complete' }));
  assertEquals(await r.result, false);
  assertEquals(r.writes, RESTORED);
});

Deno.test('Stripe not answering refuses too', async () => {
  const r = run(refuse, refuse);
  assertEquals(await r.result, false);
  assertEquals(r.writes, RESTORED);
});
