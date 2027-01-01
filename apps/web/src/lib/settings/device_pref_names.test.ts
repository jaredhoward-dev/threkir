import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { en } from '../i18n/locales/en';
import { DEVICE_PREF_NAMES, isDevicePref } from './device_pref_names';

/// In the bag, and no setting of the runner's.
const NOT_A_SETTING = ['push_subscription', 'safety_nudge_dismissed_at'];

test('every setting the registry scopes to a device has a name', () => {
	const registry = readFileSync(
		new URL('../../../../../docs/backend/settings.md', import.meta.url),
		'utf-8',
	);
	const scoped = registry.split('\n').flatMap((line) => {
		const cells = line.split(/(?<!\\)\|/).map((c) => c.trim());
		return ['D', 'UD'].includes(cells[3]) ? [cells[1].replaceAll('`', '')] : [];
	});
	assert.ok(scoped.length > 10, `read only ${scoped.length} rows`);
	assert.deepEqual([...Object.keys(DEVICE_PREF_NAMES), ...NOT_A_SETTING].sort(), scoped.sort());
	for (const key of Object.values(DEVICE_PREF_NAMES)) assert.ok(key in en, key);
});

test('what has no name is not a setting to list', () => {
	for (const key of [...NOT_A_SETTING, 'not_in_this_build', 'constructor']) {
		assert.equal(isDevicePref(key), false, key);
	}
});

test('the Devices screens say setting, never key, in every language', () => {
	const key = /\bkeys?\b|schlüssel|\bclaves?\b|(?<!\p{L})clés?(?!\p{L})|\bchaves?\b|キー/iu;
	const offenders: string[] = [];
	let read = 0;
	for (const [dir, file, line] of [
		['../i18n/locales/', /\.ts$/, /^\t"(settingsDevices\.\w+)": "(.*)",$/gm],
		['../../../../mobile_android/lib/l10n/', /\.arb$/, /^ {2}"(devices\w+|settingsDevices\w+)": "(.*)",?$/gm],
	] as const) {
		for (const name of readdirSync(new URL(dir, import.meta.url)).filter((f) => file.test(f))) {
			const source = readFileSync(new URL(dir + name, import.meta.url), 'utf-8');
			for (const [, id, text] of source.matchAll(line)) {
				read += 1;
				if (key.test(text)) offenders.push(`${name} ${id}: ${text}`);
			}
		}
	}
	assert.ok(read > 14 * 20, `read only ${read} strings`);
	assert.deepEqual(offenders, []);
});

test('the Devices page prints no stored key', () => {
	const page = readFileSync(
		new URL('../../routes/settings/devices/+page.svelte', import.meta.url),
		'utf-8',
	);
	const markup = page.slice(page.indexOf('</script>'));
	assert.ok(markup.includes('class="override-key"'));
	assert.doesNotMatch(markup, /<code>|user_device_settings|[>\s]\{(?:k|k\.key|addKey)\}/);
});
