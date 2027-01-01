/// Run with `cd apps/backend && deno test supabase/functions/manage-subscription/lib.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { lookUpManagementUrl, readManagementUrl, subscriptionToManage } from './lib.ts';

const PORTAL = 'https://pay.rev.cat/manage/abc';
const LIST = { items: [{ id: 'sub1', gives_access: true, auto_renewal_status: 'will_renew' }] };

function answering(
  replies: { status: number; body: unknown }[],
  seen: Request[] = [],
): typeof fetch {
  return ((url: string, init?: RequestInit) => {
    const { status, body } = replies[seen.length];
    seen.push(new Request(url, init));
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as typeof fetch;
}

Deno.test('subscriptionToManage — the one that will charge again comes first', () => {
  const lapsed = { id: 'old', gives_access: false, status: 'expired' };
  const retry = { id: 'retry', gives_access: false, status: 'in_billing_retry' };
  const ending = { id: 'ending', gives_access: true, auto_renewal_status: 'will_not_renew' };
  const renewing = { id: 'renewing', gives_access: true, auto_renewal_status: 'will_renew' };
  assertEquals(subscriptionToManage({ items: [lapsed, retry, ending, renewing] }), 'renewing');
  assertEquals(subscriptionToManage({ items: [lapsed, retry, ending] }), 'ending');
  assertEquals(subscriptionToManage({ items: [lapsed, retry] }), 'retry');
  assertEquals(subscriptionToManage({ items: [lapsed] }), null);
  for (const body of [null, {}, { items: 'x' }, { items: [null, { gives_access: true }] }]) {
    assertEquals(subscriptionToManage(body), null);
  }
});

Deno.test('readManagementUrl — an https page or null', () => {
  assertEquals(readManagementUrl({ management_url: PORTAL }), PORTAL);
  for (const url of [null, undefined, 7, '', 'not a url', 'http://pay.rev.cat/x', 'javascript:alert(1)']) {
    assertEquals(readManagementUrl({ management_url: url }), null, String(url));
  }
  assertEquals(readManagementUrl(null), null);
});

Deno.test('lookUpManagementUrl — asks for that person\'s subscription, then its link', async () => {
  const seen: Request[] = [];
  const got = await lookUpManagementUrl(
    'user/1',
    'sk_x',
    answering([{ status: 200, body: LIST }, { status: 200, body: { management_url: PORTAL } }], seen),
  );
  assertEquals(got, { kind: 'found', url: PORTAL });
  const base = 'https://api.revenuecat.com/v2/projects/proj437d415d';
  assertEquals(seen.map((r) => r.url), [
    `${base}/customers/user%2F1/subscriptions?limit=100`,
    `${base}/subscriptions/sub1/authenticated_management_url`,
  ]);
  for (const r of seen) {
    assertEquals(r.method, 'GET');
    assertEquals(r.headers.get('Authorization'), 'Bearer sk_x');
  }
});

Deno.test('lookUpManagementUrl — someone RevenueCat does not know has nothing to manage', async () => {
  for (const reply of [{ status: 404, body: {} }, { status: 200, body: { items: [] } }]) {
    const seen: Request[] = [];
    assertEquals(await lookUpManagementUrl('u', 'k', answering([reply], seen)), {
      kind: 'found',
      url: null,
    });
    assertEquals(seen.length, 1);
  }
});

Deno.test('lookUpManagementUrl — a refusal or an outage at either step is a failure', async () => {
  for (const status of [401, 403, 429, 500]) {
    assertEquals(await lookUpManagementUrl('u', 'k', answering([{ status, body: {} }])), { kind: 'failed' });
    assertEquals(
      await lookUpManagementUrl('u', 'k', answering([{ status: 200, body: LIST }, { status, body: {} }])),
      { kind: 'failed' },
    );
  }
  const down = (() => Promise.reject(new TypeError('down'))) as typeof fetch;
  assertEquals(await lookUpManagementUrl('u', 'k', down), { kind: 'failed' });
});
