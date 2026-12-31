// Source-level pins for the wiring of the settings ping (decisions § 3559):
// the modules it joins reach the database, so their callers are read here.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const read = (file: string) => readFileSync(resolve(file), 'utf8');

function fnBody(source: string, name: string): string {
	const start = source.search(new RegExp(`export (async )?function ${name}\\(`));
	assert.notEqual(start, -1, `${name} missing`);
	const next = source.indexOf('\nexport ', start + 1);
	return next === -1 ? source.slice(start) : source.slice(start, next);
}

test('every saved setting is announced, after the save', () => {
	const settings = read('src/lib/settings/settings.ts');
	for (const name of ['updateUniversal', 'updateDevice']) {
		const body = fnBody(settings, name);
		const saved = body.search(/await inOrder\(userId, async \(\) => \{[\s\S]*?await pushOrQueue\(/);
		const told = body.indexOf('settingsPing.announce();');
		assert.ok(saved !== -1 && told > saved, `${name} announces once the change is sent or queued`);
	}
	assert.equal(
		settings.split('settingsPing.announce()').length - 1,
		2,
		'a drain inside loadSettings does not announce: the tab it tells would announce back',
	);
});

test('Waiting for you announces a setting approved or undone, whether or not its own read worked', () => {
	const page = read('src/routes/settings/account/waiting/+page.svelte');
	assert.match(
		page,
		/if \(settingsChanged\) \{\s*await showChangedSettings\(\)\.catch\([^\n]+\n\s*settingsPing\.announce\(\);\s*\}/,
	);
});

test('a tab told by another reads its own account and never applies another runner\'s unit', () => {
	const follow = read('src/lib/settings/settings_follow.ts');
	assert.match(follow, /settingsPing\.watch\(\(\) => reads\.changed\(\)\)/);
	assert.match(follow, /read: \(\) => showChangedSettings\(\{ savedCopy: true \}\)/);
	assert.match(follow, /stop\(\);\s*reads\.dispose\(\);/);
	const refresh = fnBody(read('src/lib/settings/change_requests_api.ts'), 'showChangedSettings');
	assert.match(refresh, /const uid = auth\.user\?\.id;\s*if \(!uid\) return null;/, 'a signed-out tab reads nothing');
	assert.match(refresh, /if \(auth\.user\?\.id !== uid\) return null;/, 'an account that left while the read was out is not shown it');
	assert.match(refresh, /putAppWide: \(\) => \{\s*if \(auth\.user\?\.id !== uid\) return;/, 'nor one that left before the read was put on screen');
	assert.match(refresh, /profile\.data\?\.id === uid/, 'a profile answered for another session is not this runner\'s');
	assert.match(refresh, /settings\.fromCache && \(!from\.savedCopy \|\| settings\.universalUnknown\)/);
});

test('the root layout follows other tabs only while signed in, and stops at sign-out', () => {
	const layout = read('src/routes/+layout.svelte');
	const at = layout.indexOf("('#lib/settings/settings_follow.ts')");
	assert.notEqual(at, -1);
	const effect = layout.slice(layout.lastIndexOf('$effect(', at), layout.indexOf('\n\t});', at));
	assert.match(effect, /const uid = auth\.user\?\.id;\s*if \(!browser \|\| !uid\) return;/);
	assert.match(effect, /if \(!ended\) stop = followSettingsChanges\(\);/);
	assert.match(effect, /ended = true;\s*stop\?\.\(\);/);
	assert.doesNotMatch(
		layout,
		/^\s*import [^\n]*settings_follow/m,
		'imported on demand: a static import puts the settings and database modules in the first bundle',
	);
});
