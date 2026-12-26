/// The article page's text across a cold open and a download that fails
/// (decisions § 3411), on the real page and body store: rendered by Svelte's
/// server build, then hydrated in jsdom over that markup by the client build,
/// with two small guides standing in for the compiled `.md` files.
import { afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build, transformSync } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile, compileModule } from 'svelte/compiler';

const HERE = dirname(fileURLToPath(import.meta.url));
const LIB = resolve(HERE, '..');
const PAGE = resolve(HERE, '../../routes/learn/[slug]/+page.svelte');

const pass = '<script>let { children } = $props();</script>{@render children?.()}';
const guides = ['en', 'de'].map((locale) => ({
	slug: 'g',
	locale,
	title: `Title ${locale}`,
	description: 'd',
	category: 'gear',
	order: 1,
	updated: '2026-01-01',
}));

type Generate = 'client' | 'server';
const VIRTUAL: [RegExp, string, 'js' | 'svelte' | 'module'][] = [
	[/^virtual:learn-guide-bodies$/, 'export default { en: () => globalThis.fetchBodies("en"), de: () => globalThis.fetchBodies("de") };', 'js'],
	[/^test:body-(en|de)$/, '', 'svelte'],
	[/^\$app\/env$/, 'export const browser = typeof document !== "undefined";', 'js'],
	[
		/i18n\/store\.svelte\.ts$/,
		`let locale = $state('en'); let hydrating = $state(false);
		export const m = (key) => key;
		export const currentLocale = () => locale;
		export const structureLocale = () => (hydrating ? 'en' : locale);
		export const hydratesServerMarkup = () => hydrating;
		export function open(next, server) { locale = next; hydrating = server; }
		export function mounted() { hydrating = false; }`,
		'module',
	],
	[/(^|\/)guides(\.ts)?$/, `const all = ${JSON.stringify(guides)};
		export const getGuide = (slug, locale = 'en') => all.find((g) => g.slug === slug && g.locale === locale) ?? all[0];
		export const isEnglishFallback = () => false; export const listGuides = () => [all[0]]; export const readingMinutes = () => 2;`, 'js'],
	[/(LearnPage|LearnBreadcrumb|LearnCta|GuideCard|SectionHeader)\.svelte$/, pass, 'svelte'],
];

function svelteFor(generate: Generate) {
	const toJs = (source: string, filename: string) => compile(source, { generate, css: 'external', filename }).js.code;
	const moduleJs = (source: string, filename: string) => compileModule(source, { generate, filename }).js.code;
	return build({
		stdin: {
			contents: `
				export { ${generate === 'client' ? 'hydrate, mount, unmount, flushSync' : 'getAllContexts'} } from 'svelte';
				${generate === 'server' ? "export { render } from 'svelte/server';" : ''}
				export { default as Page } from ${JSON.stringify(PAGE)};
				export { default as en } from 'test:body-en';
				export { default as de } from 'test:body-de';
				export { openGuideBody } from ${JSON.stringify(resolve(HERE, 'bodies.svelte.ts'))};
				export { open, mounted } from 'i18n/store.svelte.ts';`,
			resolveDir: HERE,
		},
		bundle: true,
		format: 'esm',
		platform: generate === 'client' ? 'browser' : 'node',
		write: false,
		conditions: generate === 'client' ? ['browser'] : [],
		tsconfigRaw: {},
		plugins: [
			{
				name: 'svelte',
				setup(b) {
					for (const [i, [filter]] of VIRTUAL.entries()) {
						b.onResolve({ filter }, ({ path }) => ({ path: `${i}:${path.slice(path.lastIndexOf('/') + 1)}`, namespace: 'test' }));
					}
					b.onLoad({ filter: /.*/, namespace: 'test' }, ({ path }) => {
						const [, contents, kind] = VIRTUAL[Number(path.split(':')[0])];
						const body = /body-(en|de)$/.exec(path)?.[1];
						if (body) return { contents: toJs(`<h2>Heading ${body}</h2> <p>Text ${body}</p>`, `Body_${body}.svelte`), resolveDir: HERE };
						if (kind === 'js') return { contents, resolveDir: HERE };
						if (kind === 'module') return { contents: moduleJs(contents, 'store.svelte.js'), resolveDir: HERE };
						return { contents: toJs(contents, path.split(':')[1]), resolveDir: HERE };
					});
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({ contents: toJs(readFileSync(path, 'utf8'), path), resolveDir: dirname(path) }));
					b.onLoad({ filter: /\.svelte\.ts$/ }, ({ path }) => ({
						contents: moduleJs(transformSync(readFileSync(path, 'utf8'), { loader: 'ts', target: 'esnext' }).code, path),
						resolveDir: dirname(path),
					}));
				},
			},
		],
	});
}

type Component = unknown;
interface Shared {
	Page: Component;
	en: Component;
	de: Component;
	openGuideBody(slug: string): Promise<void>;
	open(locale: string, server: boolean): void;
	mounted(): void;
}
interface Client extends Shared {
	hydrate(c: Component, o: { target: Element; props: object }): object;
	mount(c: Component, o: { target: Element; props: object }): object;
	unmount(app: object): Promise<void>;
	flushSync(): void;
}
interface Server extends Shared {
	render(c: Component, o: { props: object }): { body: string };
}

const world = globalThis as unknown as { fetchBodies: (locale: string) => Promise<Record<string, Component>> };
const props = { data: { siteUrl: 'https://x', guide: guides[0], categoryId: 'gear' } };
let clientCode: string;
let served: string;
let runs = 0;
let client: Client;
let app: object | undefined;
let warnings: string[] = [];
const { warn } = console;

