/// Moving from one address to a sibling, on the real pages under their real
/// layouts, compiled for the browser and mounted in jsdom (decisions § 3455).
/// Kit changes `page.params` and the page's `data` in one step; `goTo` does the
/// same. Every component a page draws is a stub, and every read is answered
/// here.
import { after, afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile, compileModule } from 'svelte/compiler';

const LIB = dirname(fileURLToPath(import.meta.url));
const ROUTES = resolve(LIB, '../routes');

const PAGES = [
	'share/workout/[id]',
	'share/plan/[id]',
	'share/profile/[id]',
	'share/session/[id]',
	'share/challenge/[id]',
	'u/[id]',
	'races/[id]',
];

function layoutsAbove(route: string): string[] {
	const segments = route.split('/');
	return segments
		.map((_, i) => resolve(ROUTES, ...segments.slice(0, i + 1), '+layout.svelte'))
		.filter((file) => existsSync(file));
}

function shell(route: string): string {
	const layouts = layoutsAbove(route);
	const inner = `<Page data={page.data} bind:this={current.page} />`;
	return `<script>
	import { page } from '$app/state';
	import Page from '${resolve(ROUTES, route, '+page.svelte')}';
	${layouts.map((file, i) => `import L${i} from '${file}';`).join('\n')}
	let { current } = $props();
</script>
${layouts.reduceRight((body, _, i) => `<L${i}>${body}</L${i}>`, inner)}`;
}

const STATE = `
export const page = $state({ params: {}, url: new URL('http://localhost/'), data: {} });
globalThis.sibling.move = (next) => Object.assign(page, next);
`;

/// Any name a page imports from a module that reads, writes or formats.
const ANSWERS = `
const known = {
	m: (key) => key,
	auth: { loggedIn: true, user: { id: 'me' }, ready: async () => {} },
	supabase: { rpc: (...args) => globalThis.sibling.answers.rpc?.(...args) ?? Promise.resolve({ data: null, error: null }) },
	currentLocale: () => 'en',
	getUnit: () => 'km',
	referrerBack: () => ({ href: '/', handle: () => {} }),
};
const answer = (_, name) =>
	name === '__esModule' ? true : String(name).startsWith('PUBLIC_') ? '' : name in known ? known[name] : (...args) => globalThis.sibling.answers[name]?.(...args);
module.exports = Object.create(new Proxy({}, { get: answer }));
`;

const COMPONENTS: Record<string, string> = {
	SharePageShell: `<script>let { children } = $props();</script>{@render children()}`,
	ConfirmDialog: `<script>let { open } = $props();</script>{#if open}<div class="confirm"></div>{/if}`,
	RaceImportDialog: `<script>let { race } = $props();</script>{#if race}<div class="importing">{race.name}</div>{/if}`,
};

type Answer = (...args: never[]) => unknown;
interface Current {
	page?: { snapshot?: { capture(): unknown; restore(value: unknown): void } };
}
interface Bundle {
	mount(component: unknown, options: { target: Element; props: { current: Current } }): object;
	unmount(app: object): Promise<void>;
	pages: Record<string, unknown>;
}

const world = {
	answers: {} as Record<string, Answer>,
	move: (_: { params: Record<string, string>; url: URL; data: unknown }): void => {},
};
(globalThis as unknown as { sibling: typeof world }).sibling = world;

let bundle: Bundle;
let app: object | undefined;
let current: Current = {};
const settle = () => new Promise<void>((done) => setTimeout(done, 5));

