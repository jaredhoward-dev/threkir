/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/_shared/strava_refresh_refusal.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fetchStravaActivityWithGrant, refreshStravaToken } from './strava.ts';
import { readStravaRefreshRefusal } from './strava_refresh_refusal.ts';
import { refreshExpiringStravaTokens } from '../refresh-tokens/lib.ts';
import { accessTokenForSync } from '../strava-import/sync_token.ts';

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

/// A link holding [pair], or whose tokens cannot be read.
function holding(pair: { access_token: string; refresh_token: string } | null | 'unread') {
	const rpcs: string[] = [];
	const rpc = (name: string) => {
		rpcs.push(name);
		return Promise.resolve(
			pair === 'unread' ? { data: null, error: { code: '57014' } } : { data: pair ? [pair] : [], error: null },
		);
	};
	// deno-lint-ignore no-explicit-any
	return { client: { rpc } as any, rpcs };
}

/// Runs [body] with the two credentials as given, Strava scripted, and what
/// was logged as an error collected.
async function withStrava(
	credentials: { id?: string; secret?: string },
	answer: (url: string, init?: RequestInit) => Response,
	body: (seen: { urls: string[]; errors: string[] }) => Promise<void>,
) {
	const seen = { urls: [] as string[], errors: [] as string[] };
	const names = { STRAVA_CLIENT_ID: credentials.id, STRAVA_CLIENT_SECRET: credentials.secret };
	const before = Object.keys(names).map((name) => [name, Deno.env.get(name)] as const);
	const set = (name: string, value: string | undefined) =>
		value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value);
	const original = { fetch: globalThis.fetch, error: console.error };
	for (const [name, value] of Object.entries(names)) set(name, value);
	globalThis.fetch = ((url: string | URL | Request, init?: RequestInit) => {
		seen.urls.push(String(url));
		return Promise.resolve(answer(String(url), init));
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
			const held = holding({ access_token: 'old', refresh_token: 'rt-stored' });
			const token = await refreshStravaToken(held.client, 'u', 'rt-stored', (reason) => {
				ended.push(reason);
				return Promise.resolve();
			}, () => {
				kept++;
				return Promise.resolve();
			}, []);
			assertEquals(token, null, c.name);
			assertEquals(ended, c.grantRefused ? ['invalid_grant'] : [], c.name);
			assertEquals(held.rpcs, c.grantRefused ? ['get_integration_tokens'] : [], c.name);
			const ours = !c.grantRefused && c.status < 500 && c.status !== 429;
			assertEquals(errors.length, ours ? 1 : 0, c.name);
			assertEquals(kept, ours ? 1 : 0, c.name);
			for (const secret of ['rt-stored', 'fake-secret', 'abc=123']) {
				assert(!errors.join().includes(secret), `${c.name}: a value reached the log`);
			}
		});
	}
});

Deno.test('a padded credential reaches a refresh as it reaches the code exchange: trimmed', async () => {
	const sent: Array<Record<string, unknown>> = [];
	await withStrava({ id: ' 1\n', secret: '\tfake-secret \n' }, (_url, init) => {
		sent.push(JSON.parse(String(init?.body)));
		return new Response('', { status: 503 });
	}, async () => {
		await refreshStravaToken(UNTOUCHED, 'u', 'rt');
	});
	assertEquals(sent.map((b) => [b.client_id, b.client_secret]), [['1', 'fake-secret']]);
});