const load = async <T>(code: string): Promise<T> =>
	(await import(`data:text/javascript;base64,${Buffer.from(`${code}\n// ${runs++}`).toString('base64')}`)) as T;

before(async () => {
	const [server, browser] = await Promise.all([svelteFor('server'), svelteFor('client')]);
	clientCode = browser.outputFiles[0].text;
	const ssr = await load<Server>(server.outputFiles[0].text);
	world.fetchBodies = async (locale) => ({ g: ssr[locale as 'en' | 'de'] });
	await ssr.openGuideBody('g');
	served = ssr.render(ssr.Page, { props }).body;
});

afterEach(async () => {
	if (app) await client.unmount(app);
	app = undefined;
	console.warn = warn;
	if ('document' in globalThis) document.defaultView?.close();
});

/// Open the page in `locale`; `down` names the languages whose chunk fails.
async function visit(locale: string, down: Set<string>, how: 'cold' | 'navigation' = 'cold') {
	const { window } = new JSDOM(`<body><div id="app">${how === 'cold' ? served : ''}</div></body>`, {
		url: pathToFileURL('/learn/g').href,
		pretendToBeVisual: true,
	});
	const from = window as unknown as Record<string, unknown>;
	for (const name of ['window', 'document', 'location', 'Node', 'Element', 'HTMLElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'customElements']) {
		Object.defineProperty(globalThis, name, { value: name === 'window' ? window : from[name], configurable: true });
	}
	Object.defineProperty(globalThis, 'navigator', { value: { onLine: false }, configurable: true });
	document.elementFromPoint = () => null;
	warnings = [];
	console.warn = (...args: unknown[]) => void warnings.push(args.map(String).join(' '));
	client = await load<Client>(clientCode);
	const asked: string[] = [];
	world.fetchBodies = async (l) => {
		asked.push(l);
		if (down.has(l)) throw new Error('down');
		return { g: client[l as 'en' | 'de'] };
	};
	client.open(locale, how === 'cold');
	await client.openGuideBody('g');
	const target = document.getElementById('app')!;
	app = how === 'cold' ? client.hydrate(client.Page, { target, props }) : client.mount(client.Page, { target, props });
	client.flushSync();
	return asked;
}

const settle = () => new Promise<void>((done) => setTimeout(done, 5));
const prose = () => document.querySelector('.prose')?.textContent?.trim();
const title = () => document.querySelector('h1')?.textContent;
const failure = () => document.querySelector('[data-testid="guide-load-error"] span')?.textContent ?? null;
const hydrationWarnings = () => warnings.filter((w) => w.includes('hydration'));

test('the server writes the English guide and no failure or fallback markup', () => {
	assert.match(served, /<h2>Heading en<\/h2>/);
	assert.doesNotMatch(served, /guide-load-error|fallback-notice/);
});

test('an English cold open hydrates over the served text without replacing it', async () => {
	const asked = await visit('en', new Set());
	assert.deepEqual(asked, ['en']);
	assert.deepEqual(hydrationWarnings(), []);
	assert.equal(prose(), 'Heading en Text en');
	assert.equal(failure(), null);
});

test('a German cold open hydrates in English, then the title and text swap together on mount', async () => {
	const asked = await visit('de', new Set());
	assert.deepEqual([...asked].sort(), ['de', 'en']);
	assert.deepEqual(hydrationWarnings(), []);
	assert.deepEqual([title(), prose()], ['Title en', 'Heading en Text en']);
	client.mounted();
	client.flushSync();
	assert.deepEqual([title(), prose()], ['Title de', 'Heading de Text de']);
	assert.equal(failure(), null);
});

test('a navigation inside the app loads the language being read and no other', async () => {
	assert.deepEqual(await visit('de', new Set(), 'navigation'), ['de']);
	assert.deepEqual([title(), prose()], ['Title de', 'Heading de Text de']);
});

test('a cold open whose text cannot be downloaded keeps the text the server wrote', async () => {
	await visit('en', new Set(['en']));
	assert.notDeepEqual(hydrationWarnings(), [], 'Svelte no longer reports a replaced subtree, so the checks above prove nothing');
	assert.equal(prose(), 'Heading en Text en');
	client.mounted();
	client.flushSync();
	await settle();
	assert.equal(prose(), 'Heading en Text en');
	assert.equal(failure(), null);
});

test('a German reader whose language fails reads English, is told, and Retry brings German', async () => {
	const down = new Set(['de']);
	await visit('de', down);
	client.mounted();
	client.flushSync();
	assert.deepEqual([title(), prose(), failure()], ['Title en', 'Heading en Text en', 'learn.languageLoadFailed']);
	down.clear();
	document.querySelector<HTMLButtonElement>('[data-testid="guide-load-error"] button')!.click();
	await settle();
	client.flushSync();
	assert.deepEqual([title(), prose(), failure()], ['Title de', 'Heading de Text de', null]);
});

test('with nothing downloaded and nothing on screen, the page says so and Retry brings the guide', async () => {
	const down = new Set(['de', 'en']);
	await visit('de', down, 'navigation');
	assert.deepEqual([title(), failure()], ['Title de', 'learn.bodyLoadFailed']);
	const button = document.querySelector<HTMLButtonElement>('[data-testid="guide-load-error"] button')!;
	button.focus();
	button.click();
	await settle();
	client.flushSync();
	assert.equal(failure(), 'learn.bodyLoadFailed');
	down.clear();
	document.querySelector<HTMLButtonElement>('[data-testid="guide-load-error"] button')!.click();
	await settle();
	client.flushSync();
	assert.deepEqual([prose(), failure()], ['Heading de Text de', null]);
	assert.equal(document.activeElement?.tagName, 'H1');
});