before(async () => {
	const toJs = (source: string, filename: string) =>
		compile(source, { generate: 'client', css: 'external', filename }).js.code;
	const built = await build({
		stdin: {
			contents: [
				"export { mount, unmount } from 'svelte';",
				...PAGES.map((route, i) => `import P${i} from 'test:${route}';`),
				`export const pages = {${PAGES.map((route, i) => `'${route}': P${i}`).join(',')}};`,
			].join('\n'),
			resolveDir: LIB,
		},
		bundle: true,
		format: 'esm',
		write: false,
		conditions: ['browser'],
		tsconfigRaw: {},
		logLevel: 'error',
		plugins: [
			{
				name: 'sibling',
				setup(b) {
					b.onResolve({ filter: /^test:/ }, ({ path }) => ({ path: path.slice(5), namespace: 'shell' }));
					b.onLoad({ filter: /.*/, namespace: 'shell' }, ({ path }) => ({
						contents: toJs(shell(path), 'Shell.svelte'),
						resolveDir: LIB,
					}));
					b.onResolve({ filter: /^\$app\/state$/ }, () => ({ path: 'state', namespace: 'state' }));
					b.onLoad({ filter: /.*/, namespace: 'state' }, () => ({
						contents: compileModule(STATE, { generate: 'client', filename: 'state.svelte.js' }).js.code,
						resolveDir: LIB,
					}));
					b.onResolve(
						{ filter: /^\$app\/|\/core\/(data|supabase)(\.ts)?$|\/stores\/|\/i18n\/|\.svelte\.ts$/ },
						() => ({ path: 'answers', namespace: 'answers' }),
					);
					b.onLoad({ filter: /.*/, namespace: 'answers' }, () => ({ contents: ANSWERS }));
					b.onResolve({ filter: /\/components\/\w+\.svelte$/ }, ({ path }) => ({
						path: /(\w+)\.svelte$/.exec(path)?.[1] ?? '',
						namespace: 'component',
					}));
					b.onLoad({ filter: /.*/, namespace: 'component' }, ({ path }) => ({
						contents: toJs(COMPONENTS[path] ?? '<i></i>', `${path}.svelte`),
						resolveDir: LIB,
					}));
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({
						contents: toJs(readFileSync(path, 'utf8'), path),
						resolveDir: dirname(path),
					}));
				},
			},
		],
	});

	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/', pretendToBeVisual: true });
	const from = window as unknown as Record<string, unknown>;
	for (const name of ['window', 'document', 'location', 'history', 'navigator', 'Node', 'Element', 'HTMLElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'customElements']) {
		Object.defineProperty(globalThis, name, { value: name === 'window' ? window : from[name], configurable: true });
	}
	const code = Buffer.from(built.outputFiles[0].text).toString('base64');
	bundle = (await import(`data:text/javascript;base64,${code}`)) as Bundle;
});

afterEach(async () => {
	if (app) await bundle.unmount(app);
	app = undefined;
});

after(() => document.defaultView?.close());

function goTo(path: string, data: unknown): Promise<void> {
	const url = new URL(path, 'http://localhost');
	history.pushState(null, '', url);
	world.move({ params: { id: url.pathname.split('/').at(-1) ?? '' }, url, data });
	return settle();
}

async function open(route: string, path: string, data: unknown, answers: Record<string, Answer> = {}) {
	world.answers = answers;
	await goTo(path, data);
	current = {};
	app = bundle.mount(bundle.pages[route], { target: document.body, props: { current } });
	await settle();
}

function find(selector: string): HTMLElement {
	const found = document.querySelector<HTMLElement>(selector);
	assert.ok(found, `${selector} is not on the page`);
	return found;
}

function press(selector: string): Promise<void> {
	find(selector).click();
	return settle();
}

function held<T>() {
	let answer!: (value: T) => void;
	const promise = new Promise<T>((done) => (answer = done));
	return { promise, answer };
}

const challenge = (id: string) => ({ id, title: `Challenge ${id}`, metric: 'distance', participant_count: 1 });
const plan = (name: string) => ({
	name,
	weeks: [{ week_index: 0, phase: null, workouts: [{ day: 0, kind: 'easy', target_distance_m: 5000 }] }],
});

