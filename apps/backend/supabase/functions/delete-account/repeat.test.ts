/// A repeated delete-account request, after the account is gone (decisions
/// § 3186). Driven through the real supabase-js client over a stubbed fetch,
/// so it is Auth's answers that are judged and not a hand-made error object.
/// The bodies are the ones Auth's `/user` sends for each case.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import { isDeletedAccountToken } from './lib.ts';

async function errorFor(answer: () => Response): Promise<unknown> {
	const client = createClient('http://127.0.0.1:24321', 'test-key', {
		auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
		global: {
			headers: { Authorization: 'Bearer a.b.c' },
			fetch: () => Promise.resolve().then(answer),
		},
	});
	const { data, error } = await client.auth.getUser();
	assertEquals(data.user, null);
	return error;
}

const refusal = (code: string, status = 403) => () =>
	Response.json({ code: status, error_code: code, msg: code }, { status });

Deno.test('a good token whose user is gone is a deleted account', async () => {
	assert(isDeletedAccountToken(await errorFor(refusal('user_not_found'))));
	assert(
		isDeletedAccountToken(
			await errorFor(() =>
				Response.json({ code: 'user_not_found', message: 'gone' }, {
					status: 403,
					headers: { 'x-supabase-api-version': '2024-01-01' },
				})
			),
		),
	);
});

const REFUSALS: Record<string, () => Response> = {
	'a forged or expired token': refusal('bad_jwt'),
	'a revoked session of a live account': refusal('session_not_found'),
	'a banned user': refusal('user_banned'),
	'no token': refusal('no_authorization', 401),
	'a missing user on another status': refusal('user_not_found', 404),
	'Auth down, whatever its body says': refusal('user_not_found', 503),
	'Auth failing': refusal('unexpected_failure', 500),
	'too many requests': refusal('over_request_rate_limit', 429),
	'a refusal with no code': () =>
		Response.json({ code: 403, msg: 'User from sub claim in JWT does not exist' }, { status: 403 }),
	'a page that is not from Auth': () => new Response('<html>user_not_found</html>', { status: 403 }),
	'Auth unreachable': () => {
		throw new TypeError('connection refused');
	},
};

for (const [name, answer] of Object.entries(REFUSALS)) {
	Deno.test(`${name} is not a deleted account`, async () => {
		const error = await errorFor(answer);
		assert(error, 'getUser must have failed');
		assertEquals(isDeletedAccountToken(error), false);
	});
}

Deno.test('no error is not a deleted account', () => {
	assertEquals(isDeletedAccountToken(null), false);
});

Deno.test('the handler says yes only through isDeletedAccountToken, before it touches anything', async () => {
	const src = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
	const ask = src.indexOf('await userClient.auth.getUser()');
	const yes = src.indexOf('if (isDeletedAccountToken(userError)) return Response.json({ ok: true });');
	const no = src.indexOf("{ error: 'unauthorized' }", yes);
	const spend = src.indexOf('await spendRateLimitSlot(');
	assert(ask !== -1 && ask < yes && yes < no && no < spend);
	assertEquals(src.split('Response.json({ ok: true })').length - 1, 2);
});
