/// Run with `cd apps/backend && deno test supabase/functions/strava-import/connect_exchange.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { exchangeStravaCode } from './connect_exchange.ts';

const CLIENT = { id: '1234', secret: 'shh' };
const TOKENS = {
	token_type: 'Bearer',
	access_token: 'at',
	refresh_token: 'rt',
	expires_at: 1_800_000_000,
	expires_in: 21600,
	athlete: { id: 42, firstname: 'A' },
	scope: 'read,activity:read_all',
};

type Call = { url: string; init: RequestInit | undefined };

function answering(reply: () => Response | Promise<Response>): { calls: Call[]; fetchImpl: typeof fetch } {
	const calls: Call[] = [];
	const fetchImpl = ((input: string | URL | Request, init?: RequestInit) => {
		calls.push({ url: String(input), init });
		return Promise.resolve().then(reply);
	}) as typeof fetch;
	return { calls, fetchImpl };
}

const json = (body: unknown, status = 200) => () => Response.json(body, { status });

Deno.test('the code is posted to Strava once, as an authorization_code grant with the client credentials', async () => {
	const { calls, fetchImpl } = answering(json(TOKENS));
	await exchangeStravaCode('the-code', CLIENT, fetchImpl);
	assertEquals(calls.length, 1);
	assertEquals(calls[0].url, 'https://www.strava.com/oauth/token');
	assertEquals(calls[0].init?.method, 'POST');
	assertEquals(new Headers(calls[0].init?.headers).get('content-type'), 'application/json');
	assertEquals(JSON.parse(calls[0].init?.body as string), {
		client_id: '1234',
		client_secret: 'shh',
		code: 'the-code',
		grant_type: 'authorization_code',
	});
});

Deno.test('a token set comes back as the fields the handler stores, and nothing else Strava sent', async () => {
	const { fetchImpl } = answering(json(TOKENS));
	assertEquals(await exchangeStravaCode('c', CLIENT, fetchImpl), {
		ok: true,
		tokens: {
			access_token: 'at',
			refresh_token: 'rt',
			expires_at: 1_800_000_000,
			athlete: { id: 42 },
			scope: 'read,activity:read_all',
		},
	});
});

Deno.test('a token set with no scope is kept without one, for the scope gate to refuse', async () => {
	const { scope: _scope, ...unscoped } = TOKENS;
	const { fetchImpl } = answering(json(unscoped));
	const result = await exchangeStravaCode('c', CLIENT, fetchImpl);
	assertEquals(result.ok && 'scope' in result.tokens, false);
	assertEquals(result.ok && result.tokens.athlete.id, 42);
});

Deno.test('a code Strava refuses is a refusal with its status, and the body is not carried', async () => {
	for (const status of [400, 401, 429, 500, 503]) {
		const { fetchImpl } = answering(
			json({ message: 'Bad Request', errors: [{ resource: 'AuthorizationCode', code: 'invalid' }] }, status),
		);
		assertEquals(await exchangeStravaCode('c', CLIENT, fetchImpl), { ok: false, reason: 'refused', status });
	}
});

Deno.test('a refusal that happens to carry tokens is still a refusal', async () => {
	const { fetchImpl } = answering(json(TOKENS, 400));
	assertEquals(await exchangeStravaCode('c', CLIENT, fetchImpl), { ok: false, reason: 'refused', status: 400 });
});

Deno.test('a request that never reaches Strava is unreachable, not a throw', async () => {
	const { fetchImpl } = answering(() => {
		throw new TypeError('error sending request');
	});
	assertEquals(await exchangeStravaCode('c', CLIENT, fetchImpl), { ok: false, reason: 'unreachable' });
});

Deno.test('a 200 that is not JSON is malformed, not a throw', async () => {
	const { fetchImpl } = answering(() => new Response('<html>gateway</html>', { status: 200 }));
	assertEquals(await exchangeStravaCode('c', CLIENT, fetchImpl), { ok: false, reason: 'malformed' });
});

Deno.test('a 200 missing any field the connect goes on to read is malformed', async () => {
	const broken: unknown[] = [
		null,
		[],
		'ok',
		{},
		{ ...TOKENS, access_token: undefined },
		{ ...TOKENS, access_token: '' },
		{ ...TOKENS, refresh_token: undefined },
		{ ...TOKENS, refresh_token: '' },
		{ ...TOKENS, expires_at: undefined },
		{ ...TOKENS, expires_at: '1800000000' },
		{ ...TOKENS, athlete: undefined },
		{ ...TOKENS, athlete: null },
		{ ...TOKENS, athlete: {} },
		{ ...TOKENS, athlete: { id: '42' } },
		{ ...TOKENS, athlete: { id: 4.2 } },
		{ ...TOKENS, scope: ['read'] },
	];
	for (const body of broken) {
		const { fetchImpl } = answering(json(body));
		assertEquals(
			await exchangeStravaCode('c', CLIENT, fetchImpl),
			{ ok: false, reason: 'malformed' },
			JSON.stringify(body),
		);
	}
});
