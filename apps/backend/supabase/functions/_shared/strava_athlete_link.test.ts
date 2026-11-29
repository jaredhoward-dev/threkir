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
	resolveStravaAthleteOwner,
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
