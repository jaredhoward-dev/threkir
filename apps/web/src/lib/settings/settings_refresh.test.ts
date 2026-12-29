import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import type { LoadedSettings } from './settings_overlay';
import { PrefsSaveQueue } from './prefs_save_queue';
import { withoutZone } from './zone_removal';
import {
	SettingsRefreshGate,
	onSettingsReadAgain,
	settingsMoment,
	settingsSaved,
	takeSettingsRead,
	tellSettingsReadAgain,
	type SettingsRead,
	typingIn,
} from './settings_refresh';

const bag = (unit: string): LoadedSettings => ({ universal: { preferred_unit: unit }, device: {} });

const settled = () => new Promise<void>((done) => setImmediate(done));

/// A page whose read is answered by hand: `answer()` lets the oldest read
/// that is still out return, the way the server calls inside a page's load do.
function page(editing: { now: boolean }) {
	const asked: (LoadedSettings | null)[] = [];
	const put: (LoadedSettings | null)[] = [];
	const out: (() => void)[] = [];
	const g = new SettingsRefreshGate({
		editing: () => editing.now,
		read: (settings) => {
			asked.push(settings);
			return new Promise((answer) => out.push(() => answer(() => put.push(settings))));
		},
	});
	const answer = async () => {
		out.shift()?.();
		await settled();
	};
	return { g, asked, put, answer };
}

test('a page with nothing unsaved takes the change at once, with the settings just read', async () => {
	const { g, asked, put, answer } = page({ now: false });
	const mi = bag('mi');
	g.changed(mi, settingsMoment());
	assert.deepEqual(asked, [mi]);
	await answer();
	assert.deepEqual(put, [mi]);
	assert.equal(g.owed, false);
	g.editEnded();
	assert.equal(asked.length, 1, 'nothing is owed, so an edit ending reads nothing');
});

test('a page being edited keeps its controls, and reads again once the edit ends', async () => {
	const editing = { now: true };
	const { g, asked, put, answer } = page(editing);
	g.changed(bag('mi'), settingsMoment());
	g.changed(bag('km'), settingsMoment());
	assert.deepEqual(asked, [], 'nothing is read while the person is editing');
	assert.equal(g.owed, true);

	g.editEnded();
	assert.deepEqual(asked, [], 'still editing: a field left while a save is out changes nothing');

	editing.now = false;
	g.editEnded();
	assert.deepEqual(asked, [null], 'one new read, not the settings heard before the edit was saved');
	await answer();
	assert.deepEqual(put, [null]);
	g.editEnded();
	assert.equal(asked.length, 1, 'read once');
});

test('a change taken at once clears what an earlier edit left owed', async () => {
	const editing = { now: true };
	const { g, asked, put, answer } = page(editing);
	g.changed(bag('mi'), settingsMoment());
	editing.now = false;
	const km = bag('km');
	g.changed(km, settingsMoment());
	assert.equal(g.owed, false);
	await answer();
	g.editEnded();
	assert.deepEqual(asked, [km]);
	assert.deepEqual(put, [km]);
});

test('an edit that begins while the read is out keeps what was typed, and the read is made again when it ends', async () => {
	const editing = { now: false };
	const { g, asked, put, answer } = page(editing);
	// What the Body page holds: a height field and whether the card is unsaved.
	const form = { height: 170 as number | null, unsaved: false };
	g.changed(bag('mi'), settingsMoment());
	form.height = 182;
	form.unsaved = true;
	editing.now = true;
	await answer();
	assert.deepEqual(put, [], 'nothing read before the edit is put on the page');
	assert.deepEqual(form, { height: 182, unsaved: true });
	assert.equal(g.owed, true);

	g.editEnded();
	assert.equal(asked.length, 1, 'still unsaved: no read yet');

	editing.now = false;
	g.editEnded();
	assert.deepEqual(asked, [bag('mi'), null], 'read again once the edit ends, not the earlier answer reused');
	await answer();
	assert.deepEqual(put, [null]);
	assert.equal(g.owed, false);
});

test('a write that began and finished while the read was out is not overwritten by that read', async () => {
	const editing = { now: false };
	const { g, asked, put, answer } = page(editing);
	g.changed(bag('mi'), settingsMoment());
	// A privacy switch written straight to its column: begun, then done.
	editing.now = true;
	g.editEnded();
	editing.now = false;
	g.editEnded();
	await answer();
	assert.deepEqual(put, [], 'the read may hold the value from before the write');
	assert.deepEqual(asked, [bag('mi'), null], 'so a new read is made');
	await answer();
	assert.deepEqual(put, [null]);
});

