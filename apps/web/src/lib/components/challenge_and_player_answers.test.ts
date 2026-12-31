/// What the challenge form, the two challenge lists and the follow-along player
/// do when an answer is missing or a button goes away (decisions § 3485): the
/// real components in jsdom, with reads answered here.
import { after, afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';
import { svelteModuleJs } from './svelte_module_fixture.ts';

const HERE = dirname(fileURLToPath(import.meta.url));
const LIB = resolve(HERE, '..');

const PAGE = `
<script>
	import ChallengeEditor from './ChallengeEditor.svelte';
	import ChallengesPage from '../../routes/challenges/+page.svelte';
	import ChallengesPanel from './ChallengesPanel.svelte';
	import SessionRunner from './SessionRunner.svelte';
	let { show, props } = $props();
	const shown = { ChallengeEditor, ChallengesPage, ChallengesPanel, SessionRunner };
	const Shown = $derived(shown[show]);
</script>
<main id="main-content"><Shown {...props} /></main>
`;

const DATA = `
const answer = (name) => (...args) => globalThis.answers[name]?.(...args);
${[
	'browsePublicChallenges',
	'createChallenge',
	'fetchChallenges',
	'fetchMyClubsWithError',
	'fetchParkCollections',
	'myActiveChallenges',
	'updateChallenge',
]
	.map((name) => `export const ${name} = answer('${name}');`)
	.join('\n')}
`;

const NOTHING = 'export default () => {};';
const STUBS: [RegExp, string][] = [
	[
		/i18n\/store\.svelte\.ts$/,
		"export const m = (key, params) => (params ? key + JSON.stringify(params) : key); export const currentLocale = () => 'en';",
	],
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e);'],
	[/core\/data\.ts$/, DATA],
	[/\/supabase(?:\.ts)?$/, 'export const supabase = {};'],
	[/core\/supabase_error\.ts$/, 'export const dbError = (e) => e;'],
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loggedIn: true };"],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
	[/exercise_demos\/load\.ts$/, 'export const loadExerciseDemos = async () => null;'],
	[/runs\/activity_type\.svelte\.ts$/, 'export const activityTypeLabel = String;'],
	[
		/format\/units\.svelte\.ts$/,
		"export const getUnit = () => 'km'; export const formatDistance = String; export const formatElevation = String;",
	],
	[/util\/smart_back\.ts$/, 'export const smartBack = () => ({ handle: () => {} });'],
	[/^\$app\/navigation$/, 'export const beforeNavigate = (guard) => (globalThis.leaveGuard = guard); export const goto = async () => {};'],
	[/(?:ActionMenu|AppSearchField|ChallengeProgressBar|ExerciseDemo|GrisnirArt|OfficialBadge)\.svelte$/, NOTHING],
];

