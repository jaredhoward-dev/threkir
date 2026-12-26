// Run with `npx tsx --test src/lib/integrations/strava_disconnect.test.ts`.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { AppError } from '../core/app_error';
import { errorCopy } from '../i18n/error_copy';
import { SUPPORTED_LOCALES } from '../i18n/locale';
import { en } from '../i18n/locales/en';
import {
	STRAVA_APPS_URL,
	isStravaDisconnectUnfinished,
	stravaDisconnectOutcome,
	stravaDisconnectRefusal,
	stravaEndToTell,
} from './strava_disconnect';

const t = (key: string) => (en as Record<string, string>)[key] ?? key;

function httpError(status: number, code: string): Error & { context: Response } {
	return Object.assign(new Error('Edge Function returned a non-2xx status code'), {
		name: 'FunctionsHttpError',
		context: new Response(JSON.stringify({ error: code }), { status }),
	});
}

test('only a confirmed or needless revoke is a plain disconnect', () => {
	for (const strava_deauth of ['ok', 'skipped']) {
		assert.equal(stravaDisconnectOutcome({ ok: true, strava_deauth }), 'done');
	}
	assert.equal(stravaDisconnectOutcome({ ok: true, strava_deauth: 'failed' }), 'grant_may_remain');
});

test('an answer that does not say is not read as confirmed', () => {
	for (const data of [null, '', [], {}, { ok: true }, { strava_deauth: true }, { strava_deauth: 'OK' }]) {
		assert.equal(stravaDisconnectOutcome(data), 'grant_may_remain', JSON.stringify(data));
	}
});

test('an end is told unless the runner made it, or has closed its notice', () => {
	const at = '2026-12-20T10:00:00.123456+00:00';
	for (const disconnected_reason of ['athlete_deauthorized', 'invalid_grant', 'unauthorized']) {
		assert.deepEqual(stravaEndToTell({ disconnected_at: at, disconnected_reason, end_dismissed_for: null }), { at, heldElsewhere: false });
	}
	assert.deepEqual(stravaEndToTell({ disconnected_at: at, disconnected_reason: 'duplicate_athlete' }), { at, heldElsewhere: true });
	for (const disconnected_reason of ['user_initiated', null]) {
		assert.equal(stravaEndToTell({ disconnected_at: at, disconnected_reason }), null, String(disconnected_reason));
	}
	const ended = { disconnected_at: at, disconnected_reason: 'invalid_grant' };
	assert.equal(stravaEndToTell({ ...ended, end_dismissed_for: at }), null);
	assert.deepEqual(stravaEndToTell({ ...ended, end_dismissed_for: '2026-11-01T00:00:00+00:00' }), { at, heldElsewhere: false }, 'a later end is told again');
	assert.equal(stravaEndToTell({ ...ended, disconnected_at: null }), null, 'a live link has not ended');
	assert.equal(stravaEndToTell(null), null);
});

test('only the two teardown codes leave the link in place', () => {
	assert.equal(isStravaDisconnectUnfinished('vault_cleanup_failed'), true);
	assert.equal(isStravaDisconnectUnfinished('stamp_failed'), true);
	for (const code of [null, '', 'unauthorized', 'rate_limit_exceeded']) {
		assert.equal(isStravaDisconnectUnfinished(code), false, String(code));
	}
});

test('an unfinished disconnect says Strava is still connected, never its code', async () => {
	for (const code of ['vault_cleanup_failed', 'stamp_failed']) {
		const err = await stravaDisconnectRefusal(httpError(500, code));
		assert.ok(err instanceof AppError);
		assert.equal(err.message, code);
		const shown = errorCopy(err, t, 'test');
		assert.match(shown, /still connected/);
		assert.ok(!shown.includes(code), shown);
	}
});

test('every other disconnect refusal is worded as any strava-import refusal', async () => {
	const err = await stravaDisconnectRefusal(httpError(503, 'strava_not_configured'));
	assert.ok(err instanceof AppError);
	assert.equal(err.key, 'settingsIntegrations.stravaErrNotConfigured');
	const limited = await stravaDisconnectRefusal(httpError(429, 'rate_limit_exceeded'));
	assert.equal(errorCopy(limited, t, 'test'), t('errorCopy.tooManyRequests'));
});

test('the codes and outcomes are the ones the function answers', () => {
	const shared = readFileSync(
		resolve('../backend/supabase/functions/_shared/strava_disconnect.ts'),
		'utf-8',
	);
	assert.match(shared, /StravaDisconnectResult = 'ok' \| 'stamp_failed'/);
	assert.match(shared, /StravaDeauthOutcome = 'ok' \| 'skipped' \| 'failed'/);
});

test('every locale gives the address the button opens', () => {
	const address = STRAVA_APPS_URL.replace('https://www.', '');
	for (const name of SUPPORTED_LOCALES) {
		const source = readFileSync(resolve(`src/lib/i18n/locales/${name}.ts`), 'utf-8');
		const line = source.split('\n').find((l) => l.includes('"settingsIntegrations.stravaGrantBody"'));
		assert.ok(line?.includes(address), name);
	}
});
