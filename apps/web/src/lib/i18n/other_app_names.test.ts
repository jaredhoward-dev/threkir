// How the other-company-names check works, on made-up catalogues and files.
// The tree itself is checked in other_app_names_guard.test.ts.
// Invocation: npx tsx --test src/lib/i18n/other_app_names.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	brandsIn,
	checkCatalogues,
	checkSources,
	readerText,
	sourceBrands,
	type AllowedKey,
} from './other_app_names';

const problems = (cats: Record<string, Record<string, string>>, allowed: AllowedKey[]) =>
	checkCatalogues(cats, allowed).map((f) => `${f.problem}:${f.where}:${f.brands.join('+')}`);

test('a name in a key that is not allowed fails, naming key, locales and brand', () => {
	const found = checkCatalogues(
		{ en: { 'home.empty': 'Import from Strava' }, de: { 'home.empty': 'Aus Strava importieren' } },
		[],
	);
	assert.deepEqual(found, [
		{ where: 'home.empty', locales: ['en', 'de'], brands: ['Strava'], problem: 'not_allowed' },
	]);
});

test('a name only a translation carries still fails', () => {
	assert.deepEqual(
		problems({ en: { 'a.b': 'Import from another app' }, ja: { 'a.b': 'Stravaから取り込む' } }, []),
		['not_allowed:a.b:Strava'],
	);
});

test('an allowed key passes, by exact key and by prefix', () => {
	const cats = { en: { 'connect.strava.title': 'Connect Strava', 'import.garmin': 'Garmin export' } };
	assert.deepEqual(
		problems(cats, [
			{ key: 'connect.strava.*', reason: 'connect' },
			{ key: 'import.garmin', reason: 'import' },
		]),
		[],
	);
});

test('an allowed place that matches no key is stale', () => {
	assert.deepEqual(problems({ en: { 'a.b': 'Hello' } }, [{ key: 'gone.*', reason: 'import' }]), [
		'stale:gone.*:',
	]);
});

test('an allowed place whose keys name nobody any more is stale', () => {
	assert.deepEqual(
		problems({ en: { 'a.b': 'Import from another app' } }, [{ key: 'a.b', reason: 'import' }]),
		['stale:a.b:'],
	);
});

test('HealthKit fails even where a name is allowed', () => {
	assert.deepEqual(
		problems({ en: { 'perm.health': 'Reads workouts from HealthKit' } }, [
			{ key: 'perm.health', reason: 'device_health_app' },
		]),
		['healthkit:perm.health:HealthKit'],
	);
});

test('device_health_app allows the phone health apps and nothing else', () => {
	const allowed: AllowedKey[] = [{ key: 'perm.*', reason: 'device_health_app' }];
	assert.deepEqual(
		problems({ en: { 'perm.a': 'Allow access to Apple Health or Health Connect' } }, allowed),
		[],
	);
	assert.deepEqual(problems({ en: { 'perm.a': 'Apple Health, like Strava' } }, allowed), [
		'wrong_reason:perm.a:Strava',
	]);
});

test('names are found in any case, attached to other scripts, and in local forms', () => {
	assert.deepEqual(brandsIn('STRAVAから取り込む'), ['Strava']);
	assert.deepEqual(brandsIn('ガーミンのエクスポート'), ['Garmin']);
	assert.deepEqual(brandsIn('Google マップで開く'), ['Google Maps']);
	assert.deepEqual(brandsIn('Saúde da Apple'), ['Apple Health']);
	assert.deepEqual(brandsIn('Santé Connect'), ['Health Connect']);
	assert.deepEqual(brandsIn('Apple HealthKit'), ['HealthKit']);
});

test('ordinary words that contain or equal a name are not mentions', () => {
	assert.deepEqual(brandsIn('Polarised training, 80/20'), []);
	assert.deepEqual(brandsIn('una chaqueta polar'), []);
	assert.deepEqual(brandsIn('parkrun results'), []);
	assert.deepEqual(brandsIn('Apple Watch and Wear OS'), []);
});

test('source text: literals and markup count; comments, imports, URLs and keys do not', () => {
	const svelte = [
		'<script lang="ts">',
		"  import StravaIcon from '$lib/icons/Strava.svelte';",
		'  // Strava sends a webhook here',
		"  const url = 'https://www.strava.com/athlete';",
		"  const label = m('settingsIntegrations.connectStrava');",
		"  const source = 'strava';",
		'</script>',
		'<!-- Garmin has no API -->',
		'<p>Works with Komoot</p>',
		'<img alt="Garmin logo" />',
	].join('\n');
	assert.deepEqual(sourceBrands(svelte, true).sort(), ['Garmin', 'Komoot']);
	assert.ok(!readerText(svelte, true).some((t) => /strava/i.test(t) && t !== 'strava'));
});

test('source files: not allowed, allowed by path or folder wildcard, stale, HealthKit', () => {
	const files = {
		'src/routes/a/+page.svelte': '<p>Import from Strava</p>',
		'src/lib/help/translations/de/guide.ts': "export const t = 'Aus Strava importieren';",
		'src/lib/b.ts': "export const label = 'HealthKit';",
	};
	const found = checkSources(files, [
		{ file: 'src/lib/help/translations/*/guide.ts', reason: 'import' },
		{ file: 'src/routes/gone/+page.svelte', reason: 'connect' },
	]).map((f) => `${f.problem}:${f.where}`);
	assert.deepEqual(found.sort(), [
		'healthkit:src/lib/b.ts',
		'not_allowed:src/routes/a/+page.svelte',
		'stale:src/routes/gone/+page.svelte',
	]);
});
