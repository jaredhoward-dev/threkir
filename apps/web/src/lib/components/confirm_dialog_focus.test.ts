/// Where focus is after a confirm (WCAG 2.4.3, decisions § 3385), on the real
/// ConfirmDialog and Modal compiled for the browser and mounted in jsdom.
/// jsdom lays nothing out, so each element's place on the page is made up here.
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';

const HERE = dirname(fileURLToPath(import.meta.url));
const LIB = resolve(HERE, '..');

const PAGE = `
<script>
	import ConfirmDialog from './ConfirmDialog.svelte';
	let { act, returnFocus } = $props();
	let open = $state(false);
	let busy = $state(false);
	let rows = $state(['a', 'b']);
	const page = {
		close: () => (open = false),
		busy: (on) => (busy = on),
		remove: () => (rows = rows.filter((r) => r !== 'a')),
	};
</script>
<main id="main-content">
	<h1>Title</h1>
	<h2 id="near">Near</h2>
	<p id="named">Named</p>
	{#each rows as row (row)}
		<button id="open-{row}" disabled={busy} onclick={() => (open = true)}>{row}</button>
	{/each}
</main>
<ConfirmDialog {open} title="T" message="M" confirmLabel="Yes" cancelLabel="No" {returnFocus}
	onconfirm={() => act(page)} oncancel={page.close} />
`;

interface Page {
	close(): void;
	busy(on: boolean): void;
	remove(): void;
}
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

let bundle: Bundle;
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
					b.onResolve({ filter: /i18n\/store\.svelte\.ts$/ }, () => ({ path: 'i18n', namespace: 'i18n' }));
					b.onLoad({ filter: /.*/, namespace: 'i18n' }, () => ({ contents: 'export const m = (key) => key;' }));
					b.onResolve({ filter: /^#lib\// }, ({ path }) => ({ path: resolve(LIB, path.slice('#lib/'.length)) }));
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({ contents: toJs(readFileSync(path, 'utf8'), path), resolveDir: dirname(path) }));
				},
			},
		],
	});

	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/page', pretendToBeVisual: true });
	const names = ['window', 'document', 'location', 'navigator', 'Node', 'Element', 'HTMLElement', 'Text', 'Comment', 'Event', 'customElements'];
	const from = window as unknown as Record<string, unknown>;
	for (const name of names) {
		Object.defineProperty(globalThis, name, { value: name === 'window' ? window : from[name], configurable: true });
	}
	Element.prototype.getBoundingClientRect = function (this: Element) {
		const y = this.tagName === 'H1' ? -500 : this.id === 'near' ? 100 : 130;
		return { top: y - 10, bottom: y + 10, left: 0, right: 100 } as DOMRect;
	};
	document.elementFromPoint = (_x, y) => (y === 100 ? document.querySelector('#near') : null);
	bundle = (await import(`data:text/javascript;base64,${Buffer.from(built.outputFiles[0].text).toString('base64')}`)) as Bundle;
});

after(() => document.defaultView?.close());

/// Opens the dialog from row a's button, presses its [press] button twice, and
/// says what holds focus while the action runs and once it has finished.
async function focusThrough(
	act: (page: Page, work: Promise<void>) => Promise<void>,
	{ press = 'Yes', returnFocus }: { press?: string; returnFocus?: string } = {},
) {
	let finish = () => {};
	const work = new Promise<void>((done) => (finish = done));
	let runs = 0;
	const props = { returnFocus, act: (page: Page) => (runs++, act(page, work)) };
	const app = bundle.mount(bundle.Page, { target: document.body, props });
	const holder = () => {
		const held = document.activeElement;
		return held === document.body ? 'nowhere' : held?.id || held?.textContent?.trim();
	};
	const opener = document.querySelector<HTMLElement>('#open-a');
	opener?.focus();
	opener?.click();
	await settle();
	const button = [...document.querySelectorAll<HTMLElement>('.actions button')].find((b) => b.textContent?.trim() === press);
	button?.focus();
	button?.click();
	button?.click();
	await settle();
	const during = holder();
	finish();
	await settle();
	const result = { during, after: holder(), runs };
	await bundle.unmount(app);
	return result;
}

test('an action that closes the dialog first and removes the opener later lands beside where it was', async () => {
	const result = await focusThrough(async (page, work) => {
		page.close();
		await work;
		page.remove();
	});
	assert.deepEqual(result, { during: 'open-a', after: 'near', runs: 1 });
});

test('a dialog held open keeps focus on its button, then lands beside where the opener was', async () => {
	const result = await focusThrough(async (page, work) => {
		page.busy(true);
		await work;
		page.busy(false);
		page.close();
		page.remove();
	});
	assert.deepEqual(result, { during: 'Yes', after: 'near', runs: 1 });
});

test('returnFocus names the landing', async () => {
	const result = await focusThrough(
		async (page, work) => {
			await work;
			page.close();
			page.remove();
		},
		{ returnFocus: '#named' },
	);
	assert.deepEqual(result, { during: 'Yes', after: 'named', runs: 1 });
});

test('an opener that stays gets focus back, returnFocus or not', async () => {
	for (const returnFocus of [undefined, '#named']) {
		const result = await focusThrough(
			async (page, work) => {
				page.busy(true);
				await work;
				page.busy(false);
				page.close();
			},
			{ returnFocus },
		);
		assert.deepEqual(result, { during: 'Yes', after: 'open-a', runs: 1 });
	}
});

test('a dialog left open by its action keeps focus on the pressed button', async () => {
	const result = await focusThrough((_page, work) => work);
	assert.deepEqual(result, { during: 'Yes', after: 'Yes', runs: 1 });
});

test('Cancel runs nothing and gives focus back', async () => {
	const result = await focusThrough(async () => {}, { press: 'No' });
	assert.deepEqual(result, { during: 'open-a', after: 'open-a', runs: 0 });
});