const SHARED: [kind: string, data: (id: string) => Record<string, unknown>][] = [
	['workout', () => ({ workout: { title: 'Lift', sets: [] }, displayName: null })],
	['plan', () => ({ plan: plan('Plan') })],
	['profile', (id) => ({ profile: { id, display_name: 'Ann' } })],
	['session', () => ({ sharedSession: { title: 'Flow', blocks: [], items: [] }, displayName: null })],
	['challenge', (id) => ({ challenge: challenge(id), creatorName: null, leaders: [] })],
];

for (const [kind, item] of SHARED) {
	test(`/share/${kind} counts one view for each item shown`, async () => {
		const seen: string[] = [];
		const rpc = (async (name: string, args: { p_kind: string; p_id: string; p_ref: string | null }) => {
			if (name === 'record_share_visit') seen.push(`${args.p_kind} ${args.p_id} ${args.p_ref}`);
			return { data: null, error: null };
		}) as Answer;
		const [a, b, gone] = ['a', 'b', 'gone'].map((id) => `${kind}-${id}`);
		const data = (id: string) => ({ id, siteUrl: 'http://localhost', ...item(id) });
		const none = { ...data(gone), workout: null, plan: null, profile: null, sharedSession: null, challenge: null };
		const at = (id: string) => `/share/${kind}/${id}`;

		await open(`share/${kind}/[id]`, `${at(a)}?ref=abcdefghjk`, data(a), { rpc });
		assert.deepEqual(seen, [`${kind} ${a} abcdefghjk`]);
		await goTo(`${at(a)}?ref=abcdefghjk`, data(a));
		assert.equal(seen.length, 1, 'the same item read again is one view');
		await goTo(at(gone), none);
		assert.equal(seen.length, 1, 'a page with no item on it is not a view');
		await goTo(at(b), data(b));
		assert.deepEqual(seen.slice(1), [`${kind} ${b} null`]);
		await goTo(at(a), data(a));
		assert.equal(seen.length, 2, 'an item gone back to is not a second view');
	});
}

test('/share/plan opens the next plan with its weeks shut', async () => {
	const data = (id: string) => ({ id, siteUrl: 'http://localhost', plan: plan(id) });
	await open('share/plan/[id]', '/share/plan/one', data('one'));
	(find('.week-list details') as HTMLDetailsElement).open = true;
	await goTo('/share/plan/two', data('two'));
	assert.equal(find('h1').textContent, 'two');
	assert.equal((find('.week-list details') as HTMLDetailsElement).open, false);
});

const challengePage = (id: string) => ({ id, siteUrl: 'http://localhost', challenge: challenge(id), leaders: [] });
const JOIN = '[data-testid="share-challenge-join"]';

test('/share/challenge leaves a failed join with the challenge it was for', async () => {
	await open('share/challenge/[id]', '/share/challenge/one', challengePage('one'), {
		joinChallenge: async () => {
			throw new Error('down');
		},
	});
	await press(JOIN);
	find('[role="alert"]');
	await goTo('/share/challenge/two', challengePage('two'));
	assert.equal(document.querySelector('[role="alert"]'), null);
});

test('a join answered after its challenge was left neither moves the reader nor takes the next link’s ref', async () => {
	const joined = held<void>();
	const moves: string[] = [];
	const starts: unknown[] = [];
	await open('share/challenge/[id]', '/share/challenge/one?ref=abcdefghjk', challengePage('one'), {
		joinChallenge: () => joined.promise,
		goto: ((to: string) => void moves.push(to)) as Answer,
		rpc: (async (name: string, args: { p_id: string; p_ref: string }) => {
			if (name === 'attribute_share_start') starts.push([args.p_id, args.p_ref]);
			return { data: true, error: null };
		}) as Answer,
	});
	await press(JOIN);
	await goTo('/share/challenge/two?ref=mnpqrstuvw', challengePage('two'));
	assert.equal(find(JOIN).getAttribute('aria-disabled'), 'false');
	joined.answer();
	await settle();
	assert.deepEqual(starts, [['one', 'abcdefghjk']]);
	assert.deepEqual(moves, []);
});

