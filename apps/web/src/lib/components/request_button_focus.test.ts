/// Where focus is while a button's own request runs, after it fails, and after
/// a row moves (WCAG 2.4.3, decisions § 3444), and that a second press sends
/// nothing twice: the real components in jsdom, with reads and writes answered
/// here.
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
	import CheckpointManager from './CheckpointManager.svelte';
	import ExerciseCataloguePicker from './ExerciseCataloguePicker.svelte';
	import FoodEntryEditor from './FoodEntryEditor.svelte';
	import FoodLogEditor from './FoodLogEditor.svelte';
	import GymSessionPage from '../../routes/gym/session/[routineId]/+page.svelte';
	import GymSessionRunner from './GymSessionRunner.svelte';
	import MealPlanEditor from './MealPlanEditor.svelte';
	import PlatePhotoLogger from './PlatePhotoLogger.svelte';
	import RunGearChips from './RunGearChips.svelte';
	let { show, props } = $props();
	const shown = { GymSessionPage, CheckpointManager, ExerciseCataloguePicker, FoodEntryEditor, FoodLogEditor, GymSessionRunner, MealPlanEditor, PlatePhotoLogger, RunGearChips };
	const Shown = $derived(shown[show]);
</script>
<main id="main-content"><Shown {...props} /></main>
`;

const DATA = `
const answer = (name) => (...args) => globalThis.answers[name]?.(...args);
export const gymEditServer = { save: (...args) => globalThis.answers.gymEditSave?.(...args), bringBack: (...args) => globalThis.answers.gymBringBack?.(...args) };
${[
	'fetchEventCheckpoints',
	'createEventCheckpoint',
	'updateEventCheckpoint',
	'deleteEventCheckpoint',
	'createCustomExercise',
	'updateFoodEntry',
	'createFoodEntry',
	'fetchFoodHistory',
	'createGymWorkout',
	'fetchGymSessionDraft',
	'fetchGymRoutineDetail',
	'fetchGymWorkoutWithSets',
	'fetchExerciseSetHistoryBatch',
	'closeGymDraft',
	'discardGymSession',
	'removeLiveGymWorkout',
	'updateNutritionPlan',
	'createNutritionPlan',
	'fetchRunGear',
	'fetchMyGear',
	'setRunGear',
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
	[/i18n\/error_copy\.ts$/, 'export const errorCopy = (e) => String(e?.message ?? e); export const loadFailedKey = (_, own) => own;'],
	[/core\/data\.ts$/, DATA],
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loggedIn: true, ready: async () => {} };"],
	[/core\/browser_storage\.ts$/, 'export const sessionStore = () => globalThis.tab;'],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
	[/settings\/moved_to_trash_toast\.ts$/, 'export const toastMovedToTrash = () => {};'],
	[/stores\/modality_visibility\.svelte\.ts$/, 'export const noteModalityData = () => {};'],
	[/exercise_demos\/use_library\.svelte\.ts$/, 'export const exerciseDemoLibrary = () => ({ current: null });'],
	[
		/format\/units\.svelte\.ts$/,
		"export const getUnit = () => 'km'; export const weightUnitLabel = () => 'kg'; export const weightInputValue = String; export const parseWeight = (v) => (v === '' || v == null ? null : Number(v));",
	],
	[
		/nutrition\/plate_photo_client\.ts$/,
		"export const requestPlateEstimate = (...args) => globalThis.answers.estimate(...args); export class PlatePhotoError extends Error {}",
	],
	[/^\$app\/navigation$/, 'export const beforeNavigate = () => {}; export const goto = async () => {};'],
	[/^\$app\/state$/, "export const page = { params: { routineId: 'r' } };"],
	[/^\$app\/env\/public$/, "export const PUBLIC_USDA_FDC_API_KEY = '';"],
	[/(?:MetricLabel|ExerciseDemoLink|HealthConsentNotice|ProUpsellLink|PageHeader)\.svelte$/, NOTHING],
];

