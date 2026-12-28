// A page opened while the stored sign-in cannot be refreshed waits on a Retry
// screen instead of going to /login (decisions § 3506). Invocation:
//   npx tsx --test src/lib/stores/sign_in_unread.test.ts
//
// Runs the real supabase-js client, because the rule rests on which events it
// sends and on what it remembers of a failed refresh.

import { test, type TestContext } from 'node:test';
import { strict as assert } from 'node:assert';
import { createClient } from '@supabase/supabase-js';

import { readSessionFrom } from '../core/session_read';
import { eventEndsSession, mustSignIn } from './auth_ready';

function storedSignIn(): Map<string, string> {
	const session = {
		access_token: 'stored-access',
		refresh_token: 'stored-refresh',
		token_type: 'bearer',
		expires_in: 3600,
		expires_at: Math.floor(Date.now() / 1000) - 60,
		user: { id: 'aaaaaaaa-0000-4000-8000-000000000001', app_metadata: {}, user_metadata: {}, aud: 'authenticated', created_at: '' },
	};
	return new Map([['sign-in', JSON.stringify(session)]]);
}

function open(kept: Map<string, string>, answer: () => Promise<Response>) {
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
	const events: { event: string; session: unknown }[] = [];
	const started = new Promise<void>((resolve) => {
		auth.onAuthStateChange((event, session) => {
			events.push({ event, session });
			if (event === 'INITIAL_SESSION') resolve();
		});
	});
	return { auth, events, started, requests: () => requests };
}

function unreachable(t: TestContext) {
	const real = Date.now;
	let skew = 0;
	t.mock.method(Date, 'now', () => real() + skew);
	return async (): Promise<Response> => {
		// Past the library's own retry window, so it gives up at once.
		skew += 40_000;
		throw new TypeError('Failed to fetch');
	};
}

const refused = async () =>
	new Response(JSON.stringify({ error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token' }), {
		status: 400,
		headers: { 'content-type': 'application/json' },
	});

const landing = (error: unknown) =>
	mustSignIn({ loading: false, loggedIn: false, signInUnread: error != null, gatedPath: true });

test('a refresh that could not reach the server opens with no session, and is not a sign-out', async (t) => {
	const c = open(storedSignIn(), unreachable(t));
	await c.started;
	assert.deepEqual(c.events, [{ event: 'INITIAL_SESSION', session: null }]);
	assert.equal(c.events.some((e) => eventEndsSession(e.event, e.session)), false);
	const { error } = await readSessionFrom(c.auth);
	assert.ok(error);
	assert.equal(landing(error), false);
});

test('a refresh the server refused is a sign-out and goes to /login', async () => {
	const c = open(storedSignIn(), refused);
	await c.started;
	assert.ok(c.events.some((e) => e.event === 'SIGNED_OUT' && eventEndsSession(e.event, e.session)));
	const { error } = await readSessionFrom(c.auth);
	assert.equal(error, null);
	assert.equal(landing(error), true);
});

test('a viewer with no stored sign-in goes to /login', async () => {
	const c = open(new Map(), refused);
	await c.started;
	const { error } = await readSessionFrom(c.auth);
	assert.equal(landing(error), true);
	assert.equal(c.requests(), 0);
});

test('nobody is sent to /login from a public page, while loading, or signed in', () => {
	const out = { loading: false, loggedIn: false, signInUnread: false, gatedPath: true };
	assert.equal(mustSignIn(out), true);
	assert.equal(mustSignIn({ ...out, gatedPath: false }), false);
	assert.equal(mustSignIn({ ...out, loading: true }), false);
	assert.equal(mustSignIn({ ...out, loggedIn: true }), false);
});

// Why Retry loads the page again, and what the Coach's copy tells the runner.
// If this fails, supabase-js can be asked again in place: do that instead.
test('supabase-js answers from memory after a failed refresh, and a fresh client asks at once', async (t) => {
	const kept = storedSignIn();
	const answer = unreachable(t);
	const c = open(kept, answer);
	await c.started;
	assert.equal(c.requests(), 1);
	assert.ok((await c.auth.refreshSession()).error);
	assert.ok((await c.auth.refreshSession({ refresh_token: 'stored-refresh' })).error);
	assert.equal(c.requests(), 1);

	const reloaded = open(kept, answer);
	await reloaded.started;
	assert.equal(reloaded.requests(), 1);
});
