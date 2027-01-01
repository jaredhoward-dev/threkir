// A request is never sent as a visitor's while a stored sign-in cannot be
// refreshed (decisions § 3527). Invocation:
//   npx tsx --test src/lib/core/visitor_fetch.test.ts
//
// Runs the real supabase-js client, because the rule rests on what the library
// sends and on how each of its parts reads the refusal.

import { test, type TestContext } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

import { errorCopyKey } from '../i18n/error_copy';
import { classifyImportFailure } from '../integrations/import_failures';
import { edgeFunctionErrorCode } from './edge_function_error';
import { asksWhoIsHere, isAnonAllowed, readsAsVisitor } from './public_paths';
import { readSessionFrom } from './session_read';
import { dbError, SIGN_IN_UNREAD } from './supabase_error';
import { visitorFetch } from './visitor_fetch';

type Stored = 'none' | 'live' | 'expired';
const ANON = 'Bearer anon-key';

function session(expiresInS: number, token = 'stored-access') {
	return {
		access_token: token,
		refresh_token: 'stored-refresh',
		token_type: 'bearer',
		expires_in: 3600,
		expires_at: Math.floor(Date.now() / 1000) + expiresInS,
		user: { id: 'aaaaaaaa-0000-4000-8000-000000000001', app_metadata: {}, user_metadata: {}, aud: 'authenticated', created_at: '' },
	};
}

