/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/_shared/strava_refresh_refusal.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fetchStravaActivityWithGrant, refreshStravaToken } from './strava.ts';
import { readStravaRefreshRefusal } from './strava_refresh_refusal.ts';
import { refreshExpiringStravaTokens } from '../refresh-tokens/lib.ts';

interface RefusalCase {
	name: string;
	status: number;
	body: string;
	grantRefused: boolean;
	names: string;
}

const CASES: RefusalCase[] = JSON.parse(
	Deno.readTextFileSync(new URL('../../../../../fixtures/strava_refresh_refusals.json', import.meta.url)),
).cases;

// deno-lint-ignore no-explicit-any
const UNTOUCHED: any = new Proxy({}, {
	get: (_, prop) => {
		throw new Error(`the database was asked for ${String(prop)}`);
	},
});

/// Runs [body] with the two credentials as given, Strava scripted, and what
/// was logged as an error collected.
async function withStrava(
	credentials: { id?: string; secret?: string },
	answer: (url: string) => Response,
	body: (seen: { urls: string[]; errors: string[] }) => Promise<void>,
) {
	const seen = { urls: [] as string[], errors: [] as string[] };
	const names = { STRAVA_CLIENT_ID: credentials.id, STRAVA_CLIENT_SECRET: credentials.secret };
	const before = Object.keys(names).map((name) => [name, Deno.env.get(name)] as const);
	const set = (name: string, value: string | undefined) =>
		value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value);
	const original = { fetch: globalThis.fetch, error: console.error };
	for (const [name, value] of Object.entries(names)) set(name, value);
	globalThis.fetch = ((url: string | URL | Request) => {
		seen.urls.push(String(url));
		return Promise.resolve(answer(String(url)));
	}) as typeof fetch;
	console.error = (...args: unknown[]) => {
		seen.errors.push(JSON.stringify(args));
	};
	try {
		await body(seen);
	} finally {
		globalThis.fetch = original.fetch;
		console.error = original.error;
		for (const [name, value] of before) set(name, value);
	}
}

const SET = { id: '1', secret: 'fake-secret' };

Deno.test('every shared case is judged as the worker judges it', () => {
	assert(CASES.length > 0);
	for (const c of CASES) {
		assertEquals(
			readStravaRefreshRefusal(c.status, c.body),
			{ grantRefused: c.grantRefused, names: c.names },
			c.name,
		);
	}
});

Deno.test('only a refused refresh token ends a link; any other 4xx is reported and keeps it', async () => {
	for (const c of CASES) {
		await withStrava(SET, () => new Response(c.body, { status: c.status }), async ({ errors }) => {
			const ended: string[] = [];
			let kept = 0;
			const token = await refreshStravaToken(UNTOUCHED, 'u', 'rt-stored', (reason) => {
				ended.push(reason);
				return Promise.resolve();
			}, () => {
				kept++;
				return Promise.resolve();
			});
			assertEquals(token, null, c.name);
			assertEquals(ended, c.grantRefused ? ['invalid_grant'] : [], c.name);
			const ours = !c.grantRefused && c.status < 500 && c.status !== 429;
			assertEquals(errors.length, ours ? 1 : 0, c.name);
			assertEquals(kept, ours ? 1 : 0, c.name);
			for (const secret of ['rt-stored', 'fake-secret', 'abc=123']) {
				assert(!errors.join().includes(secret), `${c.name}: a value reached the log`);
			}
		});
	}
});

const BLANK: Array<{ id?: string; secret?: string }> = [{}, { id: '1' }, { secret: 'fake' }, { id: ' ', secret: 'fake' }];
const EXPIRED = { access_token: 'old', refresh_token: 'r', token_expiry: '2020-01-01T00:00:00Z' };

Deno.test('the sweep without credentials reads nothing, asks nothing and says so', async () => {
	for (const credentials of BLANK) {
		await withStrava(credentials, () => new Response(), async ({ urls, errors }) => {
			assertEquals(await refreshExpiringStravaTokens(UNTOUCHED), { refreshed: 0 });
			assertEquals(urls, []);
			assertEquals(errors.length, 1);
			assert(errors[0].includes('STRAVA_CLIENT_ID'));
		});
	}
});

Deno.test('a webhook read without credentials leaves the token alone, and a refused read is asked for again', async () => {
	for (const credentials of BLANK) {
		await withStrava(credentials, () => new Response('no', { status: 401 }), async ({ urls, errors }) => {
			assertEquals(await fetchStravaActivityWithGrant(UNTOUCHED, 'u', EXPIRED, 5), {
				accessToken: 'old',
				result: { status: 'rate_limited' },
			});
			assertEquals(urls, ['https://www.strava.com/api/v3/activities/5']);
			assertEquals(errors.length, 1);
		});
	}
});

Deno.test('a webhook read whose credentials Strava refuses is asked for again, not acknowledged', async () => {
	const refused = '{"errors":[{"resource":"Application","field":"","code":"invalid"}]}';
	await withStrava(SET, (url) => new Response(url.endsWith('/oauth/token') ? refused : 'no', { status: 401 }), async () => {
		const { result } = await fetchStravaActivityWithGrant(UNTOUCHED, 'u', EXPIRED, 5);
		assertEquals(result, { status: 'rate_limited' });
	});
});
