/// Run with `cd apps/backend && deno test --allow-read --allow-env supabase/functions/strava-import/connect_store.test.ts`.
///
/// The connect's writes against an in-memory `integrations` table that keeps
/// the live-athlete index, with the row checked after every write.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import type { StravaTokens } from '../_shared/strava.ts';
import { readLiveStravaTokens, storeStravaLink } from './connect_store.ts';

type Row = {
	id: string;
	user_id: string;
	external_id: string | null;
	disconnected_at: string | null;
	/// The athlete whose tokens the row holds.
	tokens: string | null;
	[column: string]: unknown;
};
type Failure = { code: string };

const row = (user: string, over: Partial<Row> = {}): Row => ({
	id: `i-${user}`, user_id: user, provider: 'strava', external_id: null, disconnected_at: null, tokens: null, ...over,
});

class FakeDb {
	/// Failures by step, and a hook that runs before a step.
	fail: Record<string, Failure> = {};
	before: Record<string, () => void> = {};
	constructor(public rows: Row[]) {}

	own = () => this.rows.find((r) => r.user_id === 'me');

	#commit(step: string, write: () => void): Failure | null {
		this.before[step]?.();
		if (this.fail[step]) return this.fail[step];
		const saved = structuredClone(this.rows);
		write();
		const live = this.rows.filter((r) => r.disconnected_at === null && r.external_id !== null);
		if (new Set(live.map((r) => r.external_id)).size !== live.length) {
			this.rows = saved;
			return { code: '23505' };
		}
		for (const r of live) {
			assertEquals(r.tokens, r.external_id, `after ${step}: a live link holds its own athlete's tokens`);
		}
		assert(!this.rows.some((r) => r.disconnected_at === null && r.external_id === null), `after ${step}: a live link names its athlete`);
		return null;
	}

	client(): DbClient {
		// deno-lint-ignore no-this-alias
		const db = this;
		const from = () => {
			const filters: Array<(r: Row) => boolean> = [];
			let step = 'read';
			let write: (hits: Row[]) => void = () => {};
			let one = false;
			const hits = () => db.rows.filter((r) => filters.every((f) => f(r)));
			const query = {
				upsert(values: Partial<Row>, opts: { ignoreDuplicates: boolean }) {
					assert(opts.ignoreDuplicates, 'a held row must not be rewritten by the create');
					step = 'create';
					write = () => {
						if (!db.rows.some((r) => r.user_id === values.user_id)) db.rows.push(row(values.user_id!, values));
					};
					return query;
				},
				update(values: Partial<Row>) {
					step = values.disconnected_at === null ? 'live' : 'park';
					write = (found) => found.forEach((r) => Object.assign(r, values));
					return query;
				},
				select: () => query,
				eq: (c: string, v: unknown) => (filters.push((r) => r[c] === v), query),
				is: (c: string, v: unknown) => (filters.push((r) => r[c] === v), query),
				not(c: string, op: string, v: unknown) {
					assertEquals([c, op, v], ['access_token_secret_id', 'is', null]);
					filters.push((r) => r.tokens !== null);
					return query;
				},
				or(filter: string) {
					const other = /^external_id\.is\.null,external_id\.neq\.(.+)$/.exec(filter)![1];
					filters.push((r) => r.external_id === null || r.external_id !== other);
					return query;
				},
				maybeSingle: () => ((one = true), query),
				then(resolve: (v: unknown) => unknown, reject: (e: unknown) => unknown) {
					return Promise.resolve().then(() => {
						const found = hits();
						const error = db.#commit(step, () => write(found));
						return { data: error ? null : one ? (found[0] ?? null) : found, error };
					}).then(resolve, reject);
				},
			};
			return query;
		};
		const rpc = (name: string, args: Record<string, string>) =>
			Promise.resolve().then(() => {
				const own = db.rows.find((r) => r.user_id === args.p_user_id);
				if (name === 'get_integration_tokens') {
					return { data: [{ access_token: own?.tokens ?? null }], error: null };
				}
				if (name === 'drop_parked_integration_tokens') {
					return {
						data: true,
						error: db.#commit('drop', () => {
							const parked = db.own();
							if (parked && parked.disconnected_at !== null) parked.tokens = null;
						}),
					};
				}
				assertEquals(name, 'set_integration_tokens');
				return {
					data: null,
					error: db.#commit('tokens', () => {
						// Mirrors the function: a missing row is created live.
						if (own) own.tokens = args.p_access_token;
						else db.rows.push(row(args.p_user_id, { tokens: args.p_access_token }));
					}),
				};
			});
		return { from, rpc } as unknown as DbClient;
	}
}

