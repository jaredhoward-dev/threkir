import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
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

test('the Devices page prints no stored key', () => {
	const page = readFileSync(
		new URL('../../routes/settings/devices/+page.svelte', import.meta.url),
		'utf-8',
	);
	const markup = page.slice(page.indexOf('</script>'));
	assert.ok(markup.includes('class="override-key"'));
	assert.doesNotMatch(markup, /<code>|user_device_settings|[>\s]\{(?:k|k\.key|addKey)\}/);
});
