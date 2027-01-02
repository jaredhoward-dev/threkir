/// The user-initiated Disconnect's teardown and the webhook's athlete-revoked
/// event. What each one cuts is decided in the database
/// (tests/disconnect_integration_test.sql, tests/disconnect_deauthorized_athlete_test.sql).
///
/// Run with:
///   cd apps/backend && deno test supabase/functions/_shared/strava_disconnect.test.ts

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from './database.ts';
import {
	disconnectDeauthorizedAthlete,
	disconnectStravaLocally,
	isAthleteDeauthorization,
	readStravaLinkSeen,
	stravaLinkAfterRefresh,
} from './strava_disconnect.ts';

const EVENT_TIME = 1_790_000_000;

type Filter = [string, string, unknown];
type FromCall = { filters: Filter[] };

function makeMock(opts: {
	outcomes?: string[];
	rpcError?: boolean;
	/// What `disconnect_integration` answers.
	ended?: string;
	link?: { updated_at: string };
	tokens?: string;
	readError?: boolean;
} = {}) {
	const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];
	const fromCalls: FromCall[] = [];
	const order: string[] = [];

	const builder = () => {
		const call: FromCall = { filters: [] };
		fromCalls.push(call);
		const b: Record<string, unknown> = {};
		b.select = () => b;
		b.maybeSingle = () => b;
		b.eq = (col: string, v: unknown) => {
			call.filters.push(['eq', col, v]);
			return b;
		};
		b.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) =>
			Promise.resolve(opts.readError ? { data: null, error: { code: '57014' } } : { data: opts.link ?? null, error: null })
				.then(onF, onR);
		return b;
	};

	const supabase = {
		from: (table: string) => {
			order.push(table);
			return builder();
		},
		rpc: (name: string, args: Record<string, unknown>) => {
			rpcCalls.push({ name, args });
			order.push(name);
			if (opts.rpcError) return Promise.resolve({ data: null, error: { code: '57014' } });
			if (name === 'disconnect_integration') return Promise.resolve({ data: opts.ended, error: null });
			if (name === 'get_integration_tokens') {
				return Promise.resolve({ data: opts.tokens ? [{ access_token: opts.tokens, refresh_token: 'ref', token_expiry: null }] : [], error: null });
			}
			const data = (opts.outcomes ?? []).map((outcome, i) => ({ user_id: `u${i}`, outcome, updated_at: null }));
			return Promise.resolve({ data, error: null });
		},
	} as unknown as DbClient;

	return { supabase, rpcCalls, fromCalls, order };
}

Deno.test('isAthleteDeauthorization matches only the athlete authorized=false update', () => {
	const base = { object_type: 'athlete', aspect_type: 'update', owner_id: 42, event_time: 1 };
	assertEquals(isAthleteDeauthorization({ ...base, updates: { authorized: 'false' } }), true);
	assertEquals(isAthleteDeauthorization({ ...base, updates: { authorized: false } }), true);
	assertEquals(isAthleteDeauthorization({ ...base, updates: { authorized: 'true' } }), false);
	assertEquals(isAthleteDeauthorization({ ...base, updates: { title: 'x' } }), false);
	assertEquals(isAthleteDeauthorization({ ...base, updates: null }), false);
	assertEquals(isAthleteDeauthorization({ ...base }), false);
	assertEquals(
		isAthleteDeauthorization({ ...base, object_type: 'activity', updates: { authorized: 'false' } }),
		false,
	);
	assertEquals(
		isAthleteDeauthorization({ ...base, aspect_type: 'create', updates: { authorized: 'false' } }),
		false,
	);
});

