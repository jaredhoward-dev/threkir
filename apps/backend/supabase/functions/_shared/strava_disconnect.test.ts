/// The user-initiated Disconnect's teardown and the webhook's athlete-revoked
/// event. What the event cuts is decided in the database
/// (tests/disconnect_deauthorized_athlete_test.sql).
///
/// Run with:
///   cd apps/backend && deno test supabase/functions/_shared/strava_disconnect.test.ts

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from './database.ts';
import {
	disconnectDeauthorizedAthlete,
	disconnectStravaLocally,
	isAthleteDeauthorization,
} from './strava_disconnect.ts';

const EVENT_TIME = 1_790_000_000;

type Filter = [string, string, unknown];
type FromCall = { kind: 'select' | 'update'; payload?: Record<string, unknown>; filters: Filter[] };

function makeMock(opts: {
	outcomes?: string[];
	rpcError?: boolean;
	updateError?: boolean;
} = {}) {
	const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];
	const fromCalls: FromCall[] = [];

	const builder = () => {
		const call: FromCall = { kind: 'select', filters: [] };
		fromCalls.push(call);
		const b: Record<string, unknown> = {};
		b.select = () => b;
		b.update = (payload: Record<string, unknown>) => {
			call.kind = 'update';
			call.payload = payload;
			return b;
		};
		b.eq = (col: string, v: unknown) => {
			call.filters.push(['eq', col, v]);
			return b;
		};
		b.is = (col: string, v: unknown) => {
			call.filters.push(['is', col, v]);
			return b;
		};
		b.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) => {
			const result = call.kind === 'update'
				? { error: opts.updateError ? { code: '42501' } : null }
				: { data: [], error: null };
			return Promise.resolve(result).then(onF, onR);
		};
		return b;
	};

	const supabase = {
		from: () => builder(),
		rpc: (name: string, args: Record<string, unknown>) => {
			rpcCalls.push({ name, args });
			const data = (opts.outcomes ?? []).map((outcome, i) => ({ user_id: `u${i}`, outcome, updated_at: null }));
			return Promise.resolve(opts.rpcError ? { data: null, error: { code: '57014' } } : { data, error: null });
		},
	} as unknown as DbClient;

	return { supabase, rpcCalls, fromCalls };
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

Deno.test('disconnectStravaLocally drops the vault tokens, then stamps the row with the reason', async () => {
	const { supabase, rpcCalls, fromCalls } = makeMock();
	assertEquals(await disconnectStravaLocally(supabase, 'u1', 'user_initiated', 'ok'), 'ok');
	assertEquals(rpcCalls, [
		{ name: 'delete_user_provider_secrets', args: { p_user_id: 'u1', p_provider: 'strava' } },
	]);
	assertEquals(fromCalls.length, 1);
	const update = fromCalls[0];
	assertEquals(update.kind, 'update');
	assertEquals(update.payload?.disconnected_reason, 'user_initiated', 'ok');
	assertEquals(update.payload?.sync_cursor, null);
	assertEquals(typeof update.payload?.disconnected_at, 'string');
	assertEquals(update.filters, [['eq', 'user_id', 'u1'], ['eq', 'provider', 'strava']]);
});

Deno.test('a revoke Strava did not confirm is stamped with the disconnect, and a confirmed one clears it', async () => {
	for (const deauth of ['failed', 'ok', 'skipped'] as const) {
		const { supabase, fromCalls } = makeMock();
		assertEquals(await disconnectStravaLocally(supabase, 'u1', 'user_initiated', deauth), 'ok');
		const payload = fromCalls[0].payload!;
		if (deauth === 'skipped') {
			assertEquals('revoke_unconfirmed_at' in payload, false, 'an earlier stamp is left alone');
		} else {
			assertEquals(payload.revoke_unconfirmed_at, deauth === 'failed' ? payload.disconnected_at : null);
		}
	}
});

Deno.test('disconnectStravaLocally does not stamp the row when the vault cleanup fails', async () => {
	const { supabase, fromCalls } = makeMock({ rpcError: true });
	assertEquals(await disconnectStravaLocally(supabase, 'u1', 'user_initiated', 'ok'), 'vault_cleanup_failed');
	assertEquals(fromCalls.length, 0);
});

Deno.test('disconnectStravaLocally reports a failed stamp', async () => {
	const { supabase } = makeMock({ updateError: true });
	assertEquals(await disconnectStravaLocally(supabase, 'u1', 'user_initiated', 'ok'), 'stamp_failed');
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