const person = (id: string) => ({
	id,
	display_name: `Runner ${id}`,
	avatar_url: null,
	follower_count: 1,
	following_count: 1,
	viewer_follows: false,
	content_visible: true,
	profile_private: false,
});
const profileReads = {
	fetchPublicProfile: (async (id: string) => ({ profile: person(id), error: null })) as Answer,
	fetchPublicRunsByUser: async () => [],
	fetchFollowers: async () => ({ rows: [], next: null }),
	fetchFollowing: async () => ({ rows: [], next: null }),
	fetchProfileRunCounts: async () => ({ publicCount: 0 }),
};

test('/u/[id] keeps a slow answer about one runner off the next one', async () => {
	const slow = held<unknown>();
	await open('u/[id]', '/u/ann', {}, {
		...profileReads,
		fetchPublicProfile: ((id: string) =>
			id === 'ann' ? slow.promise : Promise.resolve({ profile: person(id), error: null })) as Answer,
	});
	await goTo('/u/bea', {});
	assert.match(find('h1').textContent ?? '', /Runner bea/);
	slow.answer({ profile: person('ann'), error: null });
	await settle();
	assert.match(find('h1').textContent ?? '', /Runner bea/);
});

test('/u/[id] does not carry a block, or the question about one, to the next runner', async () => {
	await open('u/[id]', '/u/ann', {}, {
		...profileReads,
		isBlockedByViewer: (async (id: string) => {
			if (id !== 'ann') throw new Error('down');
			return true;
		}) as Answer,
	});
	const block = () => find('button[title="profile.blockProfile"], button[title="profile.unblockProfile"]');
	assert.equal(block().getAttribute('aria-pressed'), 'true');
	await goTo('/u/bea', {});
	assert.equal(block().getAttribute('aria-pressed'), null, 'an unread block is not "not blocked"');
	find('[data-testid="profile-block-unknown"]');
	block().click();
	await settle();
	find('.confirm');
	await goTo('/u/cat', {});
	assert.equal(document.querySelector('.confirm'), null);
});

test('/u/[id] opens the next runner on Runs, and Back returns to the tab that was left', async () => {
	const tab = () => find('[data-testid="profile-tabs"] [aria-selected="true"]').textContent?.trim();
	await open('u/[id]', '/u/ann', {}, profileReads);
	const first = tab();
	const tabs = [...document.querySelectorAll<HTMLElement>('[data-testid="profile-tabs"] [role="tab"]')];
	const followers = tabs.find((t) => /tabFollowers/.test(t.textContent ?? ''));
	assert.ok(followers);
	followers.click();
	await settle();
	const left = tab();
	assert.notEqual(left, first);
	const kept = current.page?.snapshot?.capture();
	await goTo('/u/bea', {});
	assert.equal(tab(), first);
	await goTo('/u/ann', {});
	current.page?.snapshot?.restore(kept);
	await settle();
	assert.equal(tab(), left);
});

test('/races/[id] closes the import dialog of the race that was left', async () => {
	const race = (id: string) => ({ id, name: `Race ${id}`, race_date: '2026-01-01', distance_m: 42195, course: null });
	await open('races/[id]', '/races/one', { id: 'one' }, {
		fetchRaceListing: (async (id: string) => race(id)) as Answer,
		fetchRaceListingPhotos: async () => [],
		fetchMyRunsAtRace: async () => [],
		fetchMyPlansWithError: async () => ({ plans: [], error: null }),
	});
	await press('[data-testid="race-detail-import"]');
	assert.equal(find('.importing').textContent, 'Race one');
	await goTo('/races/two', { id: 'two' });
	assert.equal(document.querySelector('.importing'), null);
});
