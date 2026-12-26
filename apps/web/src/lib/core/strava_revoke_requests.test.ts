/// What `fetchStravaRevokeUnconfirmed` and `clearStravaRevokeUnconfirmed` ask
/// PostgREST for (decisions § 3380), the web half of the phone's
/// `fetch_integrations_live_test.dart`. `data.ts` cannot be imported under tsx,
/// so it is bundled here with a real supabase-js client on a fake `fetch`, the
/// signed-in runner made up, and every import neither function uses left empty.
import { before, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { createClient } from '@supabase/supabase-js';
import { build } from 'esbuild';

const HERE = import.meta.dirname;

interface Asked {
	method: string;
	path: string;
	query: Record<string, string>;
	body: unknown;
}

let asked: Asked[] = [];
let answer: () => Response;
const auth: { user: { id: string } | null } = { user: null };

let api: {
	fetchStravaRevokeUnconfirmed(): Promise<boolean>;
	clearStravaRevokeUnconfirmed(): Promise<void>;
};

before(async () => {
	const supabase = createClient('http://supabase.test', 'anon-key', {
		auth: { persistSession: false, autoRefreshToken: false },
		global: {
			fetch: async (input, init) => {
				const url = new URL(String(input));
				asked.push({
					method: init?.method ?? 'GET',
					path: url.pathname,
					query: Object.fromEntries(url.searchParams),
					body: init?.body ? JSON.parse(String(init.body)) : null,
				});
				return answer();
			},
		},
	});
	Object.assign(globalThis, { __revokeTest: { supabase, auth } });

	const built = await build({
		stdin: {
			contents: "export { fetchStravaRevokeUnconfirmed, clearStravaRevokeUnconfirmed } from './data.ts';",
			resolveDir: HERE,
		},
		bundle: true,
		format: 'esm',
		write: false,
		logLevel: 'silent',
		tsconfigRaw: {},
		plugins: [
			{
				name: 'only-the-two-readers',
				setup(b) {
					b.onResolve({ filter: /.*/ }, ({ path, kind }) => {
						if (kind === 'entry-point') return;
						if (path === './data.ts') return { path: resolve(HERE, 'data.ts') };
						if (/(^|\/)schema(\.ts)?$/.test(path)) return { path: resolve(HERE, 'schema.ts') };
						if (/(^|\/)supabase(\.ts)?$/.test(path)) return { path: 'supabase', namespace: 'given' };
						if (/(^|\/)auth\.svelte(\.ts)?$/.test(path)) return { path: 'auth', namespace: 'given' };
						return { path: 'empty', namespace: 'empty' };
					});
					b.onLoad({ filter: /.*/, namespace: 'given' }, ({ path }) => ({
						contents: `export const ${path} = globalThis.__revokeTest.${path};`,
					}));
					b.onLoad({ filter: /.*/, namespace: 'empty' }, () => ({
						contents: `const empty = new Proxy(class {}, { get: (_, key) => (key === '__esModule' || typeof key === 'symbol' ? undefined : empty), apply: () => empty, construct: () => ({}) });
							module.exports = empty;`,
					}));
				},
			},
		],
	});
	const code = Buffer.from(built.outputFiles[0].contents).toString('base64');
	api = await import(`data:text/javascript;base64,${code}`);
});

const json = (status: number, body: unknown) =>
	new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

beforeEach(() => {
	asked = [];
	answer = () => json(200, []);
	auth.user = { id: 'user-1' };
});

test('an unconfirmed revoke is read from the runner\'s own disconnected Strava link only', async () => {
	assert.equal(await api.fetchStravaRevokeUnconfirmed(), false);
	assert.deepEqual(asked, [
		{
			method: 'GET',
			path: '/rest/v1/integrations',
			query: {
				select: 'id',
				user_id: 'eq.user-1',
				provider: 'eq.strava',
				disconnected_at: 'not.is.null',
				revoke_unconfirmed_at: 'not.is.null',
			},
			body: null,
		},
	]);
});

test('a link that carries the mark is a yes', async () => {
	answer = () => json(200, [{ id: 'link-1' }]);
	assert.equal(await api.fetchStravaRevokeUnconfirmed(), true);
});

test('a read the server refused is a no, and does not throw', async (t) => {
	const warned = t.mock.method(console, 'warn', () => {});
	answer = () => json(400, { code: '42703', message: 'column does not exist' });
	assert.equal(await api.fetchStravaRevokeUnconfirmed(), false);
	assert.equal(warned.mock.callCount(), 1);
});

test('clearing it writes that column alone, on the runner\'s own Strava link', async () => {
	answer = () => new Response(null, { status: 204 });
	await api.clearStravaRevokeUnconfirmed();
	assert.deepEqual(asked, [
		{
			method: 'PATCH',
			path: '/rest/v1/integrations',
			query: { user_id: 'eq.user-1', provider: 'eq.strava' },
			body: { revoke_unconfirmed_at: null },
		},
	]);
});

test('a clear the server refused does not throw, so closing the notice still works', async (t) => {
	const warned = t.mock.method(console, 'warn', () => {});
	answer = () => json(403, { code: '42501', message: 'refused' });
	await api.clearStravaRevokeUnconfirmed();
	assert.equal(asked.length, 1);
	assert.equal(warned.mock.callCount(), 1);
});

test('signed out, neither asks anything', async () => {
	auth.user = null;
	assert.equal(await api.fetchStravaRevokeUnconfirmed(), false);
	await api.clearStravaRevokeUnconfirmed();
	assert.deepEqual(asked, []);
});
