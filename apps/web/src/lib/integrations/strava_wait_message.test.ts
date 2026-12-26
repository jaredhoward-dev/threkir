import { test } from 'node:test';
import assert from 'node:assert/strict';

import { CATALOGUE_LOADERS } from '../i18n/catalogues';
import { interpolate } from '../i18n/interpolate';
import { SUPPORTED_LOCALES, type Locale } from '../i18n/locale';
import type { Translate } from '../i18n/rate_limit_message';
import { stravaClubLinkErrorText, stravaClubsLoadErrorText, stravaWaitText } from './strava_wait_message';

async function translator(locale: Locale): Promise<Translate> {
	const catalogue = await CATALOGUE_LOADERS[locale]();
	return (key, params) => interpolate(catalogue[key], params, locale);
}

const throttled = (retryAfterS: number | null) => ({ reason: 'rate_limited', retryAfterS }) as const;

test('the throttle sentence names the wait Strava gave, in minutes or hours', async () => {
	const m = await translator('en');
	const text = (s: number | null) => stravaClubLinkErrorText(m, throttled(s));
	assert.equal(text(450), 'Strava is limiting requests right now. Try again in about 8 minutes.');
	assert.equal(text(20), 'Strava is limiting requests right now. Try again in about 1 minute.');
	assert.equal(text(23_820), 'Strava is limiting requests right now. Try again in about 7 hours.');
});

test('with no wait known no locale states a figure', async () => {
	for (const locale of SUPPORTED_LOCALES) {
		const m = await translator(locale);
		const wait = stravaWaitText(m, null);
		for (const line of [
			stravaClubLinkErrorText(m, throttled(null)),
			m('settingsIntegrations.stravaSyncPartialRateLimited', { imported: 0, skipped: 0, wait }),
			m('settingsIntegrations.stravaConnectedPartialRateLimited', { imported: 0, skipped: 0, wait }),
		]) {
			assert.ok(line.includes(wait), `${locale}: ${line}`);
			assert.doesNotMatch(line, /[1-9]|[{}]/, `${locale}: ${line}`);
		}
	}
});

test('every locale carries the figure into all three throttle sentences', async () => {
	for (const locale of SUPPORTED_LOCALES) {
		const m = await translator(locale);
		assert.notEqual(stravaWaitText(m, 7 * 60), stravaWaitText(m, 7 * 3600), locale);
		for (const s of [7 * 60, 7 * 3600]) {
			const wait = stravaWaitText(m, s);
			assert.match(wait, /7/, locale);
			for (const line of [
				stravaClubLinkErrorText(m, throttled(s)),
				m('settingsIntegrations.stravaSyncPartialRateLimited', { imported: 0, skipped: 0, wait }),
				m('settingsIntegrations.stravaConnectedPartialRateLimited', { imported: 0, skipped: 0, wait }),
			]) assert.ok(line.includes(wait), `${locale}: ${line}`);
		}
	}
});

test('our own limit names the wait and never Strava, in every locale', async () => {
	const ours = (retryAfterS: number | null) => ({ reason: 'too_many_requests', retryAfterS }) as const;
	const en = await translator('en');
	assert.equal(stravaClubsLoadErrorText(en, ours(450)), 'Too many tries in a short time. Try again in about 8 minutes.');
	for (const locale of SUPPORTED_LOCALES) {
		const m = await translator(locale);
		for (const s of [450, null]) {
			const line = stravaClubsLoadErrorText(m, ours(s));
			assert.ok(line.includes(stravaWaitText(m, s)), `${locale}: ${line}`);
			assert.doesNotMatch(line, /strava|[{}]/i, `${locale}: ${line}`);
		}
	}
});

test('a refusal that is not a throttle reads as it always did', async () => {
	const m = await translator('en');
	assert.equal(
		stravaClubLinkErrorText(m, { reason: 'generic', retryAfterS: null }),
		m('stravaClubs.errGeneric'),
	);
});

test('a clubs list that did not load says why when the function named it', async () => {
	const m = await translator('en');
	assert.equal(
		stravaClubsLoadErrorText(m, throttled(450)),
		'Strava is limiting requests right now. Try again in about 8 minutes.',
	);
	assert.equal(
		stravaClubsLoadErrorText(m, { reason: 'not_configured', retryAfterS: null }),
		m('settingsIntegrations.stravaErrNotConfigured'),
	);
	for (const failure of [null, { reason: 'generic', retryAfterS: null } as const]) {
		assert.equal(stravaClubsLoadErrorText(m, failure), m('stravaClubs.loadError'));
	}
});
