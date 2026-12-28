// A sign-in that could not be refreshed is a failed read, not a signed-out
// viewer (decisions § 3486). Invocation:
//   npx tsx --test src/lib/core/session_read.test.ts
//
// The refresh cases run the real supabase-js client over a stored, expired
// session, because the rule rests on what the library does with that session.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createClient, type Session } from '@supabase/supabase-js';

import { readSessionFrom, requireSessionFrom, type SessionSource } from './session_read';

const USER = 'aaaaaaaa-0000-4000-8000-000000000001';

function stored(expiresInS: number): Session {
	return {
		access_token: 'stored-access',
		refresh_token: 'stored-refresh',
		token_type: 'bearer',
		expires_in: 3600,
		expires_at: Math.floor(Date.now() / 1000) + expiresInS,
		user: { id: USER, app_metadata: {}, user_metadata: {}, aud: 'authenticated', created_at: '' },
	};
}

function client(session: Session | null, answer: () => Promise<Response>) {
	const kept = new Map<string, string>();
	if (session) kept.set('sign-in', JSON.stringify(session));
	let requests = 0;
	const { auth } = createClient('http://auth.invalid', 'anon-key', {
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
			fetch: () => {
				requests++;
				return answer();
			},
		},
	});
	return { auth, kept, requests: () => requests };
}

test('an expired sign-in the server could not be reached for throws, and is kept', async (t) => {
	const real = Date.now;
	let skew = 0;
	t.mock.method(Date, 'now', () => real() + skew);
	const c = client(stored(-60), async () => {
		// Past the library's own retry window, so it gives up at once.
		skew += 40_000;
		throw new TypeError('Failed to fetch');
	});
	const read = await readSessionFrom(c.auth);
	assert.equal(read.session, null);
	assert.equal(read.error?.name, 'AuthRetryableFetchError');
	assert.equal((read.error as unknown as { code?: string }).code, 'sign_in_unread');
	assert.equal(c.requests(), 1, 'the second ask must not send another refresh');
	assert.ok(c.kept.has('sign-in'), 'the runner is still signed in on this browser');
	await assert.rejects(requireSessionFrom(c.auth), { name: 'AuthRetryableFetchError', code: 'sign_in_unread' });
});

test('a sign-in the server refused to refresh is signed out', async () => {
	const c = client(stored(-60), async () =>
		new Response(JSON.stringify({ error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token' }), {
			status: 400,
			headers: { 'content-type': 'application/json' },
		}),
	);
	assert.deepEqual(await readSessionFrom(c.auth), { session: null, error: null });
	assert.equal(c.requests(), 1);
	assert.equal(await requireSessionFrom(c.auth), null);
});

test('a signed-out viewer and a live sign-in answer without a request', async () => {
	const refuse = async (): Promise<Response> => {
		throw new Error('no request expected');
	};
	const out = client(null, refuse);
	assert.deepEqual(await readSessionFrom(out.auth), { session: null, error: null });
	const live = client(stored(3600), refuse);
	assert.equal((await requireSessionFrom(live.auth))?.user.id, USER);
	assert.equal(out.requests() + live.requests(), 0);
});

test('a sign-in another tab refreshed meanwhile is used, not reported as failed', async () => {
	const fresh = stored(3600);
	const answers = [
		{ data: { session: null }, error: new Error('refresh discarded') },
		{ data: { session: fresh }, error: null },
	];
	const auth: SessionSource = { getSession: async () => answers.shift()! };
	assert.deepEqual(await readSessionFrom(auth), { session: fresh, error: null });
});
