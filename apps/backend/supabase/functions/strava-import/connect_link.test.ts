/// Run with `cd apps/backend && deno test supabase/functions/strava-import/connect_link.test.ts`.
///
/// A Strava deauthorize revokes the athlete's whole grant to this app, so a
/// connect may revoke a grant only when no other live integration holds the
/// athlete, and a second account may not link an athlete someone holds live
/// (decisions § 2622).

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
	connectLinkDecision,
	deauthorizePreviousGrant,
	mayDeauthorizePreviousGrant,
	mayDeauthorizeRefusedGrant,
	type PreviousGrant,
} from './connect_link.ts';

const ok = (...userIds: string[]) => ({ status: 'ok' as const, userIds });
const failed = { status: 'lookup_failed' as const };

Deno.test('an athlete nobody holds, or only the caller holds, may be linked', () => {
	assertEquals(connectLinkDecision('me', ok()), 'proceed');
	assertEquals(connectLinkDecision('me', ok('me')), 'proceed');
});

Deno.test('an athlete another account holds live is refused', () => {
	assertEquals(connectLinkDecision('me', ok('other')), 'already_linked');
	assertEquals(connectLinkDecision('me', ok('me', 'other')), 'already_linked');
});

Deno.test('a failed holder lookup refuses rather than linking blind', () => {
	assertEquals(connectLinkDecision('me', failed), 'lookup_failed');
});

Deno.test('a refused grant is revoked only when nobody holds the athlete live', () => {
	assert(mayDeauthorizeRefusedGrant(ok()));
	assert(!mayDeauthorizeRefusedGrant(ok('me')), 'the caller\'s own live link would be cut off');
	assert(!mayDeauthorizeRefusedGrant(ok('other')), 'another account\'s live link would be cut off');
	assert(!mayDeauthorizeRefusedGrant(failed));
});

const prev = (over: Partial<PreviousGrant> = {}): PreviousGrant => ({
	externalId: 'old-athlete',
	accessToken: 'old-access',
	refreshToken: 'old-refresh',
	tokenExpiry: '2026-11-29T12:00:00Z',
	...over,
});

Deno.test('a reconnect to a different athlete revokes the old grant', () => {
	assert(mayDeauthorizePreviousGrant('me', prev(), 'new-athlete', ok('me')));
	assert(mayDeauthorizePreviousGrant('me', prev(), 'new-athlete', ok()));
});

Deno.test('a reconnect to the same athlete keeps the grant the new tokens ride on', () => {
	assert(mayDeauthorizePreviousGrant('me', prev({ externalId: 'same' }), 'other', ok('me')), 'positive control');
	assert(!mayDeauthorizePreviousGrant('me', prev({ externalId: 'same' }), 'same', ok('me')));
});

Deno.test('the old grant stays when someone else holds it, the lookup failed, or there is nothing to revoke', () => {
	assert(mayDeauthorizePreviousGrant('me', prev(), 'new-athlete', ok('me')), 'positive control');
	assert(!mayDeauthorizePreviousGrant('me', prev(), 'new-athlete', ok('me', 'other')));
	assert(!mayDeauthorizePreviousGrant('me', prev(), 'new-athlete', failed));
	assert(!mayDeauthorizePreviousGrant('me', null, 'new-athlete', ok()));
	assert(!mayDeauthorizePreviousGrant('me', prev({ accessToken: null }), 'new-athlete', ok()));
});

function recordingFetch(tokenStatus: number | 'throw', deauthStatus: number) {
	const calls: Array<{ url: string; body?: unknown; auth?: string | null }> = [];
	const impl = ((url: string, init?: RequestInit) => {
		calls.push({
			url,
			body: typeof init?.body === 'string' ? JSON.parse(init.body) : undefined,
			auth: new Headers(init?.headers).get('Authorization'),
		});
		if (url.endsWith('/oauth/token')) {
			if (tokenStatus === 'throw') return Promise.reject(new TypeError('offline'));
			return Promise.resolve(Response.json({ access_token: 'fresh-access' }, { status: tokenStatus }));
		}
		return Promise.resolve(new Response('{}', { status: deauthStatus }));
	}) as unknown as typeof fetch;
	return { impl, calls };
}

const client = { id: 'cid', secret: 'csecret' };
const before = Date.parse('2026-11-29T11:00:00Z');
const after = Date.parse('2026-11-29T13:00:00Z');

Deno.test('a live previous token is revoked as stored, with no refresh', async () => {
	const f = recordingFetch(200, 200);
	assertEquals(await deauthorizePreviousGrant(prev(), client, before, f.impl), 'ok');
	assertEquals(f.calls.map((c) => c.url), ['https://www.strava.com/oauth/deauthorize']);
	assertEquals(f.calls[0].auth, 'Bearer old-access');
});

Deno.test('an expired previous token is refreshed once, and the fresh token revokes the grant', async () => {
	const f = recordingFetch(200, 200);
	assertEquals(await deauthorizePreviousGrant(prev(), client, after, f.impl), 'ok');
	assertEquals(f.calls.map((c) => c.url), [
		'https://www.strava.com/oauth/token',
		'https://www.strava.com/oauth/deauthorize',
	]);
	assertEquals(f.calls[0].body, {
		client_id: 'cid',
		client_secret: 'csecret',
		grant_type: 'refresh_token',
		refresh_token: 'old-refresh',
	});
	assertEquals(f.calls[1].auth, 'Bearer fresh-access');
});

Deno.test('a failed refresh still tries the stored token, and nothing throws', async () => {
	const refused = recordingFetch(400, 401);
	assertEquals(await deauthorizePreviousGrant(prev(), client, after, refused.impl), 'failed');
	assertEquals(refused.calls[1].auth, 'Bearer old-access');
	const offline = recordingFetch('throw', 200);
	assertEquals(await deauthorizePreviousGrant(prev(), client, after, offline.impl), 'ok');
	assertEquals(offline.calls[1].auth, 'Bearer old-access');
});
