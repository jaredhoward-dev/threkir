/// Who holds a Strava athlete live, which user a webhook event belongs to,
/// and the deauthorize call (decisions § 2622).
///
/// Run with:
///   cd apps/backend && deno test supabase/functions/_shared/strava_athlete_link.test.ts

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from './database.ts';
import {
	deauthorizeStravaToken,
	liveStravaAthleteHolders,
	ownGrantRevokeDecision,
	ownStravaGrantRevocable,
	resolveStravaAthleteOwner,
	tokenlessDeauthOutcome,
} from './strava_disconnect.ts';

type Call = { filters: Array<[string, string, unknown]>; order?: [string, unknown] };

function holdersClient(rows: Array<{ user_id: string }> | 'error') {
	const calls: Call[] = [];
	const supabase = {
		from: (table: string) => {
			assertEquals(table, 'integrations');
			const call: Call = { filters: [] };
			calls.push(call);
			const b: Record<string, unknown> = {};
			b.select = () => b;
			b.eq = (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b);
			b.is = (c: string, v: unknown) => (call.filters.push(['is', c, v]), b);
			b.order = (c: string, o: unknown) => ((call.order = [c, o]), b);
			b.single = () => {
				throw new Error('a holder lookup must not use .single(): two rows would error');
			};
			b.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) =>
				Promise.resolve(
					rows === 'error' ? { data: null, error: { code: '57014' } } : { data: rows, error: null },
				).then(onF, onR);
			return b;
		},
	};
	return { supabase: supabase as unknown as DbClient, calls };
}

Deno.test('the holder lookup reads live strava rows for that athlete, newest first', async () => {
	const { supabase, calls } = holdersClient([{ user_id: 'u2' }, { user_id: 'u1' }]);
	assertEquals(await liveStravaAthleteHolders(supabase, '42'), { status: 'ok', userIds: ['u2', 'u1'] });
	assertEquals(calls[0].filters, [
		['eq', 'provider', 'strava'],
		['eq', 'external_id', '42'],
		['is', 'disconnected_at', null],
	]);
	assertEquals(calls[0].order, ['updated_at', { ascending: false, nullsFirst: false }]);
});

Deno.test('a failed holder lookup says so rather than reading as nobody', async () => {
	const { supabase } = holdersClient('error');
	assertEquals(await liveStravaAthleteHolders(supabase, '42'), { status: 'lookup_failed' });
});

Deno.test('owner: no live link is none', async () => {
	assertEquals(await resolveStravaAthleteOwner(holdersClient([]).supabase, '42'), { status: 'none' });
});

Deno.test('owner: one live link is that user', async () => {
	assertEquals(
		await resolveStravaAthleteOwner(holdersClient([{ user_id: 'u1' }]).supabase, '42'),
		{ status: 'one', userId: 'u1' },
	);
});

Deno.test('owner: several live links go to the most recently updated, with the count', async () => {
	assertEquals(
		await resolveStravaAthleteOwner(
			holdersClient([{ user_id: 'newest' }, { user_id: 'older' }, { user_id: 'oldest' }]).supabase,
			'42',
		),
		{ status: 'many', userId: 'newest', holders: 3 },
	);
});

Deno.test('owner: a failed lookup is lookup_failed, not none', async () => {
	assertEquals(await resolveStravaAthleteOwner(holdersClient('error').supabase, '42'), {
		status: 'lookup_failed',
	});
});

function fakeFetch(status: number | 'throw') {
	const calls: Array<{ url: string; init?: RequestInit }> = [];
	const impl = ((url: string, init?: RequestInit) => {
		calls.push({ url, init });
		if (status === 'throw') return Promise.reject(new TypeError('offline'));
		return Promise.resolve(new Response('{}', { status }));
	}) as unknown as typeof fetch;
	return { impl, calls };
}

Deno.test('deauthorize posts the bearer token to Strava and reports ok', async () => {
	const f = fakeFetch(200);
	assertEquals(await deauthorizeStravaToken('tok', f.impl), 'ok');
	assertEquals(f.calls.length, 1);
	assertEquals(f.calls[0].url, 'https://www.strava.com/oauth/deauthorize');
	assertEquals(f.calls[0].init?.method, 'POST');
	assertEquals(new Headers(f.calls[0].init?.headers).get('Authorization'), 'Bearer tok');
});

Deno.test('deauthorize reports a refusal or a transport failure as failed, never throws', async () => {
	assertEquals(await deauthorizeStravaToken('tok', fakeFetch(401).impl), 'failed');
	assertEquals(await deauthorizeStravaToken('tok', fakeFetch('throw').impl), 'failed');
});