test('settings read before this page saved and heard after it are dropped, and the page reads again', async () => {
	const { g, asked, put, answer } = page({ now: false });
	// Another tab's ping set this tab reading; the read is out.
	const readStarted = settingsMoment();
	const before = bag('km');
	// This page saves meanwhile, and the save is answered.
	g.editEnded();
	// The read is back, holding the value from before the save.
	g.changed(before, readStarted);
	assert.deepEqual(asked, [null], 'what was heard is not used: a new read is sent');
	await answer();
	assert.deepEqual(put, [null]);
	assert.equal(g.owed, false);
});

test('settings read after this page saved are taken at once', async () => {
	const { g, asked, put, answer } = page({ now: false });
	g.editEnded();
	const after = bag('mi');
	g.changed(after, settingsMoment());
	assert.deepEqual(asked, [after]);
	await answer();
	assert.deepEqual(put, [after]);
});

test('settings read before a save and heard while the next edit is open wait for that edit', async () => {
	const editing = { now: false };
	const { g, asked, put, answer } = page(editing);
	const readStarted = settingsMoment();
	g.editEnded();
	editing.now = true;
	g.changed(bag('km'), readStarted);
	assert.deepEqual(asked, []);
	assert.equal(g.owed, true);
	editing.now = false;
	g.editEnded();
	assert.deepEqual(asked, [null]);
	await answer();
	assert.deepEqual(put, [null]);
});

test('a save answered while the new read is out drops that read too', async () => {
	const { g, asked, put, answer } = page({ now: false });
	const readStarted = settingsMoment();
	g.editEnded();
	g.changed(bag('km'), readStarted);
	g.editEnded();
	await answer();
	assert.deepEqual(put, [], 'sent before the second save was answered');
	assert.deepEqual(asked, [null, null]);
	await answer();
	assert.deepEqual(put, [null]);
});

test('a privacy write still in flight when the read returns keeps its switch', async () => {
	const editing = { now: false };
	const { g, asked, put, answer } = page(editing);
	g.changed(bag('mi'), settingsMoment());
	editing.now = true;
	await answer();
	assert.deepEqual(put, []);
	editing.now = false;
	g.editEnded();
	await answer();
	assert.deepEqual(asked, [bag('mi'), null]);
	assert.deepEqual(put, [null]);
});

test('of two reads out at once only the newer is put on the page, and a failed read changes nothing', async () => {
	const { g, put, answer } = page({ now: false });
	const km = bag('km');
	g.changed(bag('mi'), settingsMoment());
	g.changed(km, settingsMoment());
	await answer();
	assert.deepEqual(put, []);
	await answer();
	assert.deepEqual(put, [km]);

	const warn = console.warn;
	console.warn = () => {};
	try {
		const failing = new SettingsRefreshGate({ editing: () => false, read: () => Promise.reject(new Error('offline')) });
		failing.changed(km, settingsMoment());
		await settled();
		assert.equal(failing.owed, false);
		const left = new SettingsRefreshGate({ editing: () => false, read: () => Promise.resolve(null) });
		left.changed(km, settingsMoment());
		await settled();
	} finally {
		console.warn = warn;
	}
});

