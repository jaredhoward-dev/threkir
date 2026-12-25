// Run with `npx tsx --test src/lib/integrations/strava_connect_error.test.ts`.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { AppError } from '../core/app_error';
import { errorCopy } from '../i18n/error_copy';
import { en } from '../i18n/locales/en';
import { messages as de } from '../i18n/locales/de';
import { messages as es } from '../i18n/locales/es';
import { messages as fr } from '../i18n/locales/fr';
import { messages as ja } from '../i18n/locales/ja';
import { messages as ptBR } from '../i18n/locales/pt-BR';
import { messages as ptPT } from '../i18n/locales/pt-PT';
import {
	STRAVA_CONNECT_ERROR_KEYS,
	STRAVA_UNAVAILABLE_CODE,
	STRAVA_UNAVAILABLE_KEY,
	stravaConnectAppError,
	stravaRefusal,
} from './strava_connect_error';
import { stravaConnectError } from './strava_sync_result';

const LOCALES = { en, de, es, fr, ja, 'pt-BR': ptBR, 'pt-PT': ptPT };

const t = (key: string) => (en as Record<string, string>)[key] ?? key;

test('a worded refusal throws its catalogue key and keeps the code for the log', () => {
	const err = stravaConnectAppError('missing_scope');
	assert.ok(err instanceof AppError);
	assert.equal(err.key, 'settingsIntegrations.stravaErrMissingScope');
	assert.equal(err.message, 'missing_scope');
});

test('the card shows the sentence, never the code', () => {
	for (const code of ['missing_scope', 'strava_already_linked', 'strava_token_exchange_failed', 'strava_not_configured', 'unauthorized', 'refresh_failed']) {
		const shown = errorCopy(stravaConnectAppError(code), t, 'test');
		assert.ok(!shown.includes(code), `${code} reached the card: ${shown}`);
		assert.ok(!shown.includes('settingsIntegrations.'), `${code} rendered a key: ${shown}`);
	}
});

test('an unworded refusal is left to the caller to rethrow as it came', () => {
	assert.equal(stravaConnectAppError('store_tokens_failed'), null);
	assert.equal(stravaConnectAppError(null), null);
});

/// A FunctionsHttpError's shape: the function's envelope rides on `context`.
function httpError(status: number, body: string): Error & { context: Response } {
	return Object.assign(new Error('Edge Function returned a non-2xx status code'), {
		name: 'FunctionsHttpError',
		context: new Response(body, { status, headers: { 'Content-Type': 'application/json' } }),
	});
}

test('a refused sync or disconnect shows the sentence for a worded code, never the code', async () => {
	const err = await stravaRefusal(httpError(503, JSON.stringify({ error: 'strava_not_configured' })));
	assert.ok(err instanceof AppError);
	const shown = errorCopy(err, t, 'test');
	assert.equal(shown, t('settingsIntegrations.stravaNotConfigured'));
	assert.ok(!shown.includes('strava_not_configured'));
});

test('an unworded code is rethrown bare, so errorCopy classifies it and never shows it', async () => {
	const limited = await stravaRefusal(httpError(429, JSON.stringify({ error: 'rate_limit_exceeded' })));
	assert.equal(errorCopy(limited, t, 'test'), t('errorCopy.tooManyRequests'));
	const unworded = await stravaRefusal(httpError(400, JSON.stringify({ error: 'strava_not_connected' })));
	const shown = errorCopy(unworded, t, 'test');
	assert.ok(!shown.includes('strava_not_connected'), shown);
	assert.ok(!/non-2xx|Edge Function/.test(shown), shown);
});

test('a grant Strava refuses tells the runner to connect again, not that something went wrong', async () => {
	// What `sync` answers when Strava rejects the stored refresh token.
	const revoked = await stravaRefusal(
		httpError(401, JSON.stringify({ error: 'refresh_failed', reconnect_required: true })),
	);
	assert.ok(revoked instanceof AppError);
	assert.equal(revoked.key, 'settingsIntegrations.stravaErrReconnect');
	const shown = errorCopy(revoked, t, 'test');
	assert.equal(shown, t('settingsIntegrations.stravaErrReconnect'));
	assert.ok(!shown.includes('refresh_failed'), shown);
});

test('a sync during a Strava outage says to try later, and never to connect again', async () => {
	// What `sync` answers when the token could not be renewed for now.
	const outage = await stravaRefusal(httpError(503, JSON.stringify({ error: 'strava_unavailable' })));
	assert.ok(outage instanceof AppError);
	assert.equal(outage.key, 'settingsIntegrations.stravaErrUnavailable');
	assert.notEqual(outage.key, 'settingsIntegrations.stravaErrReconnect');
	assert.equal(outage.message, 'strava_unavailable');
	const shown = errorCopy(outage, t, 'test');
	assert.equal(shown, t('settingsIntegrations.stravaErrUnavailable'));
	assert.notEqual(shown, 'settingsIntegrations.stravaErrUnavailable');
	assert.notEqual(shown, t('errorCopy.generic'));
	assert.ok(!shown.includes('strava_unavailable'), shown);
	assert.ok(!/disconnect/i.test(shown), shown);
});

test('the outage wording is the web half only: the paired classifier still reads the code as generic', () => {
	assert.equal(stravaConnectError(STRAVA_UNAVAILABLE_CODE), 'generic');
	assert.ok(!(Object.values(STRAVA_CONNECT_ERROR_KEYS) as string[]).includes(STRAVA_UNAVAILABLE_KEY));
});

test('every locale words the outage without telling the runner to disconnect', () => {
	const reconnect = 'settingsIntegrations.stravaErrReconnect';
	for (const [name, catalogue] of Object.entries(LOCALES)) {
		const line = (catalogue as Record<string, string>)[STRAVA_UNAVAILABLE_KEY];
		assert.ok(line, `${name} has no outage line`);
		assert.notEqual(line, (catalogue as Record<string, string>)[reconnect], name);
	}
});

test('with no readable envelope the transport error goes through as it came', async () => {
	const unreadable = httpError(500, 'not json at all');
	assert.equal(await stravaRefusal(unreadable), unreadable);
	const dropped = Object.assign(new Error('Failed to send a request to the Edge Function'), {
		name: 'FunctionsFetchError',
	});
	const err = await stravaRefusal(dropped);
	assert.equal(err, dropped);
	assert.equal(errorCopy(err, t, 'test'), t('errorCopy.offline'));
});