Deno.test('deauthorize with no token makes no call', async () => {
	const f = fakeFetch(200);
	assertEquals(await deauthorizeStravaToken('', f.impl), 'skipped');
	assertEquals(await deauthorizeStravaToken(null, f.impl), 'skipped');
	assertEquals(f.calls.length, 0);
});

Deno.test('own grant: revocable when nobody else holds the athlete live', () => {
	assertEquals(ownGrantRevokeDecision('u1', { status: 'ok', userIds: [] }), 'revoke');
	assertEquals(ownGrantRevokeDecision('u1', { status: 'ok', userIds: ['u1'] }), 'revoke');
});

Deno.test('own grant: shared when another live link holds the athlete', () => {
	assertEquals(ownGrantRevokeDecision('u1', { status: 'ok', userIds: ['u1', 'u2'] }), 'shared');
	assertEquals(ownGrantRevokeDecision('u1', { status: 'ok', userIds: ['u2'] }), 'shared');
});

Deno.test('own grant: a failed holder lookup is not read as revocable', () => {
	assertEquals(ownGrantRevokeDecision('u1', { status: 'lookup_failed' }), 'lookup_failed');
});

/// A client whose first `integrations` read is the caller's own row
/// (`.maybeSingle()`) and whose second is the holder lookup.
function ownGrantClient(own: { external_id: string | null } | null | 'error', holders: Array<{ user_id: string }> | 'error') {
	const calls: Call[] = [];
	let n = 0;
	const supabase = {
		from: (table: string) => {
			assertEquals(table, 'integrations');
			const call: Call = { filters: [] };
			calls.push(call);
			const first = n++ === 0;
			const b: Record<string, unknown> = {};
			b.select = () => b;
			b.eq = (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b);
			b.is = (c: string, v: unknown) => (call.filters.push(['is', c, v]), b);
			b.order = (c: string, o: unknown) => ((call.order = [c, o]), b);
			b.maybeSingle = () =>
				Promise.resolve(own === 'error' ? { data: null, error: { code: '57014' } } : { data: own, error: null });
			b.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) => {
				if (first) throw new Error('the own-row read must use .maybeSingle()');
				return Promise.resolve(
					holders === 'error' ? { data: null, error: { code: '57014' } } : { data: holders, error: null },
				).then(onF, onR);
			};
			return b;
		},
	};
	return { supabase: supabase as unknown as DbClient, calls };
}

Deno.test('own grant: reads the caller\'s strava athlete, then its live holders', async () => {
	const { supabase, calls } = ownGrantClient({ external_id: '42' }, [{ user_id: 'u1' }]);
	assertEquals(await ownStravaGrantRevocable(supabase, 'u1'), 'revoke');
	assertEquals(calls[0].filters, [['eq', 'user_id', 'u1'], ['eq', 'provider', 'strava']]);
	assertEquals(calls[1].filters, [
		['eq', 'provider', 'strava'],
		['eq', 'external_id', '42'],
		['is', 'disconnected_at', null],
	]);
});

Deno.test('own grant: a duplicate live holder makes the grant shared', async () => {
	const { supabase } = ownGrantClient({ external_id: '42' }, [{ user_id: 'u2' }, { user_id: 'u1' }]);
	assertEquals(await ownStravaGrantRevocable(supabase, 'u1'), 'shared');
});

Deno.test('own grant: no row or no athlete id has nothing to share', async () => {
	assertEquals(await ownStravaGrantRevocable(ownGrantClient(null, 'error').supabase, 'u1'), 'revoke');
	assertEquals(await ownStravaGrantRevocable(ownGrantClient({ external_id: null }, 'error').supabase, 'u1'), 'revoke');
});

Deno.test('own grant: either lookup failing is lookup_failed', async () => {
	assertEquals(await ownStravaGrantRevocable(ownGrantClient('error', []).supabase, 'u1'), 'lookup_failed');
	assertEquals(await ownStravaGrantRevocable(ownGrantClient({ external_id: '42' }, 'error').supabase, 'u1'), 'lookup_failed');
});

Deno.test('no stored token: a link still live may leave the grant at Strava, anything else has nothing to revoke', async () => {
	const live = ownGrantClient({ external_id: '42' }, []);
	assertEquals(await tokenlessDeauthOutcome(live.supabase, 'u1'), 'failed');
	assertEquals(live.calls[0].filters, [
		['eq', 'user_id', 'u1'],
		['eq', 'provider', 'strava'],
		['is', 'disconnected_at', null],
	]);
	assertEquals(await tokenlessDeauthOutcome(ownGrantClient(null, []).supabase, 'u1'), 'skipped');
	assertEquals(await tokenlessDeauthOutcome(ownGrantClient({ external_id: null }, []).supabase, 'u1'), 'skipped');
	assertEquals(await tokenlessDeauthOutcome(ownGrantClient('error', []).supabase, 'u1'), 'failed');
});
