/// /settings/gear when an answer lands after its dialog was closed and another
/// pair's opened (decisions § 3465): the real page in jsdom, with every read
/// and write answered here.
import { after, afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';
import { svelteModuleJs } from '../components/svelte_module_fixture.ts';

const LIB = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PAGE = resolve(LIB, '../routes/settings/gear/+page.svelte');

const DATA = [
	'fetchMyGear',
	'fetchRuns',
	'createGear',
	'updateGear',
	'retireGear',
	'unretireGear',
	'deleteGear',
	'setDefaultGear',
	'fetchGearWearLogs',
	'addGearWearLog',
	'deleteGearWearLog',
	'fetchMyGearRotations',
	'createGearRotation',
	'renameGearRotation',
	'deleteGearRotation',
	'setGearRotationMembers',
	'addGearToRuns',
]
	.map((name) => `export const ${name} = (...args) => globalThis.answers.${name}(...args);`)
	.join('\n');

const STUBS: [RegExp, string][] = [
	[
		/i18n\/store\.svelte\.ts$/,
		"export const m = (key, params) => (params ? key + JSON.stringify(params) : key); export const currentLocale = () => 'en';",
	],
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e); export const loadFailedKey = (_, own) => own;'],
	[/core\/data\.ts$/, DATA],
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loggedIn: true, ready: async () => {} };"],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = (text) => void globalThis.toasts.push(text);'],
	[/stores\/undo\.svelte\.ts$/, 'export const deferDestructive = (held) => void globalThis.deletes.push(held);'],
	[/format\/units\.svelte\.ts$/, "export const getUnit = () => 'km'; export const formatDistance = String;"],
	[/(?:PageHeader|UnsavedChangesGuard|EmptyState)\.svelte$/, 'export default () => {};'],
];