Deno.test('only stravaClient reads the two credentials from the environment', async () => {
	const root = new URL('../', import.meta.url);
	const readers: string[] = [];
	const walk = async (dir: URL) => {
		for await (const entry of Deno.readDir(dir)) {
			const at = new URL(entry.name + (entry.isDirectory ? '/' : ''), dir);
			if (entry.isDirectory) await walk(at);
			else if (entry.name.endsWith('.ts') && !entry.name.endsWith('.test.ts')) {
				if (/(?:env\.get|env)\(\s*['"]STRAVA_CLIENT_(?:ID|SECRET)/.test(await Deno.readTextFile(at))) readers.push(entry.name);
			}
		}
	};
	await walk(root);
	assertEquals(readers, ['strava_client.ts']);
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

const GRANT_REFUSED = '{"message":"Bad Request","errors":[{"resource":"RefreshToken","field":"refresh_token","code":"invalid"}]}';
const NEWER = { access_token: 'newer', refresh_token: 'rt-next' };

Deno.test('a refused token another refresh has replaced yields the newer pair, and ends nothing', async () => {
	await withStrava(SET, () => new Response(GRANT_REFUSED, { status: 400 }), async () => {
		const held = holding(NEWER);
		const said: string[] = [];
		const say = (what: string) => () => {
			said.push(what);
			return Promise.resolve();
		};
		assertEquals(await refreshStravaToken(held.client, 'u', 'rt-stored', say('dead'), say('kept')), 'newer');
		assertEquals(said, []);
		assertEquals(held.rpcs, ['get_integration_tokens'], 'nothing is written');
	});
});

Deno.test('a refused token on a link that holds no tokens any more is a dead grant', async () => {
	await withStrava(SET, () => new Response(GRANT_REFUSED, { status: 400 }), async () => {
		let dead = 0;
		const token = await refreshStravaToken(holding(null).client, 'u', 'rt-stored', () => {
			dead++;
			return Promise.resolve();
		});
		assertEquals([token, dead], [null, 1]);
	});
});

Deno.test('a sync that lost a refresh race walks with the newer token, and one that cannot tell says to try again', async () => {
	const expired = { access_token: 'old', refresh_token: 'rt-stored', token_expiry: '2020-01-01T00:00:00Z' };
	const cases = [
		[NEWER, { kind: 'ok', accessToken: 'newer' }],
		['unread', { kind: 'unavailable' }],
		[{ access_token: 'old', refresh_token: 'rt-stored' }, { kind: 'reconnect' }],
	] as const;
	for (const [stored, expected] of cases) {
		await withStrava(SET, () => new Response(GRANT_REFUSED, { status: 400 }), async () => {
			const token = await accessTokenForSync(
				expired,
				(refreshToken, dead) => refreshStravaToken(holding(stored).client, 'u', refreshToken, dead, undefined, []),
				SET,
			);
			assertEquals(token, expected);
		});
	}
});

Deno.test('a webhook read that lost a refresh race reads with the newer token, and one that cannot tell is asked for again', async () => {
	const bearers: Array<string | null> = [];
	const read = async (stored: Parameters<typeof holding>[0]) => {
		bearers.length = 0;
		let got: unknown;
		await withStrava(SET, (url, init) => {
			if (url.endsWith('/oauth/token')) return new Response(GRANT_REFUSED, { status: 400 });
			const bearer = new Headers(init?.headers).get('Authorization');
			bearers.push(bearer);
			return bearer === 'Bearer newer' ? Response.json({ id: 5 }) : new Response('no', { status: 401 });
		}, async () => {
			got = (await fetchStravaActivityWithGrant(holding(stored).client, 'u', EXPIRED, 5, [])).result;
		});
		return got;
	};
	assertEquals(await read(NEWER), { status: 'ok', activity: { id: 5 } });
	assertEquals(bearers, ['Bearer newer']);
	assertEquals(await read('unread'), { status: 'rate_limited' });
	assertEquals(await read({ access_token: 'old', refresh_token: 'r' }), { status: 'not_found' });
});

/// A link whose winning refresh stores its pair just before read [n].
function storedAtRead(n: number) {
	let reads = 0;
	const rpc = () => {
		reads++;
		return Promise.resolve({ data: [reads >= n ? NEWER : { access_token: 'old', refresh_token: 'rt-stored' }], error: null });
	};
	// deno-lint-ignore no-explicit-any
	return { client: { rpc } as any, reads: () => reads };
}

Deno.test('a refusal that beats the winning store waits for the pair before calling the grant dead', async () => {
	for (const [storedAt, token, dead, reads] of [[2, 'newer', 0, 2], [3, 'newer', 0, 3], [4, null, 1, 3]] as const) {
		await withStrava(SET, () => new Response(GRANT_REFUSED, { status: 400 }), async () => {
			const link = storedAtRead(storedAt);
			let died = 0;
			const got = await refreshStravaToken(link.client, 'u', 'rt-stored', () => {
				died++;
				return Promise.resolve();
			}, undefined, [0, 0]);
			assertEquals([got, died, link.reads()], [token, dead, reads]);
		});
	}
});

Deno.test('a caller that names no waits still reads again, within a few seconds', async () => {
	await withStrava(SET, () => new Response(GRANT_REFUSED, { status: 400 }), async () => {
		const link = storedAtRead(99);
		const waits: number[] = [];
		const original = globalThis.setTimeout;
		globalThis.setTimeout = ((run: () => void, ms: number) => {
			waits.push(ms);
			return original(run, 0);
		}) as typeof setTimeout;
		try {
			assertEquals(await refreshStravaToken(link.client, 'u', 'rt-stored'), null);
		} finally {
			globalThis.setTimeout = original;
		}
		assertEquals(link.reads(), 3);
		assert(waits.length === 2 && waits.reduce((a, b) => a + b) <= 3000, `waited ${waits}`);
	});
});

/// A link whose save fails [failures] times before it lands.
function savingAfter(failures: number) {
	const saves: Record<string, unknown>[] = [];
	const rpc = (_name: string, args: Record<string, unknown>) => {
		saves.push(args);
		return Promise.resolve(
			saves.length <= failures ? { data: null, error: { code: '57014' } } : { data: true, error: null },
		);
	};
	// deno-lint-ignore no-explicit-any
	return { client: { rpc } as any, saves };
}

const PAIR = { access_token: 'fresh-access', refresh_token: 'fresh-refresh', expires_at: 1_900_000_000 };

Deno.test('a new pair whose save failed is saved again, and only a stored one is a refresh', async () => {
	for (const [failures, token, saves] of [[0, 'fresh-access', 1], [2, 'fresh-access', 3], [9, null, 3]] as const) {
		await withStrava(SET, () => Response.json(PAIR), async (seen) => {
			const link = savingAfter(failures);
			let called = 0;
			const note = () => {
				called++;
				return Promise.resolve();
			};
			const got = await refreshStravaToken(link.client, 'u', 'rt-stored', note, note, [], [0, 0]);
			assertEquals([got, link.saves.length, called], [token, saves, 0]);
			assertEquals(seen.urls.length, 1, 'Strava is asked once');
			assert(link.saves.every((s) => s.p_expected_refresh_token === 'rt-stored' && s.p_refresh_token === 'fresh-refresh'));
			assertEquals(seen.errors.length, token ? 0 : 1);
			assert(!seen.errors.join().includes('fresh-'), 'no token is logged');
		});
	}
});