test('the zone confirmed for removal is the one removed, whatever a later read did to the list', () => {
	const home = { lat: 37.1, lng: -80.4, radius_m: 300 };
	const work = { lat: 37.2, lng: -80.5, radius_m: 200 };
	const gym = { lat: 37.3, lng: -80.6, radius_m: 100 };
	assert.deepEqual(withoutZone([home, work, gym], work), [home, gym]);
	assert.deepEqual(withoutZone([gym, work, home], work), [gym, home], 'reordered: still that zone, not the one now second');
	assert.deepEqual(withoutZone([work, gym], { ...work }), [gym], 'matched by its own values, not by object or position');
	assert.equal(withoutZone([home, gym], work), null, 'dropped elsewhere: nothing else is removed in its place');
	assert.deepEqual(withoutZone([work, work], work), [work], 'one of two identical zones');
	assert.equal(withoutZone([{ ...work, radius_m: 250 }], work), null, 'a zone resized elsewhere is not the one confirmed');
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
		tellSettingsReadAgain(bag('mi'), settingsMoment());
		stopA();
		tellSettingsReadAgain(bag('km'), settingsMoment());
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

/// The tab's read, answered by hand, and the app-wide values it wrote.
function tab() {
	const appWide: LoadedSettings[] = [];
	const out: ((settings: LoadedSettings | null) => void)[] = [];
	const read = () =>
		new Promise<SettingsRead | null>((answer) =>
			out.push((settings) => answer(settings && { settings, putAppWide: () => appWide.push(settings) })),
		);
	const answer = async (settings: LoadedSettings | null) => {
		out.shift()?.(settings);
		await settled();
	};
	return { appWide, read, answer, sent: () => out.length };
}

function openPage(editing: { now: boolean }) {
	const p = page(editing);
	const leave = onSettingsReadAgain(
		(settings, readStarted) => p.g.changed(settings, readStarted),
		() => p.g.editing,
	);
	return { ...p, leave };
}

test('a read sent before a save on one page and heard on the next is dropped whole, and one new read is sent', async () => {
	const t = tab();
	const a = openPage({ now: false });
	const taken = takeSettingsRead(t.read);
	// Page A saves and the save is answered; the runner moves to page B.
	a.g.editEnded();
	a.leave();
	const b = openPage({ now: false });
	try {
		await t.answer(bag('km'));
		assert.deepEqual(t.appWide, [], 'the old unit is not put on the app');
		assert.deepEqual(b.asked, [], 'and page B is not handed it');
		assert.equal(t.sent(), 1, 'one new read is out');
		const fresh = bag('mi');
		await t.answer(fresh);
		await taken;
		assert.deepEqual(t.appWide, [fresh]);
		assert.deepEqual(b.asked, [fresh]);
		await b.answer();
		assert.deepEqual(b.put, [fresh]);
		assert.equal(t.sent(), 0);
	} finally {
		b.leave();
	}
});

test('the gate of a page opened after a save on another page drops a read sent before that save', async () => {
	const a = page({ now: false });
	const readStarted = settingsMoment();
	a.g.editEnded();
	const b = page({ now: false });
	b.g.changed(bag('km'), readStarted);
	assert.deepEqual(b.asked, [null], 'what was heard is not used: page B reads again');
	await b.answer();
	assert.deepEqual(b.put, [null]);
});

test('a stale read writes no app-wide value with no settings page open, and a save from anywhere counts', async () => {
	const t = tab();
	const taken = takeSettingsRead(t.read);
	settingsSaved();
	await t.answer(bag('km'));
	assert.deepEqual(t.appWide, []);
	const fresh = bag('mi');
	await t.answer(fresh);
	await taken;
	assert.deepEqual(t.appWide, [fresh]);
});

test('a read sent after the save puts the app-wide values and the page, app-wide first', async () => {
	const t = tab();
	const p = openPage({ now: false });
	try {
		p.g.editEnded();
		const taken = takeSettingsRead(t.read);
		const after = bag('mi');
		await t.answer(after);
		await taken;
		assert.deepEqual(t.appWide, [after]);
		assert.deepEqual(p.asked, [after]);
		await p.answer();
		assert.deepEqual(p.put, [after]);
		assert.equal(t.sent(), 0, 'no second read');
	} finally {
		p.leave();
	}
});

test('a read heard while a page is edited writes nothing, app-wide or on the page, and is made again when the edit ends', async () => {
	const t = tab();
	const editing = { now: true };
	const p = openPage(editing);
	try {
		const taken = takeSettingsRead(t.read);
		await t.answer(bag('km'));
		await taken;
		assert.deepEqual(t.appWide, [], 'the save in flight is not in this read');
		assert.deepEqual(p.asked, []);
		assert.equal(t.sent(), 0, 'nothing is read while the edit is open');
		p.g.editEnded();
		assert.equal(t.sent(), 0, 'still editing');
		editing.now = false;
		p.g.editEnded();
		assert.equal(t.sent(), 1);
		const fresh = bag('mi');
		await t.answer(fresh);
		assert.deepEqual(t.appWide, [fresh]);
		assert.deepEqual(p.asked, [fresh]);
		await p.answer();
		assert.deepEqual(p.put, [fresh]);
		p.g.editEnded();
		assert.equal(t.sent(), 0, 'the owed read is made once');
	} finally {
		p.leave();
	}
});

test('a read answered after a later one was shown is dropped, and a read with nothing to show writes nothing', async () => {
	const older = tab();
	const newer = tab();
	const first = takeSettingsRead(older.read);
	const second = takeSettingsRead(newer.read);
	const mi = bag('mi');
	await newer.answer(mi);
	await older.answer(bag('km'));
	await Promise.all([first, second]);
	assert.deepEqual(newer.appWide, [mi]);
	assert.deepEqual(older.appWide, []);
	const none = tab();
	const third = takeSettingsRead(none.read);
	await none.answer(null);
	await third;
	assert.deepEqual(none.appWide, []);
});

const read = (file: string) => readFileSync(resolve(file), 'utf8');

test('the read the settings ping causes is the one handed to the open page, and writes nothing itself', () => {
	const api = read('src/lib/settings/change_requests_api.ts');
	const body = api.slice(api.indexOf('export function showChangedSettings('));
	assert.match(body, /^export function showChangedSettings\(from: \{ savedCopy\?: boolean \} = \{\}\): Promise<void> \{\s*return takeSettingsRead\(async \(\) => \{/);
	const put = body.indexOf('putAppWide: () => {');
	assert.ok(put !== -1);
	for (const write of ['auth.notePreferredUnit(', 'applyShellSettings(']) {
		assert.ok(body.indexOf(write) > put, `${write} waits for the ordering`);
	}
	assert.doesNotMatch(api, /tellSettingsReadAgain|settingsMoment/);
	const shell = read('src/lib/settings/shell_settings.ts');
	assert.match(shell, /putModalityChoices\(settings\);/, 'the sidebar follows a Gym or Nutrition switch changed elsewhere');
	const writes = read('src/lib/settings/settings.ts');
	assert.equal(writes.split('settingsSaved();\n\tsettingsPing.announce();').length, 3, 'both bag writes are ordered once answered');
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
	assert.match(
		page,
		/const stopFollowing = onSettingsReadAgain\(\s*\(settings, readStarted\) => \{\s*if \(state\.phase === 'ready'\) gate\.changed\(settings, readStarted\);\s*\},\s*\(\) => state\.phase === 'ready' && gate\.editing,\s*\);/,
	);
	assert.match(page, /onDestroy\(\(\) => \{\s*stopFollowing\(\);/);
	assert.doesNotMatch(
		page.slice(page.indexOf('async function read(')),
		/state\.phase = 'loading'/,
		'the form stays on screen: a skeleton would drop focus and scroll',
	);
	assert.match(page, /load: \(ctx: PrefsLoadContext\) => Promise<PutSettings>,/);
	const body = read('src/routes/settings/body/+page.svelte');
	assert.match(body, /editing: \(\) => demographicsDirty/, 'the measurements form saves on a button, so its own dirty state counts');
	const privacy = read('src/routes/settings/privacy/+page.svelte');
	assert.match(privacy, /\{ editing: \(\) => editingHere \}/);
	for (const work of ['profilePrivateSaving', 'readReceiptsSaving', 'messageRequestsSaving', 'nearbySavingArea', 'zonesSaving > 0', 'showZonePicker', 'zoneToRemove !== null']) {
		assert.ok(privacy.slice(privacy.indexOf('const editingHere'), privacy.indexOf('const prefs =')).includes(work), work);
	}
	assert.doesNotMatch(privacy, /removeZoneIdx|filter\(\(_, i\) => i !== idx\)/, 'a zone is removed by what it is, not where it sits');
});

test('every settings page reads first and assigns only in the function it returns', () => {
	for (const name of ['body', 'display', 'notifications', 'privacy', 'recording', 'training']) {
		const src = read(`src/routes/settings/${name}/+page.svelte`);
		const start = src.indexOf('const prefs = createPrefsPage(');
		const load = src.slice(start, src.indexOf('\n\t}', start));
		const put = load.indexOf('\n\t\treturn () => {');
		assert.ok(put !== -1, `${name}: load returns the function that assigns`);
		assert.doesNotMatch(load.slice(put), /\bawait\b/, `${name}: nothing is awaited once assigning has begun`);
		assert.doesNotMatch(load.slice(0, put), /^\t\t[A-Za-z]\w* = /m, `${name}: no control is set while reads are still out`);
		assert.doesNotMatch(
			load.slice(0, put),
			/\b(?:hydrate|set|apply|reset|note)[A-Z]\w*\(/,
			`${name}: no store a control reads is written while reads are still out`,
		);
	}
});

test('the Gym and Nutrition switches are set with the other controls, from a read that wrote nothing', () => {
	const display = read('src/routes/settings/display/+page.svelte');
	assert.match(display, /const putModalities = await readModalityVisibility\(userId, settings\);\n\t\treturn \(\) => \{\n\t\t\tputModalities\(\);/);
	assert.doesNotMatch(display, /hydrateModalityVisibility/);
	const store = read('src/lib/stores/modality_visibility.svelte.ts');
	const fn = (name: string) => {
		const start = store.indexOf(`function ${name}(`);
		assert.notEqual(start, -1, name);
		return store.slice(start, store.indexOf('\n}\n', start));
	};
	for (const name of ['readModalityVisibility', 'readPresence']) {
		const body = fn(name);
		const put = body.indexOf('\n\treturn () => {');
		assert.ok(put !== -1, `${name}: returns the function that writes`);
		assert.doesNotMatch(body.slice(0, put), /state\b[^;\n]*[^=!<>]=[^=]|resetModalityVisibility\(|putExplicit\(/, `${name}: the store is not written while the read is out`);
		assert.doesNotMatch(body.slice(put), /\bawait\b/, `${name}: nothing is awaited once writing has begun`);
	}
});