interface HeldDelete {
	commit(): Promise<void>;
	restore(): void;
	onCommitError(error: unknown): void;
}
type Answer = (...args: never[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

const world = globalThis as unknown as { answers: Record<string, Answer>; toasts: string[]; deletes: HeldDelete[] };
let bundle: Bundle;
let app: object | undefined;
const settle = () => new Promise<void>((done) => setTimeout(done, 20));

before(async () => {
	const built = await build({
		stdin: {
			contents: `export { mount, unmount } from 'svelte';\nexport { default as Page } from ${JSON.stringify(PAGE)};`,
			resolveDir: LIB,
		},
		bundle: true,
		format: 'esm',
		write: false,
		conditions: ['browser'],
		tsconfigRaw: {},
		plugins: [
			{
				name: 'svelte',
				setup(b) {
					for (const [i, [filter]] of STUBS.entries()) b.onResolve({ filter }, () => ({ path: String(i), namespace: 'stub' }));
					b.onLoad({ filter: /.*/, namespace: 'stub' }, ({ path }) => ({ contents: STUBS[Number(path)][1] }));
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte\.ts$/ }, ({ path }) => ({ contents: svelteModuleJs(path), resolveDir: dirname(path) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({
						contents: compile(readFileSync(path, 'utf8'), { generate: 'client', css: 'external', filename: path }).js.code,
						resolveDir: dirname(path),
					}));
				},
			},
		],
	});
	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/settings/gear', pretendToBeVisual: true });
	const from = window as unknown as Record<string, unknown>;
	for (const name of ['window', 'document', 'location', 'navigator', 'Node', 'Element', 'HTMLElement', 'HTMLInputElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'KeyboardEvent', 'MouseEvent', 'customElements', 'MutationObserver', 'requestAnimationFrame', 'cancelAnimationFrame', 'getComputedStyle']) {
		Object.defineProperty(globalThis, name, { value: name === 'window' ? window : from[name], configurable: true });
	}
	document.elementFromPoint = () => null;
	bundle = (await import(`data:text/javascript;base64,${Buffer.from(built.outputFiles[0].text).toString('base64')}`)) as Bundle;
});

afterEach(async () => {
	if (app) await bundle.unmount(app);
	app = undefined;
});

after(() => document.defaultView?.close());

const pair = (id: string, name: string) => ({
	id,
	name,
	kind: 'shoe',
	brand: null,
	model: null,
	purchased_at: null,
	retired_at: null,
	target_distance_m: null,
	notes: null,
	is_default: false,
	total_distance_m: 0,
	run_count: 0,
});

const observation = (id: string, gear_id: string, note: string) => ({
	id,
	gear_id,
	note,
	area: null,
	logged_on: '2026-12-27',
	created_at: '2026-12-27T10:00:00+00:00',
});

/// An answer the test gives when it chooses to.
function held<T>() {
	let give!: (value: T) => void;
	let fail!: (error: Error) => void;
	const promise = new Promise<T>((yes, no) => ((give = yes), (fail = no)));
	return {
		promise,
		give: (value: T) => (give(value), settle()),
		fail: () => (fail(new Error('offline')), settle()),
	};
}

function open(answers: Record<string, Answer>) {
	world.toasts = [];
	world.deletes = [];
	world.answers = {
		fetchMyGear: async () => [pair('a', 'Alpha'), pair('b', 'Bravo')],
		fetchMyGearRotations: async () => [],
		fetchGearWearLogs: async () => [],
		...answers,
	};
	app = bundle.mount(bundle.Page, { target: document.body });
	return settle();
}

function find<T extends HTMLElement = HTMLElement>(selector: string): T {
	const found = document.querySelector<T>(selector);
	assert.ok(found, `${selector} is not on the page`);
	return found;
}

function click(element: HTMLElement) {
	element.click();
	return settle();
}

function byText(selector: string, text: string): HTMLElement {
	const found = [...document.querySelectorAll<HTMLElement>(selector)].find((el) => el.textContent?.trim() === text);
	assert.ok(found, `no ${selector} says ${text}`);
	return found;
}

function type(selector: string, value: string) {
	const field = find<HTMLInputElement>(selector);
	field.value = value;
	field.dispatchEvent(new Event('input', { bubbles: true }));
	return settle();
}

const NAME = '.gear-form > label input';
const NOTE = '.wear-note-field input';
const openPair = (name: string) =>
	click([...document.querySelectorAll<HTMLElement>('.gear-main')].find((el) => el.textContent?.includes(name))!);
const closeDialog = () => click(byText('.modal footer button', 'settingsGear.cancel'));
const addNote = () => click(find('.wear-add-btn'));
const notes = () => [...document.querySelectorAll('.wear-text')].map((el) => el.textContent);
const value = (selector: string) => find<HTMLInputElement>(selector).value;

test("an observation that lands under another pair leaves that pair's list and note alone", async () => {
	const add = held<unknown>();
	const stored: Record<string, unknown[]> = { a: [], b: [observation('b1', 'b', 'Bravo heel')] };
	await open({
		addGearWearLog: () => add.promise,
		fetchGearWearLogs: async (id: string) => stored[id],
	});
	await openPair('Alpha');
	await type(NOTE, 'Alpha lugs');
	await addNote();
	await closeDialog();
	await openPair('Bravo');
	await type(NOTE, 'typing for Bravo');
	assert.equal(find('.wear-add-btn').getAttribute('aria-disabled'), 'false', "Bravo is not held up by Alpha's save");

	const row = observation('a1', 'a', 'Alpha lugs');
	stored.a = [row];
	await add.give(row);
	assert.deepEqual(notes(), ['Bravo heel']);
	assert.equal(value(NOTE), 'typing for Bravo');

	await closeDialog();
	await openPair('Alpha');
	assert.deepEqual(notes(), ['Alpha lugs']);
});

test('a pair opened again before its observation lands shows it, though its read was sent first', async () => {
	const add = held<unknown>();
	const reads = [held<unknown[]>(), held<unknown[]>()];
	let asked = 0;
	await open({ addGearWearLog: () => add.promise, fetchGearWearLogs: () => reads[asked++].promise });
	await openPair('Alpha');
	await reads[0].give([]);
	await type(NOTE, 'Alpha lugs');
	await addNote();
	await closeDialog();
	await openPair('Alpha');
	await add.give(observation('a1', 'a', 'Alpha lugs'));
	await reads[1].give([]);
	assert.deepEqual(notes(), ['Alpha lugs']);
});

test('a note typed while the one before it is saved is kept, and a saved one is emptied', async () => {
	const adds = [held<unknown>(), held<unknown>()];
	let sent = 0;
	await open({ addGearWearLog: () => adds[sent++].promise });
	await openPair('Alpha');
	await type(NOTE, 'first');
	await addNote();
	await type(NOTE, 'second');
	await adds[0].give(observation('1', 'a', 'first'));
	assert.equal(value(NOTE), 'second');
	await addNote();
	await adds[1].give(observation('2', 'a', 'second'));
	assert.equal(value(NOTE), '');
	assert.equal(notes().length, 2);
});

test('a failure told under another pair names the pair it was for', async () => {
	const add = held<unknown>();
	await open({ addGearWearLog: () => add.promise });
	await openPair('Alpha');
	await type(NOTE, 'Alpha lugs');
	await addNote();
	await closeDialog();
	await openPair('Bravo');
	await add.fail();
	assert.equal(world.toasts.length, 1);
	assert.match(world.toasts[0], /^Alpha: settingsGear\.wearLogAddFailed/);
});

/// Alpha's first observation deleted, then Alpha closed and opened again while
/// the undo window is still open, so the server still answers with the row.
async function deletedThenOpenedAgain(answers: Record<string, Answer> = {}) {
	const stored: Record<string, unknown[]> = {
		a: [observation('a1', 'a', 'Alpha heel'), observation('a2', 'a', 'Alpha lugs')],
		b: [observation('b1', 'b', 'Bravo heel')],
	};
	await open({
		fetchGearWearLogs: async (id: string) => stored[id],
		deleteGearWearLog: async (id: string) => {
			stored.a = stored.a.filter((row) => (row as { id: string }).id !== id);
		},
		...answers,
	});
	await openPair('Alpha');
	await click(find('.wear-del'));
	assert.deepEqual(notes(), ['Alpha lugs']);
	await closeDialog();
	await openPair('Alpha');
}

test('an observation being deleted stays out of its pair opened again, before and after the delete', async () => {
	await deletedThenOpenedAgain();
	assert.deepEqual(notes(), ['Alpha lugs']);
	await world.deletes[0].commit();
	await settle();
	assert.deepEqual(notes(), ['Alpha lugs']);
});

test('Undo puts the observation back in its pair opened again', async () => {
	await deletedThenOpenedAgain();
	world.deletes[0].restore();
	await settle();
	assert.deepEqual(notes(), ['Alpha heel', 'Alpha lugs']);
});

test("a delete that fails under another pair leaves that pair's list alone, and its own has the row", async () => {
	await deletedThenOpenedAgain();
	await closeDialog();
	await openPair('Bravo');
	world.deletes[0].restore();
	world.deletes[0].onCommitError(new Error('offline'));
	await settle();
	assert.deepEqual(notes(), ['Bravo heel']);
	assert.equal(world.toasts.length, 1);
	await closeDialog();
	await openPair('Alpha');
	assert.deepEqual(notes(), ['Alpha heel', 'Alpha lugs']);
});

test('an observation added after a delete is kept when the delete is undone', async () => {
	await deletedThenOpenedAgain({ addGearWearLog: async () => observation('a3', 'a', 'Alpha upper') });
	await type(NOTE, 'Alpha upper');
	await addNote();
	world.deletes[0].restore();
	await settle();
	assert.deepEqual(notes().sort(), ['Alpha heel', 'Alpha lugs', 'Alpha upper']);
});

test("a pair's save that lands under another pair does not close or empty that form", async () => {
	const save = held<void>();
	await open({ updateGear: () => save.promise });
	await openPair('Alpha');
	await type(NAME, 'Alpha two');
	await click(byText('.modal footer button', 'settingsGear.save'));
	await closeDialog();
	await openPair('Bravo');
	await type(NAME, 'Bravo two');
	await save.give();
	assert.equal(value(NAME), 'Bravo two');
});

test('a pair opened again while its save is out starts from what was sent', async () => {
	const save = held<void>();
	const sent: { name: string }[] = [];
	await open({ updateGear: (_id: string, fields: { name: string }) => (sent.push(fields), save.promise) });
	await openPair('Alpha');
	await type(NAME, 'Alpha two');
	await click(byText('.modal footer button', 'settingsGear.save'));
	await closeDialog();
	await openPair('Alpha');
	assert.equal(value(NAME), 'Alpha two', 'the list still has the old name, and saving that would undo the save');
	await click(find('.modal footer .btn-primary'));
	assert.equal(sent.length, 1, 'the same pair is not saved twice at once');
	await save.give();
	assert.equal(value(NAME), 'Alpha two', 'the dialog opened again is not closed by the first save');
});

test('a save that lands with its own dialog still open closes it', async () => {
	await open({ updateGear: async () => {} });
	await openPair('Alpha');
	await click(byText('.modal footer button', 'settingsGear.save'));
	assert.equal(document.querySelector(NAME), null);
});

const rotation = (id: string, name: string, gear_ids: string[]) => ({ id, name, gear_ids });
const rotationButton = (name: string, label: string) => {
	const row = [...document.querySelectorAll<HTMLElement>('.rotation-row')].find((el) => el.textContent?.includes(name));
	return [...row!.querySelectorAll<HTMLElement>('button')].find((el) => el.textContent?.trim() === label)!;
};
const ticked = () => [...document.querySelectorAll<HTMLInputElement>('.member-list input')].map((box) => box.checked);

test("a rotation's saved members do not close another rotation's dialog", async () => {
	const save = held<void>();
	await open({
		fetchMyGearRotations: async () => [rotation('r', 'Road', []), rotation('t', 'Trail', [])],
		setGearRotationMembers: () => save.promise,
	});
	await click(rotationButton('Road', 'settingsGear.rotationManage'));
	await click(find('.member-list input'));
	await click(find('.member-footer .btn-primary'));
	await click(byText('.member-footer button', 'settingsGear.cancel'));

	await click(rotationButton('Road', 'settingsGear.rotationManage'));
	assert.deepEqual(ticked(), [true, false], 'opened again it starts from the set being saved');
	await click(byText('.member-footer button', 'settingsGear.cancel'));

	await click(rotationButton('Trail', 'settingsGear.rotationManage'));
	await click(document.querySelectorAll<HTMLElement>('.member-list input')[1]);
	await save.give();
	assert.deepEqual(ticked(), [false, true]);
});

test("a rotation's saved name does not close another rotation's rename", async () => {
	const save = held<void>();
	await open({
		fetchMyGearRotations: async () => [rotation('r', 'Road', []), rotation('t', 'Trail', [])],
		renameGearRotation: () => save.promise,
	});
	await click(rotationButton('Road', 'settingsGear.rotationRename'));
	await type(NAME, 'Road two');
	await click(find('.gear-form .btn-primary'));
	await click(byText('.modal footer button', 'settingsGear.cancel'));
	await click(rotationButton('Trail', 'settingsGear.rotationRename'));
	await type(NAME, 'Trail two');
	await save.give();
	assert.equal(value(NAME), 'Trail two');
});

test('a rotation name typed while the one before it is created is kept', async () => {
	const create = held<void>();
	await open({ createGearRotation: () => create.promise });
	await type('#gear-rotation-name', 'Road');
	await click(find('.rotation-create button'));
	await type('#gear-rotation-name', 'Trail');
	await create.give();
	assert.equal(value('#gear-rotation-name'), 'Trail');
});
