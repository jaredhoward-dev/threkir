/// What a disconnect and a reconnect write, and what they leave alone: the
/// link row and its Vault tokens change, the runner's imported runs do not.
///
/// Run with:
///   cd apps/backend && deno test supabase/functions/_shared/strava_link_scope.test.ts

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from './database.ts';
import type { StravaTokens } from './strava.ts';
import { disconnectStravaLocally } from './strava_disconnect.ts';
import { storeStravaLink } from '../strava-import/connect_store.ts';

type Write = { table: string; verb: string; payload: Record<string, unknown> | null };

function recordingClient() {
	const writes: Write[] = [];
	const rpcs: string[] = [];
	const from = (table: string) => {
		const b: Record<string, unknown> = {};
		const chain = () => b;
		for (const verb of ['upsert', 'update', 'insert', 'delete']) {
			b[verb] = (payload?: Record<string, unknown>) => {
				writes.push({ table, verb, payload: payload ?? null });
				return b;
			};
		}
		for (const step of ['select', 'eq', 'is', 'or', 'not', 'maybeSingle']) b[step] = chain;
		b.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) =>
			Promise.resolve({ data: [{ id: 'row' }], error: null }).then(onF, onR);
		return b;
	};
	const rpc = (name: string) => {
		rpcs.push(name);
		return Promise.resolve({ data: null, error: null });
	};
	return { client: { from, rpc } as unknown as DbClient, writes, rpcs };
}

const GRANT = {
	access_token: 'a',
	refresh_token: 'r',
	expires_at: 1_900_000_000,
	scope: 'activity:read_all,read',
	athlete: { id: 7 },
} as StravaTokens;

Deno.test('a disconnect drops the tokens and stamps the link, and deletes no row anywhere', async () => {
	const { client, writes, rpcs } = recordingClient();
	assertEquals(await disconnectStravaLocally(client, 'me', 'user_initiated', 'ok'), 'ok');
	assertEquals(rpcs, ['delete_user_provider_secrets']);
	assertEquals(writes.map((w) => [w.table, w.verb]), [['integrations', 'update']]);
	const stamped = writes[0].payload ?? {};
	assertEquals(Object.keys(stamped).sort(), ['disconnected_at', 'disconnected_reason', 'revoke_unconfirmed_at', 'sync_cursor']);
	assert(!('last_sync_at' in stamped) && !('external_id' in stamped));
});

Deno.test('a reconnect writes the link row only, and its last write clears how the old link ended', async () => {
	const { client, writes, rpcs } = recordingClient();
	assertEquals(await storeStravaLink(client, client, 'me', '7', GRANT), 'ok');
	assertEquals(rpcs, ['set_integration_tokens']);
	assert(writes.length >= 2, 'fixture: the writes were recorded');
	for (const w of writes) {
		assertEquals(w.table, 'integrations');
		assert(w.verb === 'upsert' || w.verb === 'update', `unexpected ${w.verb}`);
	}
	assertEquals(writes[writes.length - 1].payload, {
		external_id: '7',
		scope: 'activity:read_all,read',
		sync_cursor: null,
		disconnected_at: null,
		disconnected_reason: null,
		revoke_unconfirmed_at: null,
	});
	for (const w of writes.slice(0, -1)) {
		assertEquals(typeof w.payload?.disconnected_at, 'string', 'every earlier write keeps the link not connected');
	}
});
