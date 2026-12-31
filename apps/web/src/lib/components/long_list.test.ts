/// A list of thousands of rows (decisions § 3511), on the real component
/// compiled for the browser and mounted in jsdom.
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
	import LongList from './LongList.svelte';
	let { groups, pinned = [] } = $props();
	let now = $state(0);
	let fresh = $state.raw(null);
	globalThis.setNow = (n) => (now = n);
	globalThis.setGroups = (g) => (fresh = g);
</script>
<main id="main-content">
	<LongList groups={fresh ?? groups} label="On course" searchLabel="Search" keyOf={(r) => r.id} textOf={(r) => r.name} isPinned={(r) => pinned.includes(r.id)} testid="t">
		{#snippet group(g, rows, tools)}
			<h3>{g.key}</h3>
			<ol data-group={g.key}>
				{#each rows as { item, index, held } (item.id)}
					<li id={item.id} class={{ held }} {@attach tools.track(item.id)}>{index + 1} {item.name} {tools.onScreen(item.id) ? now : 'off'}</li>
				{/each}
			</ol>
		{/snippet}
	</LongList>
</main>
`;

interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

class FakeObserver {
	static last: FakeObserver | undefined;
	static made = 0;
	static observed = 0;
	readonly seen = new Set<Element>();
	readonly #tell: (entries: { target: Element; isIntersecting: boolean }[]) => void;
	constructor(tell: (entries: { target: Element; isIntersecting: boolean }[]) => void) {
		this.#tell = tell;
		FakeObserver.last = this;
		FakeObserver.made++;
	}
	observe(el: Element) {
		FakeObserver.observed++;
		this.seen.add(el);
	}
	unobserve(el: Element) {
		this.seen.delete(el);
	}
	disconnect() {
		this.seen.clear();
	}
	say(target: Element, isIntersecting: boolean) {
		this.#tell([{ target, isIntersecting }]);
	}
}

const world = globalThis as unknown as {
	setNow(n: number): void;
	setGroups(groups: unknown): void;
	IntersectionObserver: unknown;
};
let bundle: Bundle;
let app: object | undefined;
const settle = () => new Promise<void>((done) => setTimeout(done, 5));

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
					b.onResolve({ filter: /i18n\/store\.svelte\.ts$/ }, () => ({ path: 'store', namespace: 'stub' }));
					b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({
						contents: "export const m = (key, args) => [key, ...Object.values(args ?? {})].join(' '); export const currentLocale = () => 'en';",
					}));
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte\.ts$/ }, ({ path }) => ({ contents: svelteModuleJs(path), resolveDir: dirname(path) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({ contents: toJs(readFileSync(path, 'utf8'), path), resolveDir: dirname(path) }));
				},
			},
		],
	});

	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/page', pretendToBeVisual: true });
	const names = ['window', 'document', 'location', 'navigator', 'Node', 'Element', 'HTMLElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'customElements'];
	const from = window as unknown as Record<string, unknown>;
	for (const name of names) {
		Object.defineProperty(globalThis, name, { value: name === 'window' ? window : from[name], configurable: true });
	}
	document.elementFromPoint = () => null;
	world.IntersectionObserver = FakeObserver;
	bundle = (await import(`data:text/javascript;base64,${Buffer.from(built.outputFiles[0].text).toString('base64')}`)) as Bundle;
});

afterEach(async () => {
	if (app) await bundle.unmount(app);
	app = undefined;
	FakeObserver.last = undefined;
	FakeObserver.made = 0;
	FakeObserver.observed = 0;
	world.setGroups(null);
});

after(() => document.defaultView?.close());

const runners = (n: number, prefix = 'r') =>
	Array.from({ length: n }, (_, i) => ({ id: `${prefix}${i + 1}`, name: `Runner ${prefix}${i + 1}` }));

function open(props: Record<string, unknown>) {
	app = bundle.mount(bundle.Page, { target: document.body, props });
	return settle();
}

const rows = () => [...document.querySelectorAll('li')];
const part = (name: string) => document.querySelector<HTMLElement>(`[data-testid="t-${name}"]`);

async function type(value: string) {
	const field = part('search') as HTMLInputElement;
	field.value = value;
	field.dispatchEvent(new Event('input', { bubbles: true }));
	await settle();
}

async function pressMore() {
	const more = part('more');
	assert.ok(more);
	more.focus();
	more.click();
	await settle();
}

test('a list of a hundred gets no search, no count and no button', async () => {
	await open({ groups: [{ key: 'a', items: runners(100) }] });
	assert.equal(rows().length, 100);
	for (const name of ['search', 'count', 'more']) assert.equal(part(name), null, name);
});

test('a field of 5,000 draws a hundred rows, and each press doubles them', async () => {
	await open({ groups: [{ key: 'a', items: runners(5000) }] });
	assert.equal(rows().length, 100);
	assert.match(part('count')?.textContent ?? '', /100 5,000/);
	await pressMore();
	assert.equal(rows().length, 200);
	assert.equal(document.activeElement, part('more'), 'the button is still there and keeps focus');
	assert.match(document.querySelector('[role="status"]')?.textContent ?? '', /200 5,000/);
});

test('the press that draws the last rows lands on the first of them', async () => {
	await open({ groups: [{ key: 'a', items: runners(130) }] });
	await pressMore();
	assert.equal(rows().length, 130);
	assert.equal(part('more'), null);
	assert.equal(document.activeElement?.id, 'r101');
});

test('a pinned runner far down is drawn with their place', async () => {
	await open({ groups: [{ key: 'a', items: runners(5000) }], pinned: ['r3412'] });
	assert.equal(rows().length, 101);
	assert.match(rows()[100].textContent ?? '', /^3412 Runner r3412/);
	assert.ok(rows()[100].classList.contains('held'));
});

test('a search reaches a runner who is not drawn, keeps their place, and clears', async () => {
	await open({ groups: [{ key: 'a', items: runners(5000) }] });
	await type('r4321');
	assert.deepEqual(rows().map((r) => r.id), ['r4321']);
	assert.match(rows()[0].textContent ?? '', /^4321 /);
	await type('nobody at all');
	assert.equal(rows().length, 0);
	assert.ok(part('none'));
	await type('');
	assert.equal(rows().length, 100);
});

test('groups are cut apart, and a match under a heading keeps the heading', async () => {
	await open({
		groups: [
			{ key: 'a', items: runners(150, 'a') },
			{ key: 'a-late', under: 'a', items: runners(3, 'x') },
			{ key: 'b', items: runners(5, 'b') },
		],
	});
	assert.equal(rows().length, 108);
	await type('x2');
	assert.deepEqual([...document.querySelectorAll('h3')].map((h) => h.textContent), ['a', 'a-late']);
	assert.deepEqual(rows().map((r) => r.id), ['x2']);
});

test('only a row on the screen follows the clock, and one observer watches them all', async () => {
	await open({ groups: [{ key: 'a', items: runners(120) }] });
	const watcher = FakeObserver.last;
	assert.ok(watcher);
	assert.equal(FakeObserver.made, 1);
	assert.equal(watcher.seen.size, 100);
	const [first, second] = rows();
	watcher.say(second, false);
	world.setNow(7);
	await settle();
	assert.match(first.textContent ?? '', / 7$/);
	assert.match(second.textContent ?? '', / off$/);
	watcher.say(second, true);
	await settle();
	assert.match(second.textContent ?? '', / 7$/);
});

test('a refresh with the same runners leaves every row watched as it was', async () => {
	await open({ groups: [{ key: 'a', items: runners(120) }] });
	const watcher = FakeObserver.last;
	assert.ok(watcher);
	const second = rows()[1];
	watcher.say(second, false);
	await settle();
	const observed = FakeObserver.observed;
	world.setGroups([{ key: 'a', items: runners(120) }]);
	world.setNow(9);
	await settle();
	assert.equal(FakeObserver.observed, observed);
	assert.equal(rows()[1], second);
	assert.match(second.textContent ?? '', / off$/);
});

test('a row that is no longer drawn is no longer watched', async () => {
	await open({ groups: [{ key: 'a', items: runners(120) }] });
	await type('r7');
	assert.equal(FakeObserver.last?.seen.size, rows().length);
});

const src = (path: string) => readFileSync(resolve(LIB, '../routes', path), 'utf8');

test('the live race page and the public results draw every list through LongList', () => {
	const live = src('live/event/[id]/[instance]/+page.svelte');
	assert.equal(live.match(/<LongList\b/g)?.length, 3, 'on course, finished, did not finish');
	assert.equal(live.match(/\{#each rows as /g)?.length, 3);
	assert.doesNotMatch(live, /\{#each (?:board\.|dnfResults|finishedResults|pings)/);
	assert.match(live, /onScreen \? nowTick : offScreenTick/);
	assert.match(live, /textOf=\{\(p\) => nameFor\(p\.user_id\)\}/, 'the search reads the name shown, never one that is withheld');
	const results = src('share/event/[id]/results/+page.svelte');
	assert.match(results, /<LongList\b/);
	assert.doesNotMatch(results, /\{#each board as/);
});

test('the event page draws its result boards through LongList and keeps the rows in hand', () => {
	const page = src('clubs/[slug]/events/[id]/+page.svelte');
	assert.equal(page.match(/<LongList\b/g)?.length, 1);
	assert.doesNotMatch(page, /\{#each (?:resultBoards|board\.|results\b)/);
	assert.match(page, /textOf=\{resultName\}/);
	assert.match(page, /isPinned=\{keepsRow\}/);
	const keeps = page.slice(page.indexOf('const keepsRow ='), page.indexOf('function timeSplit('));
	for (const kept of ['r.user_id === myUserId', 'r.id === editingResult?.id', 'r.id === handledResult', "myClaims.get(r.id) === 'pending'"]) {
		assert.ok(keeps.includes(kept), kept);
	}
	for (const name of ['claimResult', 'handleApprove', 'handleApproveById', 'saveEditResult', 'closeEditResult']) {
		const from = page.indexOf(`function ${name}(`);
		assert.notEqual(from, -1, name);
		assert.match(page.slice(from, page.indexOf('\n\t}', from)), /handledResult = /, name);
	}
});