Deno.test('a Disconnect is one call that names the link that was read, and no write beside it', async () => {
	for (const deauth of ['ok', 'failed', 'skipped'] as const) {
		const { supabase, rpcCalls, fromCalls } = makeMock({ ended: 'disconnected' });
		assertEquals(await disconnectStravaLocally(supabase, 'u1', '2026-12-01T10:00:00.123456+00:00', deauth), 'ok');
		assertEquals(rpcCalls, [{
			name: 'disconnect_integration',
			args: { p_user_id: 'u1', p_provider: 'strava', p_seen_updated_at: '2026-12-01T10:00:00.123456+00:00', p_revoke: deauth },
		}]);
		assertEquals(fromCalls, []);
	}
});

Deno.test('a Disconnect with no link to end is done', async () => {
	const { supabase } = makeMock({ ended: 'none' });
	assertEquals(await disconnectStravaLocally(supabase, 'u1', null, 'skipped'), 'ok');
});

Deno.test('a Disconnect that kept a newer link, or failed, says the link is still here', async () => {
	assertEquals(await disconnectStravaLocally(makeMock({ ended: 'newer' }).supabase, 'u1', 't1', 'ok'), 'stamp_failed');
	assertEquals(await disconnectStravaLocally(makeMock({ rpcError: true }).supabase, 'u1', 't1', 'ok'), 'stamp_failed');
});

Deno.test('the link is read before its tokens, and a failed read ends nothing', async () => {
	const { supabase, order } = makeMock({ link: { updated_at: 't1' }, tokens: 'acc' });
	assertEquals(await readStravaLinkSeen(supabase, 'u1'), { updatedAt: 't1', accessToken: 'acc', refreshToken: 'ref', tokenExpiry: null });
	assertEquals(order, ['integrations', 'get_integration_tokens']);
	assertEquals((await readStravaLinkSeen(makeMock().supabase, 'u1'))?.updatedAt, null, 'no link');
	assertEquals(await readStravaLinkSeen(makeMock({ readError: true }).supabase, 'u1'), null);
	assertEquals(
		await readStravaLinkSeen(makeMock({ link: { updated_at: 't1' }, rpcError: true }).supabase, 'u1'),
		null,
		'tokens that could not be read',
	);
});

Deno.test('our own refresh moves the link along, and a connect meanwhile does not', async () => {
	const seen = { updatedAt: 't1', accessToken: 'old', refreshToken: 'ref', tokenExpiry: null };
	const after = (tokens: string, readError = false) =>
		stravaLinkAfterRefresh(makeMock({ link: { updated_at: 't2' }, tokens, readError }).supabase, 'u1', seen, 'fresh');
	assertEquals((await after('fresh')).updatedAt, 't2');
	assertEquals(await after('from-another-tab'), { ...seen, accessToken: 'fresh' });
	assertEquals(await after('fresh', true), { ...seen, accessToken: 'fresh' });
});

Deno.test('disconnectDeauthorizedAthlete leaves the judging and both writes to one call', async () => {
	const { supabase, rpcCalls, fromCalls } = makeMock({ outcomes: ['disconnected', 'kept', 'undecided', 'disconnected'] });
	assertEquals(await disconnectDeauthorizedAthlete(supabase, 12345, EVENT_TIME), { disconnected: 2, failed: 0, undecided: 1 });
	assertEquals(rpcCalls, [{
		name: 'disconnect_deauthorized_athlete',
		args: { p_provider: 'strava', p_external_id: '12345', p_event_time: EVENT_TIME },
	}]);
	assertEquals(fromCalls, [], 'a read or write beside the call would race a connect');
});

Deno.test('disconnectDeauthorizedAthlete is a no-op for an athlete nobody has linked', async () => {
	const { supabase } = makeMock();
	assertEquals(await disconnectDeauthorizedAthlete(supabase, 999, EVENT_TIME), { disconnected: 0, failed: 0, undecided: 0 });
});

Deno.test('disconnectDeauthorizedAthlete reports a failed call', async () => {
	const { supabase } = makeMock({ rpcError: true });
	assertEquals(await disconnectDeauthorizedAthlete(supabase, 7, EVENT_TIME), { disconnected: 0, failed: 1, undecided: 0 });
});
