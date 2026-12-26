import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { accessTokenForSync, SYNC_REFRESH_WINDOW_MS, type SyncRefresh } from './sync_token.ts';

const CLIENT = { id: '1', secret: 'fake' };
const NOW = Date.parse('2026-12-23T12:00:00Z');
const at = (offsetMs: number) => new Date(NOW + offsetMs).toISOString();
const stored = (expiryOffsetMs: number | null) => ({
	access_token: 'stored-access',
	refresh_token: 'stored-refresh',
	token_expiry: expiryOffsetMs === null ? null : at(expiryOffsetMs),
});

function refresher(answer: 'fresh' | 'refused' | 'for_now' | 'throws') {
	const calls: string[] = [];
	const refresh: SyncRefresh = async (refreshToken, onPermanentFailure) => {
		calls.push(refreshToken);
		if (answer === 'throws') throw new TypeError('connection reset');
		if (answer === 'refused') await onPermanentFailure('invalid_grant');
		return answer === 'fresh' ? 'fresh-access' : null;
	};
	return { refresh, calls };
}

Deno.test('a token with more than five minutes left is used as stored, with no refresh', async () => {
	const { refresh, calls } = refresher('fresh');
	assertEquals(
		await accessTokenForSync(stored(SYNC_REFRESH_WINDOW_MS + 1000), refresh, CLIENT, NOW),
		{ kind: 'ok', accessToken: 'stored-access' },
	);
	assertEquals(await accessTokenForSync(stored(null), refresh, CLIENT, NOW), { kind: 'ok', accessToken: 'stored-access' });
	assertEquals(calls, []);
});

Deno.test('a token inside the window or past it is refreshed with the stored refresh token', async () => {
	for (const offset of [SYNC_REFRESH_WINDOW_MS - 1000, -3_600_000]) {
		const { refresh, calls } = refresher('fresh');
		assertEquals(await accessTokenForSync(stored(offset), refresh, CLIENT, NOW), { kind: 'ok', accessToken: 'fresh-access' });
		assertEquals(calls, ['stored-refresh']);
	}
});

Deno.test('a refresh Strava refused for good asks the runner to connect again', async () => {
	for (const offset of [60_000, -3_600_000]) {
		const { refresh } = refresher('refused');
		assertEquals(await accessTokenForSync(stored(offset), refresh, CLIENT, NOW), { kind: 'reconnect' });
	}
});

Deno.test('a refresh that failed for now never asks the runner to connect again', async () => {
	for (const answer of ['for_now', 'throws'] as const) {
		const { refresh } = refresher(answer);
		assertEquals(await accessTokenForSync(stored(-3_600_000), refresh, CLIENT, NOW), { kind: 'unavailable' });
	}
});

Deno.test('a refresh that failed for now walks with a stored token that has not expired yet', async () => {
	for (const answer of ['for_now', 'throws'] as const) {
		const { refresh } = refresher(answer);
		assertEquals(
			await accessTokenForSync(stored(60_000), refresh, CLIENT, NOW),
			{ kind: 'ok', accessToken: 'stored-access' },
		);
	}
});

Deno.test('a stored row with no access token is never walked with', async () => {
	const { refresh } = refresher('for_now');
	assertEquals(
		await accessTokenForSync({ ...stored(60_000), access_token: null }, refresh, CLIENT, NOW),
		{ kind: 'unavailable' },
	);
});

Deno.test('with no Strava credentials nothing is refreshed and the grant is never called dead', async () => {
	const { refresh, calls } = refresher('refused');
	assertEquals(await accessTokenForSync(stored(-3_600_000), refresh, null, NOW), { kind: 'not_configured' });
	assertEquals(
		await accessTokenForSync(stored(60_000), refresh, null, NOW),
		{ kind: 'ok', accessToken: 'stored-access' },
	);
	assertEquals(calls, []);
});

Deno.test('the sync handler asks for a reconnect only on the refused branch', async () => {
	const src = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
	const start = src.indexOf('async function handleSync(');
	const body = src.slice(start, src.indexOf('\n}\n', start));
	assert(start >= 0 && body.includes('accessTokenForSync('), 'fixture: handleSync was found');
	assert(/refreshStravaToken\(supabase, userId, refreshToken, onPermanentFailure\)/.test(body));
	assertEquals(body.split('reconnect_required').length - 1, 1);
	const reconnect = body.indexOf("token.kind === 'reconnect'");
	const unavailable = body.indexOf("token.kind === 'unavailable'");
	const answer = body.indexOf('reconnect_required');
	assert(reconnect >= 0 && reconnect < answer && answer < unavailable);
});