type Answer = (...args: unknown[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

const world = globalThis as unknown as {
	answers: Record<string, Answer>;
	leaveGuard: (nav: { type: string; cancel(): void }) => void;
};
let bundle: Bundle;
let app: object | undefined;
const settle = () => new Promise<void>((done) => setTimeout(done, 20));

before(async () => {
	const toJs = (source: string, filename: string) =>
		compile(source, { generate: 'client', css: 'external', filename }).js.code;
	const built = await build({
		stdin: { contents: "export { mount, unmount } from 'svelte';\nexport { default as Page } from 'test:page';", resolveDir: HERE },
		bundle: true,
		format: 'esm',
		write: false,
		conditions: ['browser'],
		tsconfigRaw: {},
		plugins: [
			{
				name: 'svelte',
				setup(b) {
					b.onResolve({ filter: /^test:page$/ }, () => ({ path: 'page', namespace: 'page' }));
					b.onLoad({ filter: /.*/, namespace: 'page' }, () => ({ contents: toJs(PAGE, 'Page.svelte'), resolveDir: HERE }));
					for (const [i, [filter]] of STUBS.entries()) b.onResolve({ filter }, () => ({ path: String(i), namespace: 'stub' }));
					b.onLoad({ filter: /.*/, namespace: 'stub' }, ({ path }) => ({ contents: STUBS[Number(path)][1] }));
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte\.ts$/ }, ({ path }) => ({ contents: svelteModuleJs(path), resolveDir: dirname(path) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({ contents: toJs(readFileSync(path, 'utf8'), path), resolveDir: dirname(path) }));
				},
			},
		],
	});

	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/page', pretendToBeVisual: true });
	const names = ['window', 'document', 'location', 'navigator', 'Node', 'Element', 'HTMLElement', 'HTMLInputElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'KeyboardEvent', 'MouseEvent', 'customElements', 'MutationObserver', 'requestAnimationFrame', 'cancelAnimationFrame', 'getComputedStyle'];
	const from = window as unknown as Record<string, unknown>;
	for (const name of names) {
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

function open(show: string, props: Record<string, unknown>, answers: Record<string, Answer>) {
	world.answers = answers;
	app = bundle.mount(bundle.Page, { target: document.body, props: { show, props } });
	return settle();
}

function find(selector: string): HTMLElement {
	const found = document.querySelector<HTMLElement>(selector);
	assert.ok(found, `${selector} is not on the page`);
	return found;
}

function press(selector: string) {
	const button = find(selector);
	button.focus();
	button.click();
	return settle();
}

function holds(selector: string) {
	const held = document.activeElement;
	assert.ok(held === find(selector), `focus is on <${held?.tagName.toLowerCase()} class="${held?.className}">, not ${selector}`);
}

const testid = (id: string) => `[data-testid="${id}"]`;
const offline = async () => {
	throw new Error('offline');
};
const said = (key: string) => (document.body.textContent ?? '').includes(key);

/// Whether leaving the page now is held back.
function leavingIsHeld(): boolean {
	let held = false;
	world.leaveGuard({ type: 'leave', cancel: () => (held = true) });
	return held;
}

const collection = { id: 'virginia', title: 'Virginia state parks', slug: 'virginia', is_active: true };
const challenge = (park_collection_id: string | null = 'virginia') => ({
	id: 'c',
	title: 'Five parks',
	description: null,
	metric: 'parks',
	scope: 'individual',
	goal_value: 5,
	activity_type: null,
	club_id: null,
	park_collection_id,
	starts_at: '2036-01-01T00:00:00Z',
	ends_at: '2036-02-01T00:00:00Z',
	is_public: true,
	is_official: false,
	participant_count: 1,
	my_rank: null,
	my_value: 1,
	completed_at: null,
});
const noClubs = async () => ({ clubs: [], error: null });

function pick(selector: string, value: string) {
	const field = find(selector) as HTMLSelectElement;
	field.value = value;
	field.dispatchEvent(new Event('change', { bubbles: true }));
	return settle();
}

test('a picked park collection is an unsaved change', async () => {
	await open('ChallengeEditor', { existing: challenge(null) }, { fetchParkCollections: async () => [collection] });
	assert.equal(leavingIsHeld(), false);
	// The picker is off on an edit; the event stands in for one on a new form,
	// where picking the metric first would count as a change by itself.
	await pick(testid('challenge-collection'), 'virginia');
	assert.equal(leavingIsHeld(), true);
});

test('editing a challenge whose collection was retired says so and saves nothing about it', async () => {
	const sent: unknown[] = [];
	const other = { ...collection, id: 'utah', title: 'Utah' };
	for (const active of [[other], []]) {
		await open('ChallengeEditor', { existing: challenge() }, {
			fetchParkCollections: async () => active,
			updateChallenge: async (...args) => void sent.push(args[1]),
		});
		assert.ok(find(testid('challenge-collection-retired')));
		assert.equal(document.querySelector(testid('challenge-collection')), null);
		assert.equal(leavingIsHeld(), false);
		await press('button[type="submit"]');
		await bundle.unmount(app!);
		app = undefined;
	}
	assert.equal(sent.length, 2);
	for (const patch of sent) assert.ok(!('park_collection_id' in (patch as object)));
});

test('a collection still offered, or one that could not be read, is not called retired', async () => {
	await open('ChallengeEditor', { existing: challenge() }, { fetchParkCollections: async () => [collection] });
	assert.equal(document.querySelector(testid('challenge-collection-retired')), null);
	assert.equal((find(testid('challenge-collection')) as HTMLSelectElement).value, 'virginia');
	await bundle.unmount(app!);
	app = undefined;
	await open('ChallengeEditor', { existing: challenge() }, { fetchParkCollections: offline });
	assert.equal(document.querySelector(testid('challenge-collection-retired')), null);
	assert.ok(said('challenges.collectionsUnreadKept'));
});

const retired = async () => {
	throw new Error('park_collection_retired');
};
const picker = () => find(testid('challenge-collection')) as HTMLSelectElement;
const offered = () => [...picker().options].map((o) => o.value);

async function newParkChallenge(answers: Record<string, Answer>) {
	await open('ChallengeEditor', {}, { fetchMyClubsWithError: noClubs, ...answers });
	const title = find('input[type="text"]') as HTMLInputElement;
	title.value = 'Three parks';
	title.dispatchEvent(new Event('input', { bubbles: true }));
	await pick('[aria-describedby="challenge-metric-hint"]', 'parks');
	await pick(testid('challenge-collection'), 'virginia');
}

test('a collection retired while the form was open is refused beside the picker, and stays the choice until another is made', async () => {
	const sent: unknown[] = [];
	const other = { ...collection, id: 'utah', title: 'Utah' };
	let active = [collection, other];
	await newParkChallenge({
		fetchParkCollections: async () => active,
		createChallenge: async (input) => {
			sent.push((input as { park_collection_id: unknown }).park_collection_id);
			return retired();
		},
	});
	active = [other];
	await press('button[type="submit"]');
	assert.ok(said('challenges.collectionRefused'));
	assert.equal(picker().getAttribute('aria-invalid'), 'true');
	holds(testid('challenge-collection'));
	assert.equal((find('input[type="text"]') as HTMLInputElement).value, 'Three parks');
	assert.deepEqual(offered(), ['', 'utah', 'virginia'], 'the list was read again');
	assert.equal(picker().value, 'virginia', 'never moved to any park by itself');

	await press('button[type="submit"]');
	assert.deepEqual(sent, ['virginia', 'virginia']);
	assert.ok(said('challenges.collectionRefused'));

	const made: unknown[] = [];
	world.answers.createChallenge = async (input) => (made.push(input), { id: 'new' });
	await pick(testid('challenge-collection'), 'utah');
	assert.equal(said('challenges.collectionRefused'), false);
	assert.deepEqual(offered(), ['', 'utah'], 'the refused one goes once it is not the choice');
	await press('button[type="submit"]');
	assert.equal((made[0] as { park_collection_id: string }).park_collection_id, 'utah');
	assert.equal((made[0] as { title: string }).title, 'Three parks');
});

test('the refusal stays beside the picker when no collection is left, or the list cannot be read again', async () => {
	for (const again of [async () => [], offline]) {
		let read: Answer = async () => [collection];
		await newParkChallenge({ fetchParkCollections: () => read(), createChallenge: retired });
		read = again;
		await press('button[type="submit"]');
		assert.ok(said('challenges.collectionRefused'));
		assert.equal(picker().value, 'virginia');
		await pick(testid('challenge-collection'), '');
		assert.equal(said('challenges.collectionRefused'), false);
		await bundle.unmount(app!);
		app = undefined;
	}
});

for (const [show, heading] of [
	['ChallengesPanel', testid('my-challenges-heading')],
	['ChallengesPage', '#challenges-mine-heading'],
] as const) {
	const lists = (rows: unknown[], collections: Answer): Record<string, Answer> => ({
		myActiveChallenges: async () => rows,
		fetchChallenges: async () => rows,
		browsePublicChallenges: async () => [],
		fetchMyClubsWithError: noClubs,
		fetchParkCollections: collections,
	});

	test(`${show}: collections that could not be read are said, and Retry names the row`, async () => {
		await open(show, {}, lists([challenge()], offline));
		const retry = `${testid('challenge-collections-unread')} button`;
		assert.ok(find(retry));
		assert.ok(said('Five parks'), 'the list still shows');
		assert.ok(said('challenges.metricParks'));
		await press(retry);
		holds(retry);

		world.answers.fetchParkCollections = async () => [collection];
		await press(retry);
		assert.equal(document.querySelector(testid('challenge-collections-unread')), null);
		assert.ok(said('Virginia state parks'));
		holds(heading);
	});

	test(`${show}: with no challenge limited to a collection, nothing is read or said`, async () => {
		let reads = 0;
		await open(show, {}, lists([challenge(null)], async () => (reads++, offline())));
		assert.ok(said('Five parks'));
		assert.equal(reads, 0);
		assert.equal(document.querySelector(testid('challenge-collections-unread')), null);
	});

	test(`${show}: a list is drawn while the collections are still out`, async () => {
		await open(show, {}, lists([challenge()], () => new Promise(() => {})));
		assert.ok(said('Five parks'));
	});
}

const step = (position: number, kind: string) => ({
	key: `k${position}`,
	itemId: `i${position}`,
	movementName: kind === 'rest' ? '' : `Move ${position}`,
	kind,
	durationS: kind === 'reps' ? null : 1,
	reps: kind === 'reps' ? 8 : null,
	tempo: null,
	cue: null,
	side: null,
	cumulativeS: 0,
	round: 1,
	roundCount: 1,
	repeat: 1,
	repeatCount: 1,
});
const player = (...kinds: string[]) => ({
	plan: { id: 'p', title: 'Floor', wait_between_steps: false },
	steps: kinds.map((kind, i) => step(i, kind)),
	outline: [],
	onfinish: () => {},
	onendearly: () => {},
	onstop: () => {},
	oncancel: () => {},
});
const wait = (ms: number) => new Promise<void>((done) => setTimeout(done, ms));

test('Skip into a rest hands focus to End rest, not to the page', async () => {
	await open('SessionRunner', player('reps', 'rest', 'reps'), {});
	await press(testid('session-skip'));
	assert.equal(document.querySelector(testid('session-skip')), null);
	assert.equal(find(testid('session-done')).textContent?.trim(), 'session.run.endRest');
	holds(testid('session-done'));
});

test('Skip into a movement keeps focus on Skip', async () => {
	await open('SessionRunner', player('reps', 'reps', 'reps'), {});
	await press(testid('session-skip'));
	holds(testid('session-skip'));
});

test('Save is ignored for a moment after a movement done from the summary ends', async () => {
	const real = performance.now;
	let now = 1_000_000;
	performance.now = () => now;
	try {
		let saved = 0;
		const props = {
			...player('reps', 'reps'),
			onfinish: () => void saved++,
			outline: [
				{
					id: null,
					name: null,
					items: ['i0', 'i1'].map((id) => ({ id, movement_name: id, kind: 'reps' })),
				},
			],
		};
		await open('SessionRunner', props, {});
		const tap = async (id: string, after: number) => {
			now += after;
			await press(testid(id));
		};
		await tap('session-skip', 1000);
		await tap('session-done', 1000);
		await tap('session-catch-up', 5000);
		await tap('session-done', 1000);
		await tap('session-summary-save', 300);
		assert.equal(saved, 0);
		await tap('session-summary-save', 500);
		assert.equal(saved, 1);
	} finally {
		performance.now = real;
	}
});

test('Pause taken away by the clock hands focus to the main button', async () => {
	await open('SessionRunner', player('rest', 'reps'), {});
	find(testid('session-pause')).focus();
	for (let i = 0; i < 40 && document.querySelector(testid('session-pause')); i++) await wait(250);
	await settle();
	assert.equal(document.querySelector(testid('session-pause')), null);
	holds(testid('session-done'));
});
