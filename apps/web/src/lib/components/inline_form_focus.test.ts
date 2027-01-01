/// Where focus is when a form opens in the place of the button that opened it,
/// and while a request runs beside it (WCAG 2.4.3, decisions § 3401), on the
/// real components compiled for the browser and mounted in jsdom, with their
/// reads and writes answered here.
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
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import OverlayIconButton from './OverlayIconButton.svelte';
	import CaptionEditForm from './CaptionEditForm.svelte';
	import ConnectorLevelPicker from './ConnectorLevelPicker.svelte';
	import GroupPeoplePicker from './GroupPeoplePicker.svelte';
	import ListRow from './ListRow.svelte';
	import RunSocial from './RunSocial.svelte';
	let { show, onSave } = $props();
	let editing = $state(false);
	let inviting = $state(false);
	let selected = $state([]);
	let level = $state('read');
	let busy = $state(false);
	let on = $state(false);
</script>
<main id="main-content">
	{#if show === 'caption'}
		<figure>
			{#if editing}
				<CaptionEditForm initial="old" placeholder="" ariaLabel="caption" saveLabel="Save" cancelLabel="Cancel" {onSave} onClose={() => (editing = false)} />
			{/if}
			<div class="tile-actions">
				{#if !editing}
					<OverlayIconButton icon="edit" label="Edit" onclick={handsFocus(() => (editing = true), '.caption-edit input')} />
				{/if}
			</div>
		</figure>
	{:else if show === 'people'}
		{#if inviting}
			<GroupPeoplePicker bind:selected max={5} />
		{:else}
			<button id="invite" onclick={handsFocus(() => (inviting = true), '[data-testid="group-people-picker"]')}>Invite</button>
		{/if}
	{:else if show === 'level'}
		<ConnectorLevelPicker value={level} disabled={busy} onpick={(next) => { level = next; busy = true; }} />
	{:else if show === 'row'}
		<ListRow kind="toggle" title="Private" bind:checked={on} {busy} onchange={() => (busy = true)} />
	{:else}
		<RunSocial runId="r" runOwnerId="owner" />
	{/if}
</main>
`;

const DATA = `
export const REACTION_ICONS = {};
const answer = (name) => (...args) => globalThis.answers[name]?.(...args);
${[
	'fetchKudosForRunWithError',
	'giveKudos',
	'rescindKudos',
	'fetchRunCommentsWithError',
	'postRunComment',
	'deleteRunComment',
	'fetchRunReactionSummary',
	'addRunReaction',
	'removeRunReaction',
	'fetchRunCommentLikeSummary',
	'likeRunComment',
	'unlikeRunComment',
	'resolveMentionHandles',
	'searchPeople',
	'fetchFollowGraph',
]
	.map((name) => `export const ${name} = answer('${name}');`)
	.join('\n')}
`;

const STUBS: [RegExp, string][] = [
	[/i18n\/store\.svelte\.ts$/, "export const m = (key) => key; export const currentLocale = () => 'en';"],
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e);'],
	[/core\/data\.ts$/, DATA],
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loggedIn: true };"],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
	[/stores\/undo\.svelte\.ts$/, 'export const deferDestructive = () => {};'],
	[/ReportDialog\.svelte$/, 'export default () => {};'],
];

type Answer = (...args: unknown[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

const world = globalThis as unknown as { answers: Record<string, Answer> };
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
	const names = ['window', 'document', 'location', 'navigator', 'Node', 'Element', 'HTMLElement', 'HTMLMediaElement', 'Text', 'Comment', 'Event', 'customElements'];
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

function open(props: Record<string, unknown>, answers: Record<string, Answer> = {}) {
	world.answers = answers;
	app = bundle.mount(bundle.Page, { target: document.body, props });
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
	assert.ok(held === document.querySelector(selector), `focus is on <${held?.tagName.toLowerCase()} class="${held?.className}">, not ${selector}`);
}

function held<T>() {
	let answer!: (value: T) => void;
	const promise = new Promise<T>((done) => (answer = done));
	return { promise, answer };
}

test('a caption opens with focus in its field, and Cancel gives it back to Edit', async () => {
	await open({ show: 'caption', onSave: async () => true });
	await press('.tile-actions button');
	holds('.caption-edit input');
	await press('.caption-edit button[type="button"]');
	holds('.tile-actions button');
});

test('saving a caption keeps focus on Save, sends it once, then gives focus back to Edit', async () => {
	const stored = held<boolean>();
	let saves = 0;
	await open({ show: 'caption', onSave: () => (saves++, stored.promise) });
	await press('.tile-actions button');
	await press('.caption-edit button[type="submit"]');
	await press('.caption-edit button[type="submit"]');
	holds('.caption-edit button[type="submit"]');
	assert.equal(saves, 1);
	stored.answer(true);
	await settle();
	holds('.tile-actions button');
});

const graph = {
	followers: [{ id: 'a', display_name: 'Ann', avatar_url: null }],
	following: [{ id: 'a', display_name: 'Ann', avatar_url: null }],
};

test('the people picker holds focus while it reads, then its search field takes it', async () => {
	const read = held<unknown>();
	await open({ show: 'people' }, { fetchFollowGraph: () => read.promise });
	await press('#invite');
	holds('[data-testid="group-people-picker"]');
	read.answer(graph);
	await settle();
	holds('[data-testid="group-people-search"]');
});

test('a people picker that cannot be read puts focus on Retry', async () => {
	await open({ show: 'people' }, { fetchFollowGraph: async () => { await settle(); throw new Error('down'); } });
	await press('#invite');
	await settle();
	await settle();
	holds('[data-testid="group-people-picker"] [role="alert"] button');
});

test('a level being saved keeps focus and refuses another pick', async () => {
	await open({ show: 'level' });
	const [, second, third] = document.querySelectorAll<HTMLInputElement>('fieldset input');
	assert.ok(second && third);
	second.focus();
	second.click();
	await settle();
	assert.ok(second.checked && document.activeElement === second);
	third.focus();
	third.click();
	await settle();
	assert.ok(second.checked && !third.checked && document.activeElement === third);
});

test('a settings switch being saved keeps focus and refuses a second flip (decisions § 3429)', async () => {
	await open({ show: 'row' });
	await press('.lr-switch');
	const row = find('.lr-switch') as HTMLInputElement;
	assert.ok(row.checked && row.getAttribute('aria-disabled') === 'true');
	holds('.lr-switch');
	row.click();
	await settle();
	assert.ok(row.checked);
	holds('.lr-switch');
});

const comment = { id: 'c1', author_id: 'other', body: 'hi', created_at: '2026-01-01T00:00:00Z', parent_comment_id: null, author: { display_name: 'Ann', avatar_url: null } };
const kudos = { kudos: { count: 0, viewer_has_kudos: false }, error: null };

function social(comments: Answer): Record<string, Answer> {
	return {
		fetchKudosForRunWithError: async () => kudos,
		fetchRunCommentsWithError: comments,
		postRunComment: async () => {},
		fetchRunReactionSummary: async () => ({ rows: [], error: null }),
		fetchRunCommentLikeSummary: async () => ({ likes: new Map(), error: null }),
		resolveMentionHandles: async () => new Map(),
	};
}

function type(selector: string, text: string) {
	const field = find(selector) as HTMLInputElement;
	field.value = text;
	field.dispatchEvent(new Event('input', { bubbles: true }));
	return settle();
}

test('a comment posted under the load-failed banner keeps focus on Post while the list is read again', async () => {
	const second = held<unknown>();
	const answers = [async () => ({ comments: [], error: new Error('down') }), () => second.promise];
	await open({ show: 'social' }, social(() => answers.shift()?.()));
	find('[data-testid="run-social-error"]');
	await type('.composer textarea', 'well run');
	await press('.composer button[type="submit"]');
	holds('.composer button[type="submit"]');
	find('[data-testid="run-social-error"]');
	second.answer({ comments: [comment], error: null });
	await settle();
	holds('.composer button[type="submit"]');
	assert.equal(document.querySelector('[data-testid="run-social-error"]'), null);
	find('article.comment');
});

test('a reply whose list cannot be read again puts focus on Retry', async () => {
	const answers = [async () => ({ comments: [comment], error: null }), async () => { await settle(); return { comments: [], error: new Error('down') }; }];
	await open({ show: 'social' }, social(() => answers.shift()?.()));
	await press('[data-reply="c1"]');
	await type('.reply-form input', 'thanks');
	await press('.reply-form button[type="submit"]');
	await settle();
	await settle();
	holds('[data-testid="run-social-error"] button');
});

test('kudos and comments that were not read are not counted', async () => {
	const answers = [async () => ({ comments: [], error: { message: 'offline' } }), loaded];
	await open({ show: 'social' }, social(() => answers.shift()?.()));
	assert.equal(document.querySelector('.kudos-count'), null);
	assert.equal(document.querySelector('[data-testid="run-comment-count"]'), null);
	await press('[data-testid="run-social-error"] button');
	find('.kudos-count');
	find('[data-testid="run-comment-count"]');
});

const morgan = { id: 'm1', display_name: 'Morgan', avatar_url: null, handle: 'morgan' };
const loaded = async () => ({ comments: [comment], error: null });

test('a mention search that fails says so in a live region that was already there, and Retry searches again', async () => {
	const searches: (() => Promise<unknown>)[] = [
		async () => { throw new Error('block list unread'); },
		async () => [morgan],
	];
	let asked = 0;
	const logged = console.error;
	console.error = () => {};
	try {
		await open({ show: 'social' }, { ...social(loaded), searchPeople: () => (asked++, searches.shift()?.()) });
		const region = find('.composer [data-testid="mention-failed"] [role="status"]');
		assert.equal(region.getAttribute('aria-live'), 'polite');
		assert.equal(region.textContent, '');
		assert.equal(document.querySelector('.composer .mention-retry'), null);

		await type('.composer textarea', 'see you @mo');
		assert.ok(region.isConnected, 'the region that announces is the one mounted before the failure');
		assert.equal(region.textContent, 'runSocial.mentionSearchFailed');
		assert.equal(document.querySelector('[data-testid="mention-suggestions"]'), null);
		const retry = find('.composer .mention-retry');
		assert.equal(retry.tagName, 'BUTTON');
		assert.equal(retry.textContent, 'runSocial.mentionRetry');
		assert.ok(!region.contains(retry), 'Retry is not read out as part of the announcement');

		await press('.composer .mention-retry');
		assert.equal(asked, 2);
		assert.equal(region.textContent, '');
		assert.equal(document.querySelector('.composer .mention-retry'), null);
		find('[data-testid="mention-suggestions"] button');
		holds('.composer textarea');
	} finally {
		console.error = logged;
	}
});

test('a failed mention search shows under the field it was typed in, and leaves with the mention', async () => {
	const logged = console.error;
	console.error = () => {};
	try {
		await open({ show: 'social' }, { ...social(loaded), searchPeople: async () => { throw new Error('down'); } });
		await press('[data-reply="c1"]');
		await type('.reply-form input', '@mo');
		assert.equal(find('.reply-form [role="status"]').textContent, 'runSocial.mentionSearchFailed');
		assert.equal(find('.composer [role="status"]').textContent, '');
		await type('.reply-form input', 'no mention now');
		assert.equal(find('.reply-form [role="status"]').textContent, '');
		assert.equal(document.querySelector('.mention-retry'), null);
	} finally {
		console.error = logged;
	}
});

test('closing a reply box takes its failed mention search with it, so the next reply opens clean', async () => {
	let asked = 0;
	const logged = console.error;
	console.error = () => {};
	try {
		await open({ show: 'social' }, { ...social(loaded), searchPeople: async () => { asked++; throw new Error('down'); } });
		await press('[data-reply="c1"]');
		await type('.reply-form input', '@mo');
		find('.reply-form .mention-retry');
		await press('[data-reply="c1"]');
		assert.equal(document.querySelector('.reply-form'), null);
		await press('[data-reply="c1"]');
		assert.equal(find('.reply-form [role="status"]').textContent, '');
		assert.equal(document.querySelector('.mention-retry'), null);
		assert.equal(asked, 1);
	} finally {
		console.error = logged;
	}
});

test('a Retry that fails again takes the sentence out of the live region and puts it back, so it is announced again', async () => {
	const second = held<unknown>();
	const searches: (() => Promise<unknown>)[] = [async () => { throw new Error('down'); }, () => second.promise];
	const logged = console.error;
	console.error = () => {};
	try {
		await open({ show: 'social' }, { ...social(loaded), searchPeople: () => searches.shift()?.() });
		await type('.composer textarea', '@mo');
		const region = find('.composer [data-testid="mention-failed"] [role="status"]');
		assert.equal(region.textContent, 'runSocial.mentionSearchFailed');
		find('.composer .mention-retry').click();
		await settle();
		assert.equal(region.textContent, '');
		find('.composer .mention-retry');
		second.answer(Promise.reject(new Error('still down')));
		await settle();
		await settle();
		assert.ok(region.isConnected);
		assert.equal(region.textContent, 'runSocial.mentionSearchFailed');
		find('.composer .mention-retry');
	} finally {
		console.error = logged;
	}
});

test('the mention failure line is laid out in the flow, never over the Post or Reply button', () => {
	const source = readFileSync(new URL('./RunSocial.svelte', import.meta.url), 'utf8');
	const rules = [...source.matchAll(/\.mention-failed[^{]*\{([^}]*)\}/g)].map((rule) => rule[1] ?? '');
	assert.ok(rules.length > 0);
	for (const rule of rules) assert.doesNotMatch(rule, /position:\s*(?:absolute|fixed)/);
	assert.match(rules.join('\n'), /flex-wrap:\s*wrap/);
});

test('a mention search that fails after the picker closed shows nothing', async () => {
	const slow = held<unknown>();
	const logged = console.error;
	console.error = () => {};
	try {
		await open({ show: 'social' }, { ...social(loaded), searchPeople: () => slow.promise });
		await type('.composer textarea', '@mo');
		await type('.composer textarea', 'changed my mind');
		slow.answer(Promise.reject(new Error('down')));
		await settle();
		assert.equal(find('.composer [role="status"]').textContent, '');
		assert.equal(document.querySelector('.mention-retry'), null);
	} finally {
		console.error = logged;
	}
});
