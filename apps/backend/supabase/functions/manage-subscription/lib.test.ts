/// Run with `cd apps/backend && deno test --allow-read supabase/functions/manage-subscription/lib.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { lookUpManagementUrl, readManagementUrl } from './lib.ts';

const PORTAL = 'https://pay.rev.cat/manage/abc';

function answering(status: number, body: unknown, seen: Request[] = []): typeof fetch {
  return ((url: string, init?: RequestInit) => {
    seen.push(new Request(url, init));
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as typeof fetch;
}

Deno.test('readManagementUrl — the customer\'s own page, or null', () => {
  assertEquals(readManagementUrl({ subscriber: { management_url: PORTAL } }), PORTAL);
  for (const url of [null, undefined, 7, '', 'not a url', 'http://pay.rev.cat/x', 'javascript:alert(1)']) {
    assertEquals(readManagementUrl({ subscriber: { management_url: url } }), null, String(url));
  }
  for (const body of [null, {}, { subscriber: null }, 'x']) {
    assertEquals(readManagementUrl(body), null);
  }
});

Deno.test('lookUpManagementUrl — asks about that person only, with the secret key', async () => {
  const seen: Request[] = [];
  const got = await lookUpManagementUrl(
    'user/1',
    'sk_x',
    answering(200, { subscriber: { management_url: PORTAL } }, seen),
  );
  assertEquals(got, { kind: 'found', url: PORTAL });
  assertEquals(seen.length, 1);
  assertEquals(seen[0].method, 'GET');
  assertEquals(seen[0].url, 'https://api.revenuecat.com/v1/subscribers/user%2F1');
  assertEquals(seen[0].headers.get('Authorization'), 'Bearer sk_x');
});

Deno.test('lookUpManagementUrl — no store page is an answer, not a failure', async () => {
  assertEquals(
    await lookUpManagementUrl('u', 'k', answering(200, { subscriber: { management_url: null } })),
    { kind: 'found', url: null },
  );
});

Deno.test('lookUpManagementUrl — a refusal or an outage is a failure', async () => {
  for (const status of [401, 404, 429, 500]) {
    assertEquals(await lookUpManagementUrl('u', 'k', answering(status, {})), { kind: 'failed' });
  }
  const down = (() => Promise.reject(new TypeError('down'))) as typeof fetch;
  assertEquals(await lookUpManagementUrl('u', 'k', down), { kind: 'failed' });
});

Deno.test('someone with no purchase is answered before RevenueCat is asked', async () => {
  const src = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
  const free = src.indexOf("profile.subscription_tier === 'free'");
  const ask = src.indexOf('await lookUpManagementUrl(user.id');
  assert(free !== -1 && ask !== -1 && free < ask, 'a GET creates a customer RevenueCat never knew');
});
