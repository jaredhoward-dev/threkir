// Run with `npx tsx --test src/lib/integrations/strava_oauth_callback.test.ts`.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { AppError } from '../core/app_error';
import {
	STRAVA_OAUTH_STATE_KEY,
	completeStravaCallback,
	consumeOAuthState,
	isStravaOAuthCallback,
	storeOAuthState,
	stravaConnectRequest,
	type StravaConnectBody,
} from './strava_oauth_callback';

const ORIGIN = 'https://app.example';

function memoryStore(): Storage {
	const items = new Map<string, string>();
	return {
		getItem: (k: string) => items.get(k) ?? null,
		setItem: (k: string, v: string) => void items.set(k, v),
		removeItem: (k: string) => void items.delete(k),
		clear: () => items.clear(),
		key: () => null,
		get length() {
			return items.size;
		},
	};
}

/// A FunctionsHttpError's shape: the function's envelope rides on `context`.
function httpError(status: number, body: string): Error & { context: Response } {
	return Object.assign(new Error('Edge Function returned a non-2xx status code'), {
		name: 'FunctionsHttpError',
		context: new Response(body, { status, headers: { 'Content-Type': 'application/json' } }),
	});
}

/// One tab: a store, and the bodies that reached the function.
function tab(answer: { data: unknown; error: unknown } = { data: { complete: true }, error: null }) {
	const store = memoryStore();
	const sent: StravaConnectBody[] = [];
	return {
		store,
		sent,
		signedIn: true,
		complete(query: string) {
			return completeStravaCallback(new URLSearchParams(query), ORIGIN, {
				consumeState: () => consumeOAuthState(store),
				signedIn: async () => this.signedIn,
				connect: async (body) => {
					sent.push(body);
					return answer;
				},
			});
		},
	};
}

async function refusal(run: Promise<unknown>): Promise<AppError> {
	try {
		await run;
	} catch (err) {
		assert.ok(err instanceof AppError, `expected an AppError, got ${String(err)}`);
		return err;
	}
	assert.fail('the callback was accepted');
}

const GOOD = 'code=abc&scope=read,activity:read_all&state=s-1';

test('a callback whose state matches sends the code, the scope and the redirect it was issued for', async () => {
	const t = tab({ data: { imported: 3, complete: true, athlete_id: '42' }, error: null });
	storeOAuthState(t.store, 's-1');
	const result = await t.complete(GOOD);
	assert.deepEqual(t.sent, [
		{
			action: 'connect',
			code: 'abc',
			scope: 'read,activity:read_all',
			redirect_uri: 'https://app.example/settings/integrations',
		},
	]);
	assert.equal(result.imported, 3);
	assert.equal(result.complete, true);
	assert.equal(result.athleteId, '42');
});

test('a callback with no stored state is refused and the code is not sent', async () => {
	const t = tab();
	const err = await refusal(t.complete(GOOD));
	assert.equal(err.key, 'settingsIntegrations.stravaErrStateMismatch');
	assert.deepEqual(t.sent, []);
});

test('a callback that carries no state is refused even when one is stored', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete('code=abc&scope=read'));
	assert.equal(err.key, 'settingsIntegrations.stravaErrStateMismatch');
	assert.deepEqual(t.sent, []);
});

test('an empty stored state does not match a callback with an empty state', async () => {
	const t = tab();
	storeOAuthState(t.store, '');
	for (const query of ['code=abc&scope=read', 'code=abc&scope=read&state=']) {
		t.store.setItem(STRAVA_OAUTH_STATE_KEY, '');
		const err = await refusal(t.complete(query));
		assert.equal(err.key, 'settingsIntegrations.stravaErrStateMismatch');
	}
	assert.deepEqual(t.sent, []);
});

test('a callback whose state differs from the stored one is refused and the code is not sent', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete('code=attacker&scope=read,activity:read_all&state=s-2'));
	assert.equal(err.key, 'settingsIntegrations.stravaErrStateMismatch');
	assert.equal(err.message, 'strava_oauth_state_mismatch');
	assert.deepEqual(t.sent, []);
});

test('a state is good for one callback: the same URL a second time is refused', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	await t.complete(GOOD);
	const err = await refusal(t.complete(GOOD));
	assert.equal(err.key, 'settingsIntegrations.stravaErrStateMismatch');
	assert.equal(t.sent.length, 1);
});

test('a refused callback spends the state too, so the right one cannot follow a wrong guess', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	await refusal(t.complete('code=abc&scope=read&state=guess'));
	assert.equal(t.store.getItem(STRAVA_OAUTH_STATE_KEY), null);
	await refusal(t.complete(GOOD));
	assert.deepEqual(t.sent, []);
});