function open(t: TestContext, stored: Stored, page: string, refresh: 'unreachable' | 'refused' = 'unreachable', runner: string | null = null) {
	const real = Date.now;
	let skew = 0;
	t.mock.method(Date, 'now', () => real() + skew);
	const kept = new Map<string, string>();
	if (stored !== 'none') kept.set('sign-in', JSON.stringify(session(stored === 'live' ? 3600 : -60)));
	const sent: { path: string; bearer: string | null }[] = [];
	const auth: string[] = [];
	const send: typeof fetch = async (input, init) => {
		const { pathname } = new URL(String(input));
		if (pathname.startsWith('/auth/')) {
			auth.push(pathname);
			if (refresh === 'refused') {
				return Response.json({ error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token' }, { status: 400 });
			}
			// Past the library's own retry window, so it gives up at once.
			skew += 40_000;
			throw new TypeError('Failed to fetch');
		}
		sent.push({ path: pathname, bearer: new Headers(init?.headers).get('Authorization') });
		return Response.json([]);
	};
	const client: SupabaseClient = createClient('http://db.invalid', 'anon-key', {
		auth: {
			autoRefreshToken: false,
			detectSessionInUrl: false,
			persistSession: true,
			storageKey: 'sign-in',
			storage: {
				getItem: (k) => kept.get(k) ?? null,
				setItem: (k, v) => void kept.set(k, v),
				removeItem: (k) => void kept.delete(k),
			},
		},
		global: {
			fetch: visitorFetch({
				anonKey: 'anon-key',
				readSignIn: () => readSessionFrom(client.auth),
				openToVisitors: () => readsAsVisitor(page),
				runner: () => runner,
				send,
			}),
		},
	});
	return { client, kept, sent, auth };
}

test('on a page that needs a sign-in, nothing goes out as a visitor', async (t) => {
	const { client, sent } = open(t, 'expired', '/runs');
	const results = {
		read: await client.from('runs').select('id'),
		single: await client.from('runs').select('id').eq('id', '1').maybeSingle(),
		count: await client.from('runs').select('id', { count: 'exact', head: true }),
		insert: await client.from('runs').insert({ id: '1' }),
		update: await client.from('runs').update({ title: 'x' }).eq('id', '1'),
		remove: await client.from('runs').delete().eq('id', '1'),
		rpc: await client.rpc('get_my_profile'),
		upload: await client.storage.from('runs').upload('a/b.gz', new Blob(['x'])),
		download: await client.storage.from('runs').download('a/b.gz'),
		unstore: await client.storage.from('runs').remove(['a/b.gz']),
	};
	for (const [name, { data, error }] of Object.entries(results)) {
		assert.equal(data, null, name);
		assert.equal((error as unknown as { code?: string } | null)?.code, SIGN_IN_UNREAD, name);
		assert.equal(errorCopyKey(dbError(error)), 'coachChat.errorSignInUnread', name);
	}
	const invoked = await client.functions.invoke('events-checkout', { body: {} });
	assert.equal(await edgeFunctionErrorCode(invoked.error), SIGN_IN_UNREAD);
	assert.deepEqual(sent, []);
});

test('a page open to visitors reads as one, and holds only a change to rows', async (t) => {
	const { client, sent } = open(t, 'expired', '/share/run/1');
	assert.equal((await client.from('public_runs').select('id')).error, null);
	assert.equal((await client.rpc('public_run_share')).error, null);
	assert.equal((await client.storage.from('run-photos').createSignedUrls(['a.jpg'], 60)).error, null);
	assert.equal((await client.functions.invoke('donations-checkout', { body: {} })).error, null);
	assert.equal(sent.length, 4);
	assert.ok(sent.every((s) => s.bearer === ANON));

	assert.equal((await client.from('runs').update({ title: 'x' }).eq('id', '1')).error?.code, SIGN_IN_UNREAD);
	assert.equal((await client.from('runs').delete().eq('id', '1')).error?.code, SIGN_IN_UNREAD);
	assert.ok((await client.storage.from('runs').remove(['a/b.gz'])).error);
	assert.equal(sent.length, 4);
});

const OWN_TABLES = ['notifications', 'saved_routes', 'body_metrics', 'user_settings', 'user_device_settings'];
const OWN_RPCS = [
	'get_my_profile', 'dm_threads', 'park_ticks', 'park_collection_ticks', 'park_course_records',
	'park_course_month_runners', 'global_segment_leaderboard', 'global_segment_completions', 'global_segment_board_standing',
];

test('a page open to visitors holds what is the runner\'s own, and reads the rest', async (t) => {
	for (const page of ['/parks', '/parks/us-va/x/y', '/explore', '/nutrition/fuel']) {
		const { client, sent } = open(t, 'expired', page);
		for (const table of OWN_TABLES) {
			assert.equal((await client.from(table).select('*')).error?.code, SIGN_IN_UNREAD, `${page} ${table}`);
		}
		for (const rpc of OWN_RPCS) {
			assert.equal((await client.rpc(rpc, undefined, { get: true })).error?.code, SIGN_IN_UNREAD, `${page} ${rpc}`);
		}
		assert.equal(sent.length, 0);
		assert.equal((await client.from('parks').select('*')).error, null);
		assert.equal((await client.rpc('discoverable_routes_in_bbox')).error, null);
		assert.deepEqual(sent.map((s) => s.bearer), [ANON, ANON]);
	}
});

test('the runner\'s own rows are held in a table visitors may read too, and nobody else\'s', async (t) => {
	const me = 'aaaaaaaa-0000-4000-8000-000000000001';
	const other = 'bbbbbbbb-0000-4000-8000-000000000002';
	for (const page of ['/recap/2026', '/recap/2026/1', '/share/run/1']) {
		const { client, sent } = open(t, 'expired', page, 'unreachable', me);
		assert.equal((await client.from('runs').select('id').eq('user_id', me)).error?.code, SIGN_IN_UNREAD, page);
		assert.equal((await client.from('run_photos').select('id').eq('owner_id', me)).error?.code, SIGN_IN_UNREAD, page);
		assert.equal(sent.length, 0);
		assert.equal((await client.from('runs').select('id').eq('user_id', other)).error, null, page);
		assert.equal((await client.from('runs').select('id').eq('id', me)).error, null, page);
		assert.equal(sent.length, 2);
	}
	const live = open(t, 'live', '/recap/2026', 'unreachable', me);
	assert.equal((await live.client.from('runs').select('id').eq('user_id', me)).error, null);
	assert.deepEqual(live.sent.map((s) => s.bearer), ['Bearer stored-access']);
});

test('a visitor with no sign-in is never held, whatever is asked', async (t) => {
	const { client, sent, auth } = open(t, 'none', '/parks');
	for (const table of OWN_TABLES) assert.equal((await client.from(table).select('*')).error, null);
	for (const rpc of OWN_RPCS) assert.equal((await client.rpc(rpc, undefined, { get: true })).error, null);
	assert.equal(sent.length, OWN_TABLES.length + OWN_RPCS.length);
	assert.deepEqual(auth, []);
});

test('a signed-out visitor reads and calls freely, on any page', async (t) => {
	for (const page of ['/share/run/1', '/live/1', '/runs']) {
		const { client, sent, auth } = open(t, 'none', page);
		assert.equal((await client.from('runs').select('id')).error, null, page);
		assert.equal((await client.rpc('public_run_share')).error, null, page);
		assert.equal((await client.storage.from('run-photos').createSignedUrls(['a.jpg'], 60)).error, null, page);
		assert.deepEqual(sent.map((s) => s.bearer), [ANON, ANON, ANON], page);
		assert.deepEqual(auth, [], page);
	}
});

test('a live sign-in sends its own token', async (t) => {
	const { client, sent } = open(t, 'live', '/runs');
	assert.equal((await client.from('runs').select('id')).error, null);
	assert.deepEqual(sent, [{ path: '/rest/v1/runs', bearer: 'Bearer stored-access' }]);
});

test('a refresh the server refused is a sign-out, and a read goes as a visitor', async (t) => {
	const { client, kept, sent } = open(t, 'expired', '/runs', 'refused');
	assert.equal((await client.from('runs').select('id')).error, null);
	assert.deepEqual(sent.map((s) => s.bearer), [ANON]);
	assert.equal(kept.has('sign-in'), false);
});

test('a change to rows is refused when the server ends the sign-in during it', async (t) => {
	for (const page of ['/runs', '/share/run/1', '/clubs/x']) {
		const { client, kept, sent } = open(t, 'expired', page, 'refused');
		const results = {
			update: await client.from('runs').update({ title: 'x' }).eq('id', '1'),
			remove: await client.from('runs').delete().eq('id', '1'),
			insert: await client.from('runs').insert({ id: '1' }),
			upsert: await client.from('runs').upsert({ id: '1' }),
		};
		for (const [name, { error }] of Object.entries(results)) {
			assert.equal(error?.code, 'signed_out', `${page} ${name}`);
			assert.equal(errorCopyKey(dbError(error)), 'errorCopy.signedOut', `${page} ${name}`);
			assert.equal(classifyImportFailure(dbError(error)).reason, 'auth', `${page} ${name}`);
		}
		const unstored = await client.storage.from('runs').remove(['a/b.gz']);
		assert.equal(errorCopyKey(dbError(unstored.error)), 'errorCopy.signedOut', page);
		assert.deepEqual(sent, [], page);
		assert.equal(kept.has('sign-in'), false, page);
	}
});

test('a page that depends on who is here is never read as a visitor on a guess', async (t) => {
	for (const page of [
		'/onboarding',
		'/auth/confirm-age',
		'/coaching/accept/t',
		'/challenges/join/t',
		'/clubs/join/t',
		'/clubs/x',
		'/clubs/x/events/1',
		'/events/1',
	]) {
		assert.equal(isAnonAllowed(page), true, page);
		const held = open(t, 'expired', page);
		assert.equal((await held.client.from('clubs').select('id')).error?.code, SIGN_IN_UNREAD, page);
		assert.equal((await held.client.rpc('get_my_profile')).error?.code, SIGN_IN_UNREAD, page);
		assert.deepEqual(held.sent, [], page);

		const visitor = open(t, 'none', page);
		assert.equal((await visitor.client.from('clubs').select('id')).error, null, page);
		assert.deepEqual(visitor.sent.map((s) => s.bearer), [ANON], page);
	}
	for (const page of ['/', '/login', '/auth/callback', '/auth/reset', '/share/club/x', '/live/1', '/safety/confirm', '/fundraisers/1']) {
		assert.equal(asksWhoIsHere(page), false, page);
		assert.equal(readsAsVisitor(page), true, page);
	}
});

test('signing in, signing out and the refresh are never held', async (t) => {
	const { client, kept, auth } = open(t, 'expired', '/runs');
	const signIn = await client.auth.signInWithPassword({ email: 'a@b.test', password: 'x' });
	assert.equal(signIn.error?.name, 'AuthRetryableFetchError', 'the request itself failed, not the hold');
	assert.ok(auth.length >= 1);
	await client.auth.signOut({ scope: 'local' });
	assert.equal(kept.has('sign-in'), false);
	assert.equal((await client.from('runs').select('id')).error, null);
});

test('a sign-in another tab refreshed meanwhile is the one sent', async () => {
	const bearers: (string | null)[] = [];
	const held = visitorFetch({
		anonKey: 'anon-key',
		readSignIn: async () => ({ session: session(3600, 'fresh') as never, error: null }),
		openToVisitors: () => false,
		runner: () => null,
		send: async (_input, init) => {
			bearers.push(new Headers(init?.headers).get('Authorization'));
			return new Response('[]');
		},
	});
	await held('http://db.invalid/rest/v1/runs', { headers: { Authorization: ANON } });
	// A publishable key is not sent to a function as a bearer at all.
	await held('http://db.invalid/functions/v1/x', { method: 'POST' });
	await held('http://db.invalid/rest/v1/runs', { headers: { Authorization: 'Bearer own' } });
	assert.deepEqual(bearers, ['Bearer fresh', 'Bearer fresh', 'Bearer own']);
});

test('the browser client sends through it, and the layout gates on the same list', () => {
	const src = resolve(import.meta.dirname, '../..');
	const client = readFileSync(resolve(src, 'lib/core/supabase.ts'), 'utf-8');
	assert.match(client, /global: \{\s*fetch: visitorFetch\(\{/);
	assert.match(client, /openToVisitors: \(\) => typeof window === 'undefined' \|\| readsAsVisitor\(window\.location\.pathname\)/);
	assert.match(client, /runner: \(\) => runner,/);
	assert.match(
		readFileSync(resolve(src, 'lib/stores/auth.svelte.ts'), 'utf-8'),
		/setRunner\(session\?\.user\.id \?\? null\);/,
	);
	const layout = readFileSync(resolve(src, 'routes/+layout.svelte'), 'utf-8');
	assert.match(layout, /import \{ asksWhoIsHere, isAnonAllowed, isShellless \} from '#lib\/core\/public_paths\.ts';/);
	assert.equal(isAnonAllowed('/share/run/1'), true);
	assert.equal(isAnonAllowed('/live/1'), true);
	assert.equal(isAnonAllowed('/runs'), false);
	assert.equal(isAnonAllowed('/clubs/new'), false);
});
