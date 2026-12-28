/// The following feed when a read of it fails (decisions § 3471): the real
/// component in jsdom, with every read answered here.
import { after, afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';

const LIB = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const FEED = resolve(LIB, 'components/SocialFeed.svelte');

const STUBS: [RegExp, string][] = [
	[
		/i18n\/store\.svelte\.ts$/,
		"export const m = (key, params) => (params ? key + JSON.stringify(params) : key); export const currentLocale = () => 'en';",
	],
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e);'],
	[
		/core\/data\.ts$/,
		`export const FEED_WINDOW_DAYS = 14;
		export const fetchFollowingActivityFeed = (options) => globalThis.readFeed(options);
		export const fetchEngagementSummaries = async (ids) =>
			new Map(ids.map((id) => [id, { kudos_count: 0, viewer_has_kudos: false, comment_count: 0 }]));
		export const fetchFollowingBadgeAwards = async () => [];
		export const giveKudos = async () => true;
		export const rescindKudos = async () => true;`,
	],
	[
		/core\/supabase\.ts$/,
		'export const supabase = { from: () => ({ select: () => ({ eq: async () => ({ count: 1, error: null }) }) }) };',
	],
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loading: false };"],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
	[
		/format\/units\.svelte\.ts$/,
		"export const getUnit = () => 'km'; export const formatDistance = String; export const formatPace = String; export const formatWeight = String;",
	],
	[/(?:Avatar|ListCard|SkeletonBlock|NearYouSection|RunTrackPreview|GrisnirArt)\.svelte$/, 'export default () => {};'],
	[/mascot\/mascot_pref\.ts$/, 'export const peekMascotShown = () => false; export const loadMascotShown = async () => false;'],
];

interface Asked {
	activityType: string;
	cursor?: unknown;
}
interface Bundle {
	mount(component: unknown, options: { target: Element }): object;
	unmount(app: object): Promise<void>;
	Feed: unknown;
}

const world = globalThis as unknown as { readFeed: (asked: Asked) => Promise<unknown[]> };
let bundle: Bundle;
let app: object | undefined;
const settle = () => new Promise<void>((done) => setTimeout(done, 20));

before(async () => {
	const built = await build({
		stdin: {
			contents: `export { mount, unmount } from 'svelte';\nexport { default as Feed } from ${JSON.stringify(FEED)};`,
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
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({
						contents: compile(readFileSync(path, 'utf8'), { generate: 'client', css: 'external', filename: path }).js.code,
						resolveDir: dirname(path),
					}));
				},
			},
		],
	});
	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/social', pretendToBeVisual: true });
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

const post = (id: string, activity_type: string, minute: number) => ({
	kind: 'run',
	id,
	activity_type,
	started_at: new Date(Date.now() - minute * 60_000).toISOString(),
	distance_m: 5000,
	duration_s: 1500,
	has_track: false,
	metadata: null,
	author: { id: 'them', display_name: 'Them', avatar_url: null },
});

const failed = async () => {
	throw new Error('offline');
};

function open(readFeed: (asked: Asked) => Promise<unknown[]>) {
	world.readFeed = readFeed;
	app = bundle.mount(bundle.Feed, { target: document.body });
	return settle();
}

const shown = () => [...document.querySelectorAll('.entry-body')].map((el) => el.getAttribute('href'));
const says = (key: string) => document.body.textContent?.includes(key) ?? false;
const error = () => document.querySelector('[data-testid="feed-load-error"]');

function press(selector: string) {
	const found = document.querySelector<HTMLElement>(selector);
	assert.ok(found, `${selector} is not on the page`);
	found.click();
	return settle();
}
const choose = (label: string) => press(`.activity-btn[aria-label="${label}"]`);
const labelOf = (icon: string) => {
	const button = [...document.querySelectorAll('.activity-btn')].find((el) => el.textContent?.includes(icon));
	assert.ok(button, `no filter has the icon ${icon}`);
	return button.getAttribute('aria-label')!;
};
const CYCLE = () => labelOf('directions_bike');

test('a Retry says it is loading and stays pressable, so a second failure is announced again', async () => {
	await open(failed);
	let fail: (e: Error) => void = () => {};
	world.readFeed = () => new Promise((_, reject) => (fail = reject));
	await press('[data-testid="feed-load-error"] button');
	assert.ok(error()?.textContent?.includes('socialFeed.loadingFeed'));
	assert.equal(error()?.textContent?.includes('offline'), false);
	assert.ok(error()?.querySelector('button'));
	fail(new Error('offline'));
	await settle();
	assert.ok(error()?.textContent?.includes('offline'));
});

test('a first read that fails is an error with Retry, not an empty feed', async () => {
	await open(failed);
	assert.ok(error()?.textContent?.includes('offline'));
	assert.equal(says('socialFeed.noActivityTitle'), false);

	world.readFeed = async () => [post('r1', 'run', 1)];
	await press('[data-testid="feed-load-error"] button');
	assert.equal(error(), null);
	assert.deepEqual(shown(), ['/runs/r1']);
});

test('a Retry that is still out keeps the error, and one that finds nothing says so', async () => {
	await open(failed);
	let give!: (rows: unknown[]) => void;
	world.readFeed = () => new Promise((yes) => (give = yes));
	await press('[data-testid="feed-load-error"] button');
	assert.ok(error());
	assert.equal(says('socialFeed.noActivityTitle'), false);
	give([]);
	await settle();
	assert.equal(error(), null);
	assert.ok(says('socialFeed.noActivityTitle'));
});

test('a filter whose read fails is an error, never "No matches"', async () => {
	await open(async () => [post('r1', 'run', 1)]);
	world.readFeed = failed;
	await choose(CYCLE());
	assert.ok(error());
	assert.equal(says('socialFeed.noMatchesTitle'), false);
	assert.deepEqual(shown(), []);
});

test('a failed read keeps the posts already on screen that the filter matches', async () => {
	const page = Array.from({ length: 20 }, (_, i) => post(`p${i}`, i % 10 ? 'run' : 'cycle', i));
	await open(async () => page);
	assert.ok(document.querySelector('.load-more'));
	world.readFeed = failed;
	await choose(CYCLE());
	assert.deepEqual(shown(), ['/runs/p0', '/runs/p10']);
	assert.ok(error());
	assert.equal(document.querySelector('.load-more'), null, 'the older posts would follow on from the wrong filter');

	await choose('socialFeed.activityAll');
	assert.equal(shown().length, 20, 'nothing read earlier was thrown away');
	assert.ok(error());
});

test('an answer for a filter that has since been changed is dropped', async () => {
	await open(async () => [post('r1', 'run', 1)]);
	const answers: Record<string, { give(rows: unknown[]): void; fail(e: Error): void }> = {};
	world.readFeed = ({ activityType }) =>
		new Promise((give, fail) => (answers[activityType] = { give, fail }));
	await choose(CYCLE());
	await choose('socialFeed.activityLift');
	await choose('socialFeed.activityAll');
	answers.all.give([post('r2', 'run', 1)]);
	await settle();
	answers.cycle.give([post('c1', 'cycle', 1)]);
	answers.lift.fail(new Error('offline'));
	await settle();
	assert.deepEqual(shown(), ['/runs/r2']);
	assert.equal(error(), null);
});
