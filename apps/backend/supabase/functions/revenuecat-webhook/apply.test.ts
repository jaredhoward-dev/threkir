/// `applyRevenueCatEvent` against a fake client: what it writes, and that a
/// profile it could not read is a 500 and never a write.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { applyRevenueCatEvent } from './apply.ts';

const USER = '00000000-0000-4000-8000-000000000001';

function fakeDb(read: { data: { subscription_tier: string } | null; error: { code: string } | null }) {
  const writes: Record<string, unknown>[] = [];
  const db = {
    from: () => ({
      select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve(read), single: () => Promise.resolve(read) }) }),
      update: (patch: Record<string, unknown>) => {
        writes.push(patch);
        const done = { error: null, or: () => Promise.resolve({ error: null }) };
        return { eq: () => done };
      },
    }),
  };
  return { db: db as unknown as DbClient, writes };
}

for (const type of ['EXPIRATION', 'RENEWAL', 'PRODUCT_CHANGE']) {
  Deno.test(`${type}: a tier that could not be read is a 500 and nothing is written`, async () => {
    const { db, writes } = fakeDb({ data: null, error: { code: '57014' } });
    const res = await applyRevenueCatEvent(db, { type, app_user_id: USER, product_id: 'pro_monthly' }, USER, 1);
    assertEquals(writes, []);
    assertEquals(res.status, 500);
  });
}

Deno.test('a lifetime tier that was read survives an expiry of a parallel plan', async () => {
  const { db, writes } = fakeDb({ data: { subscription_tier: 'lifetime' }, error: null });
  const res = await applyRevenueCatEvent(db, { type: 'EXPIRATION', app_user_id: USER }, USER, 1);
  assertEquals(res.status, 200);
  assertEquals(writes, [{ billing_issue_at: null }]);
});

Deno.test('an account with no profile row is final, not retried', async () => {
  const { db } = fakeDb({ data: null, error: null });
  const res = await applyRevenueCatEvent(db, { type: 'EXPIRATION', app_user_id: USER }, USER, 1);
  assertEquals(res.status, 200);
});
