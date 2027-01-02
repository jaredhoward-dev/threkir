/// What the Coach's plan-edit card offers when the plan's own coach could not
/// be read (decisions § 3461): the real component in jsdom, with the reads and
/// writes answered here.
import { after, afterEach, before, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';
import { svelteModuleJs } from './svelte_module_fixture.ts';
import { fixture, TODAY } from '../training/plan_edit/test_fixture.ts';

const HERE = dirname(fileURLToPath(import.meta.url));
const LIB = resolve(HERE, '..');

const DATA = [
	'applyAiPlanEdits',
	'fetchMyPlansWithError',
	'fetchPlan',
	'fetchPlanReviewCoach',
	'fetchPrecedingPlan',
	'fetchRuns',
	'proposePlanChange',
]
	.map((name) => `export const ${name} = (...args) => globalThis.answers.${name}(...args);`)
	.join('\n');

const STUBS: [RegExp, string][] = [
	[
		/i18n\/store\.svelte(?:\.ts)?$/,
		"export const m = (key, params) => (params ? key + JSON.stringify(params) : key); export const currentLocale = () => 'en';",
	],
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e);'],
	[/core\/data\.ts$/, DATA],
	[
		/training\/plan_edit_client\.ts$/,
		'export class PlanEditError extends Error {} export const requestPlanEdits = (...args) => globalThis.answers.requestPlanEdits(...args);',
	],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
];

type Answer = (...args: unknown[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Card: unknown;
}

const world = globalThis as unknown as { answers: Record<string, Answer> };
let bundle: Bundle;
let app: object | undefined;
const settle = () => new Promise<void>((done) => setTimeout(done, 20));

before(async () => {
	const toJs = (source: string, filename: string) =>
		compile(source, { generate: 'client', css: 'external', filename }).js.code;
	const built = await build({
		stdin: {
			contents: "export { mount, unmount } from 'svelte';\nexport { default as Card } from './CoachPlanEditCard.svelte';",
			resolveDir: HERE,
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
					b.onLoad({ filter: /\.svelte$/ }, ({ path }) => ({ contents: toJs(readFileSync(path, 'utf8'), path), resolveDir: dirname(path) }));
				},
			},
		],
	});

	const { window } = new JSDOM('<body></body>', { url: 'http://localhost/messages/coach', pretendToBeVisual: true });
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

const testid = (id: string) => document.querySelector<HTMLElement>(`[data-testid="coach-plan-edit-${id}"]`);
const apply = () => testid('apply')!;
const retry = () => testid('coach-unread')?.querySelector('button') ?? null;
const press = (button: HTMLElement | null) => {
	assert.ok(button, 'the button is not on the card');
	button.focus();
	button.click();
	return settle();
};
const unread = async () => {
	throw new Error('offline');
};

/// The card with a proposal that only makes one week easier, so nothing but the
/// coach stands between it and Apply.
async function open(fetchPlanReviewCoach: Answer) {
	const sent: { applied: unknown[][]; proposed: unknown[][] } = { applied: [], proposed: [] };
	const snapshot = fixture();
	const plan = { id: 'plan-1', name: 'Half', status: 'active', is_template: false, ...snapshot.plan };
	world.answers = {
		requestPlanEdits: async () => ({ ops: [{ op: 'scale_week', weekIndex: 1, factor: 0.9 }], dropped: 0, notes: [] }),
		fetchPlan: async () => ({ plan, weeks: snapshot.weeks, workouts: snapshot.workouts, error: null }),
		fetchMyPlansWithError: async () => ({ plans: [plan], error: null }),
		fetchPrecedingPlan: async () => null,
		fetchRuns: async () => [],
		fetchPlanReviewCoach,
		applyAiPlanEdits: async (...args) => void sent.applied.push(args),
		proposePlanChange: async (...args) => void sent.proposed.push(args),
	};
	app = bundle.mount(bundle.Card, { target: document.body, props: { planId: 'plan-1', request: 'easier', auto: true } });
	await settle();
	return sent;
}

beforeEach((t) => {
	const ctx = t as import('node:test').TestContext;
	ctx.mock.timers.enable({ apis: ['Date'], now: new Date(`${TODAY}T12:00:00`).getTime() });
	ctx.mock.method(console, 'error', () => {});
});

test('a plan with no coach offers Apply and says nothing about one', async () => {
	const sent = await open(async () => null);
	assert.equal(testid('coach-unread'), null);
	assert.equal(testid('send'), null);
	assert.equal(apply().textContent?.trim(), 'coachChat.planEditApply');
	await press(apply());
	assert.equal(sent.applied.length, 1);
});

test('an unread coach is said with Retry, and applying is the runner’s own choice', async () => {
	const sent = await open(unread);
	assert.equal(testid('coach-unread')?.getAttribute('role'), 'alert');
	assert.ok(testid('coach-unread')?.textContent?.includes('planChange.coachUnread'));
	assert.equal(testid('send'), null);
	assert.equal(apply().textContent?.trim(), 'planChange.applyAnyway');
	assert.ok(apply().classList.contains('btn-outline'), 'not the card’s main button');
	await press(apply());
	assert.equal(sent.applied.length, 1);
	assert.equal(sent.proposed.length, 0);
});

test('Apply waits while the coach is read again, and Retry keeps focus when it fails', async () => {
	const sent = await open(unread);
	let answer: (e: Error) => void = () => {};
	world.answers.fetchPlanReviewCoach = () => new Promise((_, reject) => (answer = reject));
	await press(retry());
	assert.equal(apply().getAttribute('aria-disabled'), 'true');
	apply().click();
	await settle();
	assert.equal(sent.applied.length, 0);
	answer(new Error('offline'));
	await settle();
	assert.ok(retry());
	assert.equal(document.activeElement, retry());
	assert.equal(apply().getAttribute('aria-disabled'), 'false');
});

test('a coach found by Retry gets the change, and focus lands on sending it', async () => {
	const sent = await open(unread);
	world.answers.fetchPlanReviewCoach = async () => ({ coachId: 'coach-1', name: 'Ana' });
	await press(retry());
	assert.equal(testid('coach-unread'), null);
	assert.ok(testid('coach-hint'));
	assert.equal(document.activeElement, testid('send'));
	await press(testid('send'));
	assert.equal(sent.proposed.length, 1);
	assert.equal(sent.applied.length, 0);
	assert.ok(testid('sent')?.querySelector('a[href="/messages/coach-1"]'));
});

test('no coach found by Retry leaves the plain Apply', async () => {
	await open(unread);
	world.answers.fetchPlanReviewCoach = async () => null;
	await press(retry());
	assert.equal(testid('coach-unread'), null);
	assert.equal(apply().textContent?.trim(), 'coachChat.planEditApply');
	assert.equal(document.activeElement, apply());
});