const DOWN = { code: '57014' };
const grant = (athlete: string) =>
	({ access_token: athlete, refresh_token: 'r', expires_at: 1_900_000_000, scope: 'activity:read_all', athlete: { id: Number(athlete) } }) as StravaTokens;

async function connect(db: FakeDb, athlete = '7', client = db.client()) {
	const error = console.error;
	console.error = () => {};
	try {
		return await storeStravaLink(client, client, 'me', athlete, grant(athlete));
	} finally {
		console.error = error;
	}
}

const starts: Array<[string, () => Row[]]> = [
	['first connect', () => []],
	['reconnect', () => [row('me', { external_id: '7', disconnected_at: 't' })]],
	['connect again while live', () => [row('me', { external_id: '7', tokens: '7' })]],
	['another athlete', () => [row('me', { external_id: '9', tokens: '9' })]],
];

Deno.test('a connect never shows a live link without its own tokens, and ends live', async () => {
	for (const [label, rows] of starts) {
		const db = new FakeDb(rows());
		assertEquals(await connect(db), 'ok', label);
		const own = db.own()!;
		assertEquals([own.external_id, own.tokens, own.disconnected_at], ['7', '7', null], label);
	}
});

Deno.test('a failure at any step leaves a whole old link or none, never half a new one', async () => {
	for (const [label, rows] of starts) {
		for (const [step, result] of [['create', 'store_failed'], ['park', 'store_failed'], ['tokens', 'tokens_failed'], ['live', 'store_failed']]) {
			const db = new FakeDb(rows());
			db.fail[step] = DOWN;
			assertEquals(await connect(db), result, `${label}, ${step}`);
			const own = db.own();
			if (!own || own.disconnected_at === null) continue;
			assert(own.tokens === null || step !== 'live', `${label}, ${step}: refused tokens are dropped`);
		}
	}
});

Deno.test('an athlete another account links first is refused with nothing stored', async () => {
	for (const [label, rows] of starts.filter(([l]) => l !== 'connect again while live')) {
		const db = new FakeDb(rows());
		db.before.live = () => void db.rows.push(row('other', { external_id: '7', tokens: '7' }));
		assertEquals(await connect(db), 'already_linked', label);
		const own = db.own()!;
		assert(own.disconnected_at !== null && own.tokens === null, label);
		assertEquals(db.rows.find((r) => r.user_id === 'other')!.tokens, '7', 'the other link is untouched');
	}
});

Deno.test('a deauthorization landing before the last write cannot cut the new link', async () => {
	for (const [label, rows] of starts) {
		const db = new FakeDb(rows());
		// What the receivers do for the athlete's live link when its tokens are older than the event.
		db.before.tokens = () => {
			for (const r of db.rows.filter((r) => r.external_id === '7' && r.disconnected_at === null)) {
				Object.assign(r, { tokens: null, disconnected_at: 't' });
			}
		};
		assertEquals(await connect(db), 'ok', label);
		assertEquals([db.own()!.tokens, db.own()!.disconnected_at], ['7', null], label);
	}
});

Deno.test('a disconnect that drops the new tokens before the last write leaves the link not connected', async () => {
	for (const [label, rows] of starts) {
		const db = new FakeDb(rows());
		const { rpc } = db.client() as unknown as { rpc: (name: string, args: Record<string, string>) => Promise<unknown> };
		const client = {
			...db.client(),
			rpc: async (name: string, args: Record<string, string>) => {
				const answer = await rpc(name, args);
				if (name === 'set_integration_tokens') Object.assign(db.own()!, { tokens: null, disconnected_at: 't' });
				return answer;
			},
		} as unknown as DbClient;
		assertEquals(await connect(db, '7', client), 'store_failed', label);
		assertEquals([db.own()!.tokens, db.own()!.disconnected_at !== null], [null, true], label);
	}
});

Deno.test('a connect another tab finishes before a refused one cleans up keeps its tokens', async () => {
	for (const [label, rows] of starts) {
		const db = new FakeDb(rows());
		db.fail.live = DOWN;
		db.before.drop = () => {
			Object.assign(db.own()!, { external_id: '8', tokens: '8', disconnected_at: null });
		};
		assertEquals(await connect(db), 'store_failed', label);
		assertEquals([db.own()!.external_id, db.own()!.tokens, db.own()!.disconnected_at], ['8', '8', null], label);
	}
});

Deno.test('a sync uses only a live link', async () => {
	const read = async (r: Row[]) => (await readLiveStravaTokens(new FakeDb(r).client(), 'me'))?.access_token ?? null;
	assertEquals(await read([row('me', { external_id: '7', tokens: '7' })]), '7');
	assertEquals(await read([row('me', { external_id: '7', tokens: '7', disconnected_at: 't' })]), null);
	assertEquals(await read([]), null);
});