test('a callback with no code is refused, and spends the state', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete('scope=read&state=s-1'));
	assert.equal(err.key, 'settingsIntegrations.stravaErrCodeRejected');
	assert.equal(err.message, 'strava_oauth_missing_code');
	assert.deepEqual(t.sent, []);
	assert.equal(t.store.getItem(STRAVA_OAUTH_STATE_KEY), null);
});

test('access the runner denied on Strava says so, sends nothing and spends the state', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete('error=access_denied&state=s-1'));
	assert.equal(err.key, 'settingsIntegrations.stravaErrDenied');
	assert.deepEqual(t.sent, []);
	assert.equal(t.store.getItem(STRAVA_OAUTH_STATE_KEY), null);
});

test('an error outranks a code on the same callback, and its text is never the sentence', async () => {
	const t = tab();
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete(`${GOOD}&error=<b>pwned</b>`));
	assert.equal(err.key, 'settingsIntegrations.stravaErrCodeRejected');
	assert.deepEqual(t.sent, []);
});

test('the page treats a denial as a callback, and an unrelated error parameter as none', () => {
	const is = (q: string) => isStravaOAuthCallback(new URLSearchParams(q));
	assert.equal(is(GOOD), true);
	assert.equal(is('code=abc'), true);
	assert.equal(is('error=access_denied&state=s-1'), true);
	assert.equal(is('error=access_denied'), false);
	assert.equal(is('state=s-1'), false);
	assert.equal(is(''), false);
});

test('a signed-out tab does not send the code', async () => {
	const t = tab();
	t.signedIn = false;
	storeOAuthState(t.store, 's-1');
	await assert.rejects(t.complete(GOOD), /Not signed in/);
	assert.deepEqual(t.sent, []);
});

test('an exchange Strava refused is the code-rejected sentence, never the function code', async () => {
	const t = tab({
		data: null,
		error: httpError(502, JSON.stringify({ error: 'strava_token_exchange_failed' })),
	});
	storeOAuthState(t.store, 's-1');
	const err = await refusal(t.complete(GOOD));
	assert.equal(err.key, 'settingsIntegrations.stravaErrCodeRejected');
	assert.equal(err.message, 'strava_token_exchange_failed');
	assert.equal(t.sent.length, 1);
});

test('a missing scope and an athlete linked elsewhere each keep their own sentence', async () => {
	for (const [code, status, key] of [
		['missing_scope', 400, 'settingsIntegrations.stravaErrMissingScope'],
		['strava_already_linked', 409, 'settingsIntegrations.stravaErrAlreadyLinked'],
	] as const) {
		const t = tab({ data: null, error: httpError(status, JSON.stringify({ error: code })) });
		storeOAuthState(t.store, 's-1');
		assert.equal((await refusal(t.complete(GOOD))).key, key);
	}
});

test('a failure with no readable body is thrown as it came, not as a finished import', async () => {
	const relay = new Error('Failed to send a request to the Edge Function');
	const t = tab({ data: null, error: relay });
	storeOAuthState(t.store, 's-1');
	await assert.rejects(t.complete(GOOD), (err) => err === relay);
});

test('a 2xx body that does not say the window was walked is not a finished import', async () => {
	for (const data of [null, 'ok', { imported: 5 }, { imported: 5, complete: true, error: 'upstream' }]) {
		const t = tab({ data, error: null });
		storeOAuthState(t.store, 's-1');
		assert.equal((await t.complete(GOOD)).complete, false, JSON.stringify(data));
	}
});

test('the request is built from the stored state alone when called directly', () => {
	const params = new URLSearchParams(GOOD);
	assert.equal(stravaConnectRequest(params, ORIGIN, 's-1').code, 'abc');
	for (const stashed of [null, '', 's-2', 's-1 ', 'S-1']) {
		assert.throws(() => stravaConnectRequest(params, ORIGIN, stashed), AppError, JSON.stringify(stashed));
	}
});

test('a store that throws reads as no state, and is still cleared', () => {
	const removed: string[] = [];
	const broken = {
		getItem: () => {
			throw new Error('SecurityError');
		},
		setItem: () => {
			throw new Error('QuotaExceededError');
		},
		removeItem: (k: string) => void removed.push(k),
	};
	storeOAuthState(broken, 's-1');
	assert.equal(consumeOAuthState(broken), null);
	assert.deepEqual(removed, [STRAVA_OAUTH_STATE_KEY]);
	assert.equal(consumeOAuthState(null), null);
	storeOAuthState(null, 's-1');
});
