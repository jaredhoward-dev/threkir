import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import type { LoadedSettings } from './settings_overlay';
import { PrefsSaveQueue } from './prefs_save_queue';
import {
	SettingsRefreshGate,
	onSettingsReadAgain,
	tellSettingsReadAgain,
	typingIn,
} from './settings_refresh';

const bag = (unit: string): LoadedSettings => ({ universal: { preferred_unit: unit }, device: {} });

function gate(editing: { now: boolean }) {
	const applied: (LoadedSettings | null)[] = [];
	const g = new SettingsRefreshGate({ editing: () => editing.now, apply: (s) => applied.push(s) });
	return { g, applied };
}

test('a page with nothing unsaved takes the change at once, with the settings just read', () => {
	const { g, applied } = gate({ now: false });
	const mi = bag('mi');
	g.changed(mi);
	assert.deepEqual(applied, [mi]);
	assert.equal(g.owed, false);
	g.editEnded();
	assert.equal(applied.length, 1, 'nothing is owed, so an edit ending reads nothing');
});

test('a page being edited keeps its controls, and reads again once the edit ends', () => {
	const editing = { now: true };
	const { g, applied } = gate(editing);
	g.changed(bag('mi'));
	g.changed(bag('km'));
	assert.deepEqual(applied, [], 'no control is written while the person is editing');
	assert.equal(g.owed, true);

	g.editEnded();
	assert.deepEqual(applied, [], 'still editing: a field left while a save is out changes nothing');

	editing.now = false;
	g.editEnded();
	assert.deepEqual(applied, [null], 'one new read, not the settings heard before the edit was saved');
	g.editEnded();
	assert.equal(applied.length, 1, 'read once');
});

test('a change taken at once clears what an earlier edit left owed', () => {
	const editing = { now: true };
	const { g, applied } = gate(editing);
	g.changed(bag('mi'));
	editing.now = false;
	const km = bag('km');
	g.changed(km);
	g.editEnded();
	assert.deepEqual(applied, [km]);
});

test('typing is a text field, a text area or editable text, not a switch or a button', () => {
	for (const type of ['text', 'number', 'date', 'email', 'search', undefined]) {
		assert.equal(typingIn({ tagName: 'INPUT', type }), true, String(type));
	}
	assert.equal(typingIn({ tagName: 'textarea' }), true);
	assert.equal(typingIn({ tagName: 'DIV', isContentEditable: true }), true);
	for (const type of ['checkbox', 'radio', 'range', 'button', 'submit']) {
		assert.equal(typingIn({ tagName: 'INPUT', type }), false, type);
	}
	for (const tagName of ['SELECT', 'BUTTON', 'BODY', 'A']) assert.equal(typingIn({ tagName }), false, tagName);
	assert.equal(typingIn(null), false);
});

test('every open page is told, a page that throws does not stop the rest, and a page that left is not told', () => {
	const heard: string[] = [];
	const stopA = onSettingsReadAgain(() => {
		heard.push('a');
		throw new Error('page failed');
	});
	const stopB = onSettingsReadAgain(() => heard.push('b'));
	const warn = console.warn;
	console.warn = () => {};
	try {
		tellSettingsReadAgain(bag('mi'));
		stopA();
		tellSettingsReadAgain(bag('km'));
	} finally {
		console.warn = warn;
		stopB();
	}
	assert.deepEqual(heard, ['a', 'b', 'b']);
});

test('the save queue says it holds a change until the write is done, and after a failed write', async () => {
	let release = () => {};
	let fail = false;
	const queue = new PrefsSaveQueue({
		write: () =>
			new Promise<void>((ok, no) => {
				release = () => (fail ? no(new Error('offline')) : ok());
			}),
		onStatus: () => {},
		onError: () => {},
		setTimer: () => 0,
		clearTimer: () => {},
	});
	assert.equal(queue.unsaved, false);
	queue.enqueue({ week_start_day: 'sunday' });
	assert.equal(queue.unsaved, true, 'waiting out the debounce');
	const sent = queue.flush();
	assert.equal(queue.unsaved, true, 'being sent');
	release();
	await sent;
	assert.equal(queue.unsaved, false);

	fail = true;
	queue.enqueue({ week_start_day: 'monday' });
	const refused = queue.flush();
	release();
	await refused;
	assert.equal(queue.unsaved, true, 'a failed write is kept for the next save, so the control still holds it');
});

const read = (file: string) => readFileSync(resolve(file), 'utf8');

test('the read the settings ping causes is the one handed to the open page: no second listener', () => {
	const api = read('src/lib/settings/change_requests_api.ts');
	const start = api.indexOf('export async function showChangedSettings(');
	const body = api.slice(start);
	const shell = body.indexOf('applyShellSettings(settings, auth.user?.preferred_unit);');
	const told = body.indexOf('tellSettingsReadAgain(settings);');
	assert.ok(shell !== -1 && told > shell, 'the page is told after the app-wide signals are written');
	for (const file of ['src/lib/settings/prefs_page.svelte.ts', 'src/lib/settings/settings_refresh.ts']) {
		assert.doesNotMatch(read(file), /BroadcastChannel|settingsPing|addEventListener\('storage'/, file);
	}
});

test('a settings page follows through the gate, counts a queued save and a typed-in field as editing, and stops when it leaves', () => {
	const page = read('src/lib/settings/prefs_page.svelte.ts');
	assert.match(
		page,
		/editing: \(\) =>\s*state\.status === 'saving' \|\|\s*queue\.unsaved \|\|\s*typingIn\(document\.activeElement\) \|\|\s*opts\.editing\?\.\(\) === true,/,
	);
	assert.match(page, /const stopFollowing = onSettingsReadAgain\(\(settings\) => \{\s*if \(state\.phase === 'ready'\) gate\.changed\(settings\);/);
	assert.match(page, /onDestroy\(\(\) => \{\s*stopFollowing\(\);/);
	assert.doesNotMatch(
		page.slice(page.indexOf('async function follow(')),
		/state\.phase = 'loading'/,
		'the form stays on screen: a skeleton would drop focus and scroll',
	);
	const body = read('src/routes/settings/body/+page.svelte');
	assert.match(body, /editing: \(\) => demographicsDirty/, 'the measurements form saves on a button, so its own dirty state counts');
});
