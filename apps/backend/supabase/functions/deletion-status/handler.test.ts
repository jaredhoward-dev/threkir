/// Run with `cd apps/backend && deno test --no-check --allow-read supabase/functions/deletion-status/handler.test.ts`.
///
/// `gone: true` erases the only copy of a phone's unsynced runs, so every
/// answer Auth can give is listed here with what it becomes (decisions § 3421).

import { assertEquals, assertNotEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { accountGone, deletionTicket, type DeletionStatusDeps, makeDeletionStatusHandler } from './handler.ts';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const SECRET = 'test-secret';

const authError = (status: number, code?: string, name = 'AuthApiError') => ({ name, status, code });

const denied = () => Response.json({ error: 'rate_limit_exceeded' }, { status: 429 });

function handler(over: Partial<DeletionStatusDeps> = {}) {
  const looked: string[] = [];
  const run = makeDeletionStatusHandler({
    secret: () => SECRET,
    resolveUser: () => Promise.resolve(USER),
    limitUser: () => Promise.resolve(null),
    limitAddress: () => Promise.resolve(null),
    ...over,
    lookUp: (id) => {
      looked.push(id);
      return over.lookUp?.(id) ?? Promise.resolve({ user: null, error: authError(404, 'user_not_found') });
    },
  });
  const post = async (body: unknown) => {
    const res = await run(new Request('http://x/', { method: 'POST', body: JSON.stringify(body) }));
    return { status: res.status, body: await res.json() };
  };
  return { run, post, looked };
}

const ask = async () => ({ user_id: USER, ticket: await deletionTicket(USER, SECRET) });

Deno.test('only an Auth 404 user_not_found is gone', () => {
  assertEquals(accountGone({ user: null, error: authError(404, 'user_not_found') }), true);
});

Deno.test('an account that exists, banned included, is not gone', () => {
  assertEquals(accountGone({ user: { id: USER }, error: null }), false);
  assertEquals(accountGone({ user: { id: USER, banned_until: '2099-01-01T00:00:00Z' }, error: null }), false);
});

for (
  const [what, error] of [
    ['a rejected server key', authError(401, 'no_authorization')],
    ['a key without the admin role', authError(403, 'not_admin')],
    ['a bad token', authError(403, 'bad_jwt')],
    ['an ended session', authError(403, 'session_not_found')],
    ['a banned user', authError(403, 'user_banned')],
    ['a refresh token no longer known', authError(400, 'refresh_token_not_found')],
    ['a user_not_found with another status', authError(403, 'user_not_found')],
    ['a rate limit', authError(429, 'over_request_rate_limit')],
    ['a 404 with no code, as a proxy gives', authError(404)],
    ['an outage', authError(503, undefined, 'AuthRetryableFetchError')],
    ['an outage that names the code', authError(404, 'user_not_found', 'AuthRetryableFetchError')],
    ['no error at all', null],
    ['a thrown string', 'user_not_found'],
  ] as const
) {
  Deno.test(`${what} is no answer`, async () => {
    assertEquals(accountGone({ user: null, error }), null);
    const h = handler({ lookUp: () => Promise.resolve({ user: null, error }) });
    assertEquals(await h.post(await ask()), { status: 503, body: { error: 'unavailable' } });
  });
}

Deno.test('a lookup that throws is no answer', async () => {
  const h = handler({ lookUp: () => Promise.reject(new Error('network')) });
  assertEquals((await h.post(await ask())).status, 503);
});

Deno.test('a valid ticket is answered both ways', async () => {
  assertEquals(await handler().post(await ask()), { status: 200, body: { gone: true } });
  const h = handler({ lookUp: () => Promise.resolve({ user: { id: USER }, error: null }) });
  assertEquals(await h.post(await ask()), { status: 200, body: { gone: false } });
});

Deno.test('a wrong ticket, or another account\'s, is refused before the lookup', async () => {
  const h = handler();
  const { ticket } = await ask();
  assertEquals((await h.post({ user_id: OTHER, ticket })).status, 403);
  assertEquals((await h.post({ user_id: USER, ticket: '' })).status, 403);
  assertEquals((await h.post({ user_id: USER, ticket: await deletionTicket(USER, 'rotated') })).status, 403);
  assertEquals(h.looked, []);
});

Deno.test('a malformed question is refused', async () => {
  const h = handler();
  for (const body of [null, {}, { user_id: USER }, { user_id: 'x', ticket: 'y' }, { user_id: `${USER}/..`, ticket: 'y' }]) {
    assertEquals((await h.post(body)).status, 400);
  }
  assertEquals((await h.run(new Request('http://x/'))).status, 405);
  assertEquals(h.looked, []);
});

Deno.test('a ticket is issued to the signed-in account only', async () => {
  assertEquals(await handler().post({ issue: true }), {
    status: 200,
    body: { ticket: await deletionTicket(USER, SECRET) },
  });
  assertEquals((await handler({ resolveUser: () => Promise.resolve(null) }).post({ issue: true })).status, 401);
  assertNotEquals(await deletionTicket(USER, SECRET), await deletionTicket(OTHER, SECRET));
});

Deno.test('issuing names the session\'s account, never one in the body', async () => {
  const res = await handler().post({ issue: true, user_id: OTHER });
  assertEquals(res.body.ticket, await deletionTicket(USER, SECRET));
});

Deno.test('both questions are rate-limited', async () => {
  assertEquals((await handler({ limitUser: () => Promise.resolve(denied()) }).post({ issue: true })).status, 429);
  const h = handler({ limitAddress: () => Promise.resolve(denied()) });
  assertEquals((await h.post(await ask())).status, 429);
  assertEquals(h.looked, []);
});