type Answer = (...args: unknown[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

const tab = {
	data: new Map<string, string>(),
	getItem: (k: string) => tab.data.get(k) ?? null,
	setItem: (k: string, v: string) => void tab.data.set(k, v),
	removeItem: (k: string) => void tab.data.delete(k),
};
(globalThis as unknown as { tab: typeof tab }).tab = tab;

const world = globalThis as unknown as { answers: Record<string, Answer> };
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

function type(selector: string, value: string) {
	const field = find(selector) as HTMLInputElement;
	field.value = value;
	field.dispatchEvent(new Event('input', { bubbles: true }));
	return settle();
}

function holds(selector: string) {
	const held = document.activeElement;
	assert.ok(held === find(selector), `focus is on <${held?.tagName.toLowerCase()} class="${held?.className}">, not ${selector}`);
}

/// A write that is sent, pressed again while it is out, then fails.
function failing() {
	let calls = 0;
	let fail!: () => void;
	const answer = () => {
		calls++;
		return new Promise((_, reject) => (fail = () => reject(new Error('offline'))));
	};
	return { answer, calls: () => calls, fail: () => (fail(), settle()) };
}

async function keepsFocusAndSendsOnce(button: string, write: ReturnType<typeof failing>) {
	await press(button);
	holds(button);
	find(button).click();
	await settle();
	assert.equal(write.calls(), 1, 'the second press sends nothing');
	await write.fail();
	holds(button);
	await press(button);
	assert.equal(write.calls(), 2, 'after a failure the button works again');
}

const testid = (id: string) => `[data-testid="${id}"]`;
const step = (setIndex: number, restS: number | null = null) => ({
	exerciseName: 'Squat',
	exerciseKey: 'squat',
	setIndex,
	setType: 'working',
	targetRepsMin: 5,
	targetRepsMax: null,
	targetWeightKg: 60,
	targetPercent1rm: null,
	targetRpe: null,
	targetDurationS: null,
	targetDistanceM: null,
	restS,
});

const runner = (steps: unknown[], onfinish: Answer = () => {}) => ({
	routine: { id: 'r', title: 'Legs' },
	steps,
	onfinish,
	oncancel: () => {},
});

test('the session Finish keeps focus and is sent once, and a failed one can be sent again', async () => {
	const write = failing();
	await open('GymSessionRunner', runner([step(0)]), { createGymWorkout: write.answer, gymEditSave: write.answer });
	await press(testid('gym-step-complete'));
	const finish = testid('gym-session-finish-save');
	await press(finish);
	holds(finish);
	find(finish).click();
	await settle();
	assert.equal(write.calls(), 1);
	await write.fail();
	holds(finish);
	assert.ok(find(testid('gym-session-save-failed')));
	assert.match(find(testid('gym-session-finish')).textContent ?? '', /"done":1/, 'the logged set is still there');
	await press(finish);
	assert.equal(write.calls(), 2);
});

test('a Finish pressed again before the page changes writes nothing more', async () => {
	let writes = 0;
	let finished = 0;
	const answers = { createGymWorkout: async () => void writes++, gymEditSave: async () => void writes++ };
	await open('GymSessionRunner', runner([step(0)], () => finished++), answers);
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-finish-save'));
	await press(testid('gym-session-finish-save'));
	assert.equal(writes, 1);
	assert.equal(finished, 1);
});

test('a session reloaded before its first save was answered goes on as the same workout', async () => {
	const ids: unknown[] = [];
	const lost = async (input: unknown) => {
		ids.push((input as { id: string }).id);
		throw new Error('answer lost');
	};
	await open('GymSessionRunner', runner([step(0), step(1)]), { createGymWorkout: lost });
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-discard'));
	await press(testid('gym-leave-keep-draft'));
	const { keptFirstSave } = await import('#lib/gym/pending_first_save.ts');
	const pending = keptFirstSave('me', 'r', tab as unknown as Storage);
	assert.equal(pending?.id, ids[0]);

	await bundle.unmount(app!);
	const stored = { row: { ...pending!.created[0].row, last_modified_at: 'v1' }, sets: pending!.created[0].sets };
	const saves: unknown[][] = [];
	await open('GymSessionRunner', { ...runner([step(0), step(1)]), pending }, {
		createGymWorkout: lost,
		gymEditSave: async (...args) => {
			saves.push(args);
			return { status: args[1] ? 'saved' : 'changed', copy: stored, landed: [pending!.created[0].saveId] };
		},
	});
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-finish-save'));
	assert.deepEqual(new Set(saves.map((s) => s[0])), new Set(ids), 'one id, before the reload and after');
	assert.equal(ids.length, 1, 'a workout already stored is not made again');
	assert.equal((saves.at(-1)![3] as unknown[]).length, 2, 'with the set logged since');
	assert.equal(keptFirstSave('me', 'r', tab as unknown as Storage), null, 'answered, so there is nothing to take up');
});

test('the routine opens the kept session while it goes on, and starts afresh once it was finished elsewhere', async () => {
	const { keptFirstSave } = await import('#lib/gym/pending_first_save.ts');
	await open('GymSessionRunner', runner([step(0), step(1)]), { createGymWorkout: async () => Promise.reject(new Error('answer lost')) });
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-discard'));
	await press(testid('gym-leave-keep-draft'));
	const kept = tab.data.get('gym_first_save_me_r')!;
	const { created } = keptFirstSave('me', 'r', tab as unknown as Storage)!;
	await bundle.unmount(app!);

	const now = (metadata: object) => async () => ({ status: 'changed', copy: { row: { ...created[0].row, metadata }, sets: created[0].sets } });
	for (const [what, gymEditSave, taken, said] of [
		['open on the account', now(created[0].row.metadata as object), true, false],
		['deleted, or never stored', async () => ({ status: 'gone' }), true, true],
		['no answer', async () => Promise.reject(new Error('offline')), true, false],
		['an answer that never comes', () => new Promise(() => {}), true, false],
		['finished elsewhere', now({}), false, false],
	] as const) {
		tab.data.set('gym_first_save_me_r', kept);
		let asked = 0;
		let made = 0;
		const waits: (() => void)[] = [];
		const after = globalThis.setTimeout;
		globalThis.setTimeout = ((run: () => void, ms: number) => (ms === 3_000 ? waits.push(run) : after(run, ms))) as typeof setTimeout;
		try {
			await open('GymSessionPage', {}, {
				gymEditSave,
				createGymWorkout: async () => void made++,
				fetchGymSessionDraft: async () => (asked++, null),
				fetchGymRoutineDetail: async () => null,
			});
			await settle();
			assert.equal(waits.length, 1, what);
			waits[0]();
			await settle();
		} finally {
			globalThis.setTimeout = after;
		}
		assert.equal(document.querySelector(testid('gym-session-runner')) !== null, taken, what);
		assert.equal(document.querySelector(testid('gym-session-missing')) !== null, said, what);
		assert.equal(asked, taken ? 0 : 1, what);
		assert.equal(made, 0, `${what}: a reload writes nothing`);
		if (what !== 'open on the account') assert.equal(tab.data.has('gym_first_save_me_r'), taken, what);
		await bundle.unmount(app!);
	}
});

for (const held of [false, true]) {
	test(`a session missing from the account is said, and stored only for a set logged since (id held: ${held})`, async () => {
		const { keptFirstSave } = await import('#lib/gym/pending_first_save.ts');
		const { draftMetadata } = await import('#lib/gym/gym_session_draft.ts');
		const steps = [step(0), step(1), step(2)];
		await open('GymSessionRunner', runner(steps), { createGymWorkout: async () => Promise.reject(new Error('answer lost')) });
		await press(testid('gym-step-complete'));
		await press(testid('gym-session-discard'));
		await press(testid('gym-leave-keep-draft'));
		const logged = { kind: 'logged' as const, entered: { reps: 5, weightKg: 60, rpe: null, durationS: null, distanceM: null } };
		const pending = {
			...keptFirstSave('me', 'r', tab as unknown as Storage)!,
			metadata: draftMetadata('r', steps as unknown as Parameters<typeof draftMetadata>[1], [logged, logged], 2, '2026-12-31T10:00:00Z'),
		};
		await bundle.unmount(app!);

		type Copy = { row: object; sets: readonly unknown[] };
		let account: Copy | null = null;
		const made: unknown[] = [];
		let back = 0;
		let drop = held;
		let tick = () => {};
		const every = globalThis.setInterval;
		globalThis.setInterval = ((run: () => void, ms: number) => (ms === 10_000 ? ((tick = run), 0) : every(run, ms))) as typeof setInterval;
		try {
			await open('GymSessionRunner', { ...runner(steps), pending }, {
				createGymWorkout: async (input) => {
					const { save_id, sets, metadata } = input as { save_id: string; sets: unknown[]; metadata: object };
					made.push(save_id);
					if (held) throw Object.assign(new Error('gone'), { code: 'PGRST116' });
					account = { row: { ...pending.created[0].row, metadata, last_modified_at: 'v1' }, sets };
				},
				gymEditSave: async (_id, seen, patch, sets) => {
					if (!account) return { status: 'gone' };
					if (seen && drop) {
						drop = false;
						throw new Error('dropped once it was back');
					}
					if (seen) account = { row: { ...account.row, ...(patch as object), last_modified_at: 'v2' }, sets: (sets as unknown[]) ?? account.sets };
					return { status: seen ? 'saved' : 'changed', copy: account, landed: made };
				},
				gymBringBack: async (_id, was) => {
					back++;
					account = { row: { ...(was as object), last_modified_at: 'v1' }, sets: [] };
				},
			});
			for (let i = 0; i < 2; i++) {
				tick();
				await settle();
			}
			assert.ok(find(testid('gym-session-missing')));
			assert.deepEqual([made.length, back], [0, 0], 'both sets were logged before the reload');
			assert.ok(tab.data.has('gym_first_save_me_r'), 'and this tab still keeps them');
			await press(testid('gym-step-complete'));
			for (let i = 0; i < 2; i++) {
				tick();
				await settle();
				await settle();
			}
			assert.equal(drop, false);
			assert.deepEqual([...new Set(made)], [pending.created[0].saveId], 'the same save, not another');
			assert.equal(back, held ? 1 : 0);
			assert.equal((account as Copy | null)?.sets.length, 3);
			assert.equal(document.querySelector(testid('gym-session-missing')), null, 'it is on the account now');
			assert.equal(document.querySelector(testid('gym-session-brought-back')) !== null, held);
			assert.equal(tab.data.has('gym_first_save_me_r'), false);
		} finally {
			globalThis.setInterval = every;
		}
	});
}

test('a discarded session is not taken up by a reload', async () => {
	await open('GymSessionRunner', runner([step(0), step(1)]), {
		createGymWorkout: async () => Promise.reject(new Error('answer lost')),
		gymEditSave: async () => ({ status: 'gone' }),
		discardGymSession: async () => 'deleted',
	});
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-discard'));
	await press(testid('gym-leave-keep-draft'));
	assert.equal(tab.data.size, 1);
	await press(testid('gym-leave-discard'));
	assert.equal(tab.data.size, 0);
});

test('the session Discard is sent once', async () => {
	const write = failing();
	await open('GymSessionRunner', runner([step(0), step(1)]), {
		createGymWorkout: async () => {},
		gymEditSave: write.answer,
		discardGymSession: write.answer,
	});
	await press(testid('gym-step-complete'));
	await press(testid('gym-session-discard'));
	await press(testid('gym-leave-keep-draft'));
	await press(testid('gym-session-discard'));
	await press(testid('gym-leave-discard'));
	await press(testid('gym-leave-discard'));
	await write.fail();
	assert.equal(write.calls(), 1);
});

test('a double click or a held Enter on Complete logs one set', async () => {
	await open('GymSessionRunner', runner([step(0), step(1), step(2)]), {});
	const complete = find(testid('gym-step-complete'));
	const pressAt = async (id: string, at: number, detail: number) => {
		const click = new MouseEvent('click', { bubbles: true, detail });
		Object.defineProperty(click, 'timeStamp', { value: at });
		find(testid(id)).dispatchEvent(click);
		await settle();
	};
	const t0 = performance.now() - 5_000;
	await pressAt('gym-step-complete', t0, 1);
	await pressAt('gym-step-complete', t0 + 150, 2);
	assert.match(find('.set-count').textContent ?? '', /"set":2/);
	assert.equal((find(testid('gym-set-reps')) as HTMLInputElement).value, '5');
	const held = new KeyboardEvent('keydown', { key: 'Enter', repeat: true, bubbles: true, cancelable: true });
	complete.dispatchEvent(held);
	assert.ok(held.defaultPrevented, 'the repeat presses nothing');
	await pressAt('gym-step-complete', t0 + 400, 3);
	assert.match(find('.set-count').textContent ?? '', /"set":3/, 'a quick second set is logged, whatever the click count');
});

test('a double click on Skip skips one set', async () => {
	await open('GymSessionRunner', runner([step(0), step(1), step(2)]), {});
	const t0 = performance.now() - 5_000;
	for (const [at, detail] of [[t0, 1], [t0 + 150, 2]]) {
		const click = new MouseEvent('click', { bubbles: true, detail });
		Object.defineProperty(click, 'timeStamp', { value: at });
		find(testid('gym-step-skip')).dispatchEvent(click);
		await settle();
	}
	assert.match(find('.set-count').textContent ?? '', /"set":2/);
});

test('creating an exercise keeps the button and its focus, and is sent once', async () => {
	let calls = 0;
	let answer!: (made: null) => void;
	await open('ExerciseCataloguePicker', { catalogue: [], onpick: () => {} }, {
		createCustomExercise: () => (calls++, new Promise((done) => (answer = done))),
	});
	await type('[data-testid="catalogue-search"] input, input[data-testid="catalogue-search"]', 'Sled push');
	const create = testid('catalogue-create');
	await press(create);
	holds(create);
	find(create).click();
	await settle();
	assert.equal(calls, 1);
	answer(null);
	await settle();
	holds(create);
});

test('a food typed by hand is logged once, and a failure leaves focus and the name', async () => {
	const write = failing();
	await open('FoodLogEditor', { oncreated: () => {} }, { createFoodEntry: write.answer, fetchFoodHistory: async () => [] });
	await press('.manual-toggle');
	await type(testid('manual-name'), 'Rice');
	await keepsFocusAndSendsOnce('.manual-save', write);
	assert.equal((find(testid('manual-name')) as HTMLInputElement).value, 'Rice');
});

const entry = { id: 'f', item_name: 'Oats', meal_slot: 'breakfast', calories: 300, protein_g: 10, carbs_g: 50, fat_g: 5 };

test('a food edit saved from the button or from a field keeps focus when it fails', async () => {
	const write = failing();
	await open('FoodEntryEditor', { entry, onsaved: () => {}, oncancel: () => {} }, { updateFoodEntry: write.answer });
	await type(testid('edit-food-name'), 'Porridge');
	await keepsFocusAndSendsOnce(testid('edit-food-save'), write);
	await write.fail();
	const name = testid('edit-food-name');
	find(name).focus();
	find('form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
	await settle();
	holds(name);
	assert.ok((find(name) as HTMLInputElement).readOnly, 'no typing while a save is out');
	await write.fail();
	holds(name);
	assert.equal((find(name) as HTMLInputElement).value, 'Porridge');
});

test('a food edit with no name is refused from the keyboard too', async () => {
	const write = failing();
	await open('FoodEntryEditor', { entry, onsaved: () => {}, oncancel: () => {} }, { updateFoodEntry: write.answer });
	await type(testid('edit-food-name'), ' ');
	find('form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
	await settle();
	assert.equal(write.calls(), 0);
});

test('a meal plan save keeps focus when it fails, and a saved one is not saved again', async () => {
	const write = failing();
	const seed = { goalPhase: 'maintain', targetCalories: 2000, targetProteinG: null, targetCarbsG: null, targetFatG: null };
	await open('MealPlanEditor', { seed, onsaved: () => {}, oncancel: () => {} }, { createNutritionPlan: write.answer });
	await type(testid('plan-title'), 'Base');
	await keepsFocusAndSendsOnce(testid('plan-save'), write);
	await write.fail();
	let made = 0;
	world.answers = { createNutritionPlan: async () => ({ id: `p${made++}` }) };
	await press(testid('plan-save'));
	await press(testid('plan-save'));
	assert.equal(made, 1, 'the caller is still leaving the page');
});

test('a plate photo save keeps focus when it fails', async () => {
	const write = failing();
	const item = { item_name: 'Egg', calories: 80, protein_g: 6, carbs_g: 1, fat_g: 5, confidence: 'high' };
	await open('PlatePhotoLogger', { oncreated: () => {} }, { estimate: async () => ({ items: [item], meal_slot: null }), createFoodEntry: write.answer });
	const file = find(testid('plate-photo-file'));
	Object.defineProperty(file, 'files', { value: [{ name: 'a.jpg' }] });
	file.dispatchEvent(new Event('change', { bubbles: true }));
	await settle();
	await press(testid('plate-photo-estimate'));
	await keepsFocusAndSendsOnce(testid('plate-photo-save'), write);
	await write.fail();
	await type('.item .name input', '');
	await press(testid('plate-photo-save'));
	assert.equal(write.calls(), 2, 'nothing left to save sends nothing');
});

test('a gear save keeps focus when it fails', async () => {
	const write = failing();
	const shoe = { id: 'g', name: 'Shoe', kind: 'shoe', retired_at: null };
	await open('RunGearChips', { runId: 'r', runOwnerId: 'me' }, { fetchRunGear: async () => [], fetchMyGear: async () => [shoe], setRunGear: write.answer });
	await press('.edit-btn');
	await keepsFocusAndSendsOnce('.footer .btn-primary', write);
});

const rows = () => [...document.querySelectorAll<HTMLElement>(testid('checkpoint-row'))].map((row) => row.querySelector('strong')?.textContent);
const moveButton = (at: number, by: -1 | 1) => `.cp-list li:nth-child(${at + 1}) [data-move="${by}"]`;

function checkpointServer() {
	const stored = ['A', 'B', 'C'].map((name, i) => ({ id: name, name, ordinal: i + 1, position_m: null, cutoff_elapsed_s: null, cutoff_clock: null, requires_weigh_in: false }));
	const answers: Record<string, Answer> = {
		fetchEventCheckpoints: async () => stored.map((c) => ({ ...c })).sort((a, b) => a.ordinal - b.ordinal),
		updateEventCheckpoint: async (id, patch) => void Object.assign(stored.find((c) => c.id === id)!, patch),
	};
	return answers;
}

test('a moved checkpoint keeps focus on its button, and on the other one at the end', async () => {
	await open('CheckpointManager', { eventId: 'e' }, checkpointServer());
	await press(moveButton(0, 1));
	assert.deepEqual(rows(), ['B', 'A', 'C']);
	holds(moveButton(1, 1));
	await press(moveButton(1, 1));
	assert.deepEqual(rows(), ['B', 'C', 'A']);
	holds(moveButton(2, -1));
	await press(moveButton(2, -1));
	holds(moveButton(1, -1));
	await press(moveButton(1, -1));
	assert.deepEqual(rows(), ['A', 'B', 'C']);
	holds(moveButton(0, 1));
});

test('a checkpoint that could not be moved keeps focus on the button pressed', async () => {
	const answers = checkpointServer();
	answers.updateEventCheckpoint = async () => Promise.reject(new Error('offline'));
	await open('CheckpointManager', { eventId: 'e' }, answers);
	await press(moveButton(0, 1));
	assert.deepEqual(rows(), ['A', 'B', 'C']);
	holds(moveButton(0, 1));
	const read = answers.fetchEventCheckpoints;
	answers.fetchEventCheckpoints = () => Promise.reject(new Error('offline'));
	await press(moveButton(1, -1));
	holds(moveButton(1, -1));
	answers.fetchEventCheckpoints = read;
});

test('checkpoints that could not be read are not "none yet", and nothing is written until they are', async () => {
	const answers = checkpointServer();
	const read = answers.fetchEventCheckpoints;
	answers.fetchEventCheckpoints = () => Promise.reject(new Error('offline'));
	await open('CheckpointManager', { eventId: 'e' }, answers);
	assert.ok(!document.body.textContent!.includes('checkpoint.none'));
	assert.ok(find(testid('checkpoint-load-error')).textContent!.includes('checkpoint.listLoadFailed'));
	await press(testid('checkpoint-add'));
	assert.equal(document.querySelector(testid('checkpoint-name')), null);

	answers.fetchEventCheckpoints = read;
	await press(`${testid('checkpoint-load-error')} button`);
	assert.deepEqual(rows(), ['A', 'B', 'C']);
	holds(testid('checkpoint-add'));
	await press(testid('checkpoint-add'));
	assert.ok(document.querySelector(testid('checkpoint-name')));
});

test('a list that could not be read again keeps its rows and refuses a write until it is', async () => {
	const answers = checkpointServer();
	await open('CheckpointManager', { eventId: 'e' }, answers);
	answers.fetchEventCheckpoints = () => Promise.reject(new Error('offline'));
	await press(moveButton(0, 1));
	assert.deepEqual(rows(), ['A', 'B', 'C']);
	let writes = 0;
	answers.updateEventCheckpoint = async () => void writes++;
	await press(moveButton(0, 1));
	assert.equal(writes, 0);
});

test('a person who moved on during a checkpoint move is left where they went', async () => {
	const answers = checkpointServer();
	const update = answers.updateEventCheckpoint;
	let go!: () => void;
	const gate = new Promise<void>((done) => (go = done));
	answers.updateEventCheckpoint = async (...args) => (await gate, update(...args));
	await open('CheckpointManager', { eventId: 'e' }, answers);
	await press(moveButton(0, 1));
	find(testid('checkpoint-add')).focus();
	go();
	await settle();
	assert.deepEqual(rows(), ['B', 'A', 'C']);
	holds(testid('checkpoint-add'));
});

test('a held Enter moves a checkpoint once', async () => {
	await open('CheckpointManager', { eventId: 'e' }, checkpointServer());
	const held = new KeyboardEvent('keydown', { key: 'Enter', repeat: true, bubbles: true, cancelable: true });
	find(moveButton(0, 1)).dispatchEvent(held);
	assert.ok(held.defaultPrevented);
});

/// The page is too large to mount here; `sessions/finish-retry-double-submit`
/// presses it in a browser.
test('a session whose save failed as the player closed puts focus on Retry', () => {
	const page = readFileSync(resolve(LIB, '../routes/sessions/[id]/+page.svelte'), 'utf8');
	assert.match(page, /const fromRunner = running;[\s\S]*?running = false;[\s\S]*?if \(fromRunner && failedFinish\) \{\s*await tick\(\);\s*document\.querySelector<HTMLElement>\('\[data-testid="session-retry-save"\]'\)\?\.focus\(\);/);
});
