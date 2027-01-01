/// What run detail's Segments list says while the server has still to time a
/// run that was just linked, and after a time was added to the board, and what
/// the admin panel offers for a time there is nothing to decide about
/// (decisions § 3515): the real components in jsdom, with reads answered here.
import { after, afterEach, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { JSDOM } from 'jsdom';
import { compile } from 'svelte/compiler';
import { COURSE_LINK_RECHECK_CAP } from '../parks/course_time_line.ts';

const HERE = dirname(fileURLToPath(import.meta.url));
const LIB = resolve(HERE, '..');

const PAGE = `
<script>
	import RunSegmentEfforts from './RunSegmentEfforts.svelte';
	import RunParkCourseChips from './RunParkCourseChips.svelte';
	import SegmentEffortPanel from '../../routes/admin/reports/SegmentEffortPanel.svelte';
	let { show, props } = $props();
	let routeId = $state(show === 'list' ? (props.routeId ?? null) : null);
	let linked = $state.raw(null);
	let refresh = $state(0);
	globalThis.link = () => {
		routeId = 'route-1';
		linked = { runId: 'run-1' };
	};
	globalThis.refresh = () => refresh++;
	let hasTrack = $state(props.hasTrack ?? true);
	globalThis.holdBack = () => (hasTrack = false);
</script>
<main id="main-content">
	{#if show === 'panel'}
		<SegmentEffortPanel {...props} />
	{:else if show === 'chips'}
		<RunParkCourseChips {...props} />
	{:else}
		<RunSegmentEfforts runId="run-1" {routeId} {linked} {refresh} {hasTrack} dueFromMs={props.dueFromMs ?? 0} />
	{/if}
</main>
`;

const DATA = `
const answer = (name) => (...args) => globalThis.answers[name](...args);
${[
	'adminDecideSegmentEffortAppeal',
	'adminSetSegmentEffortState',
	'claimParkCourseEffort',
	'fetchAdminSegmentEffort',
	'fetchAdminSegmentEffortAppeal',
	'fetchEffortsForRunWithError',
	'fetchGlobalEffortsForRun',
	'fetchRunParkCourseTimes',
	'fetchRunParkCoursesScored',
	'fetchRunTimingPassPending',
	'fetchRunsOnRoute',
	'fetchSegmentEffortHistory',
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
	[/stores\/auth\.svelte\.ts$/, "export const auth = { user: { id: 'me' }, loggedIn: true };"],
	[/stores\/toast\.svelte\.ts$/, 'export const showToast = () => {};'],
	[/util\/char_limit\.svelte\.ts$/, 'export const charLimit = () => () => {};'],
	[/format\/units\.svelte\.ts$/, "export const distanceInPreferred = (m) => ({ value: m / 1000, unit: 'km' });"],
	[/format\/time\.ts$/, 'export const formatDuration = String; export const formatRelativeTime = String;'],
	[/(?:AdminEffortLink|ConfirmDialog|SectionHeader)\.svelte$/, NOTHING],
];

type Answer = (...args: unknown[]) => unknown;
interface Bundle {
	mount(component: unknown, options: { target: Element; props: Record<string, unknown> }): object;
	unmount(app: object): Promise<void>;
	Page: unknown;
}

const world = globalThis as unknown as {
	answers: Record<string, Answer>;
	link: () => void;
	refresh: () => void;
	holdBack: () => void;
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
	setVisible(true);
	if (app) await bundle.unmount(app);
	app = undefined;
});

after(() => document.defaultView?.close());

function open(show: string, props: Record<string, unknown>, answers: Record<string, Answer>) {
	world.answers = answers;
	app = bundle.mount(bundle.Page, { target: document.body, props: { show, props } });
	return settle();
}

const testid = (id: string) => `[data-testid="${id}"]`;
const shown = (id: string) => document.querySelector<HTMLElement>(testid(id));
const words = (id: string) => shown(id)?.textContent?.trim() ?? null;

function setVisible(visible: boolean) {
	Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => (visible ? 'visible' : 'hidden') });
}

/// The poll asks at once when the tab comes back, which stands in for its
/// 30 seconds.
function comeBack() {
	for (const visible of [false, true]) {
		setVisible(visible);
		document.dispatchEvent(new Event('visibilitychange'));
	}
	return settle();
}

const LINK_NOTE = 'run-segment-efforts-link-check';
const routeEffort = {
	effort: { id: 'se-1', time_seconds: 420 },
	segment: { id: 'seg-1', route_id: 'route-1', name: 'Canal Straight', length_m: 1000 },
	rank: 2,
};
const courseEffort = (state: string, rank: number | null) => ({
	effort: { id: 'ge-1', time_seconds: 305, state, state_reason: null },
	segment: { id: 'gs-1', name: 'River Course', distance_m: 857, region: null },
	rank,
});

/// A server whose answers a test changes as it goes. `scored` null is a read
/// that fails, and so is `efforts` null. `pending` null is a server that
/// cannot say whether a pass is on its way.
function server() {
	const state = {
		scored: false as boolean | null,
		efforts: [] as unknown[] | null,
		globals: [] as unknown[],
		asked: 0,
		passRan: false as boolean | null,
		pending: null as boolean | null | 'fails',
		onRoute: true,
		answers: {} as Record<string, Answer>,
	};
	state.answers = {
		fetchEffortsForRunWithError: async () =>
			state.efforts ? { efforts: state.efforts, error: null } : { efforts: [], error: new Error('offline') },
		fetchGlobalEffortsForRun: async () => state.globals,
		fetchRunParkCoursesScored: async () => {
			if (state.passRan === null) throw new Error('offline');
			return state.passRan;
		},
		fetchRunTimingPassPending: async () => {
			if (state.pending === 'fails') throw new Error('offline');
			return state.pending;
		},
		fetchRunsOnRoute: async (routeId) => {
			state.asked++;
			assert.equal(routeId, 'route-1');
			if (state.scored === null) throw new Error('offline');
			return [
				{ id: 'run-0', scored: true },
				...(state.onRoute ? [{ id: 'run-1', scored: state.scored }] : []),
			];
		},
	};
	return state;
}

test('after a link the list is not called empty until the server has timed the run', async () => {
	const s = server();
	await open('list', {}, s.answers);
	assert.equal(words('run-segment-efforts-none'), 'segmentEfforts.linkHint');
	assert.equal(s.asked, 0);

	world.link();
	await settle();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	assert.equal(shown('run-segment-efforts-none'), null);

	s.scored = true;
	s.efforts = [routeEffort];
	await comeBack();
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
	assert.equal(shown(LINK_NOTE), null);
	assert.equal(s.asked, 2);

	await comeBack();
	assert.equal(s.asked, 2, 'nothing is asked once the times are in');
});

test('a linked run the server timed over no segment says so', async () => {
	const s = server();
	s.scored = true;
	await open('list', {}, s.answers);
	world.link();
	await settle();
	assert.equal(words('run-segment-efforts-none'), 'segmentEfforts.none');
	assert.equal(shown(LINK_NOTE), null);
});

test('a times read that fails after the yes is not an empty list', async () => {
	const s = server();
	await open('list', {}, s.answers);
	s.scored = true;
	s.efforts = null;
	world.link();
	await settle();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	assert.equal(shown('run-segment-efforts-none'), null);
});

test('a link after a first read that failed still brings the times', async () => {
	const s = server();
	const answer = s.answers.fetchGlobalEffortsForRun;
	s.answers.fetchGlobalEffortsForRun = async () => {
		throw new Error('offline');
	};
	await open('list', {}, s.answers);
	assert.ok(!/Canal Straight/.test(words('run-segment-efforts') ?? ''));

	s.answers.fetchGlobalEffortsForRun = answer;
	s.scored = true;
	s.efforts = [routeEffort];
	world.link();
	await settle();
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
	assert.equal(shown(LINK_NOTE), null);
});

test('the checks stop at the cap, and the catalogue times stay beside the note', async () => {
	const s = server();
	s.scored = null;
	s.globals = [courseEffort('ok', 4)];
	await open('list', {}, s.answers);
	world.link();
	await settle();
	for (let check = 1; check < COURSE_LINK_RECHECK_CAP; check++) {
		assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
		await comeBack();
	}
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checkSlow');
	assert.match(words('run-catalogue-efforts') ?? '', /River Course/);
	await comeBack();
	assert.equal(s.asked, COURSE_LINK_RECHECK_CAP);
});

const NONE = 'run-segment-efforts-none';
const UNTIMED = 'run-segment-efforts-untimed';
const FAILED = 'run-segment-efforts-error';
const opened = (over: Record<string, unknown> = {}) => ({ routeId: 'route-1', dueFromMs: Date.now() - 60_000, ...over });

test('a linked run opened with no times says none only once the server has timed it', async () => {
	const s = server();
	s.scored = true;
	await open('list', opened(), s.answers);
	assert.equal(words(NONE), 'segmentEfforts.none');
	assert.equal(s.asked, 1);
});

test('one opened before its pass waits, then shows its times', async () => {
	const s = server();
	await open('list', opened(), s.answers);
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	assert.equal(shown(NONE), null);
	s.scored = true;
	s.efforts = [routeEffort];
	await comeBack();
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
	assert.equal(shown(LINK_NOTE), null);
});

test('one opened while its pass is still writing waits for the times', async () => {
	const s = server();
	s.passRan = true;
	await open('list', opened(), s.answers);
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	assert.equal(shown(UNTIMED), null);
	s.scored = true;
	s.efforts = [routeEffort];
	await comeBack();
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
});

test('one the pass could not judge stops waiting a check later', async () => {
	const s = server();
	await open('list', opened(), s.answers);
	s.passRan = true;
	await comeBack();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking', 'the pass writes the route last, so one yes is not enough');
	await comeBack();
	assert.equal(words(UNTIMED), 'segmentEfforts.untimed');
	const asked = s.asked;
	await comeBack();
	assert.equal(s.asked, asked);
});

for (const [what, props, change] of [
	['its pass was done a day ago', { dueFromMs: Date.now() - 25 * 3600_000 }, (s) => (s.passRan = true)],
	['it has no track', { hasTrack: false }, () => {}],
	['the server has not scored it in a day', { dueFromMs: Date.now() - 25 * 3600_000 }, () => {}],
	['the server does not hold it on the route', {}, (s) => (s.onRoute = false)],
] as [string, Record<string, unknown>, (s: ReturnType<typeof server>) => void][]) {
	test(`one that will not be timed never says checking: ${what}`, async () => {
		const s = server();
		change(s);
		await open('list', opened(props), s.answers);
		assert.equal(words(UNTIMED), 'segmentEfforts.untimed');
		assert.equal(shown(LINK_NOTE), null);
		assert.equal(shown(NONE), null);
	});
}

test('a wait ends when the page learns the run has no track any more', async () => {
	const s = server();
	s.pending = true;
	await open('list', opened(), s.answers);
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	world.holdBack();
	await settle();
	assert.equal(words(UNTIMED), 'segmentEfforts.untimed');
	assert.equal(shown(LINK_NOTE), null);
	const asked = s.asked;
	await comeBack();
	assert.equal(s.asked, asked);
});

test('a run linked elsewhere waits for the queued pass, however old it is and whatever its track pass said', async () => {
	const s = server();
	s.pending = true;
	s.passRan = true;
	await open('list', opened({ dueFromMs: Date.now() - 25 * 3600_000 }), s.answers);
	for (let check = 1; check < 4; check++) {
		assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
		assert.equal(shown(UNTIMED), null);
		await comeBack();
	}
	s.scored = true;
	s.pending = false;
	s.efforts = [routeEffort];
	await comeBack();
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
	assert.equal(shown(LINK_NOTE), null);
});

test('a queued pass that never comes ends the wait at the cap', async () => {
	const s = server();
	s.pending = true;
	await open('list', opened(), s.answers);
	for (let check = 1; check < COURSE_LINK_RECHECK_CAP; check++) await comeBack();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checkSlow');
	await comeBack();
	assert.equal(s.asked, COURSE_LINK_RECHECK_CAP);
});

test('a recent run with no pass coming is not said to be checked', async () => {
	const s = server();
	s.pending = false;
	await open('list', opened(), s.answers);
	assert.equal(words(UNTIMED), 'segmentEfforts.untimed');
	assert.equal(shown(LINK_NOTE), null);
});

test('after a link the wait ends when the pass is lost or could not judge the run', async () => {
	const s = server();
	s.pending = true;
	await open('list', {}, s.answers);
	world.link();
	await settle();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	s.pending = false;
	await comeBack();
	assert.equal(words(UNTIMED), 'segmentEfforts.untimed');
	const asked = s.asked;
	await comeBack();
	assert.equal(s.asked, asked);
});

test('a pass that lands between the two reads is not missed', async () => {
	const s = server();
	s.answers.fetchRunTimingPassPending = async () => {
		s.scored = true;
		s.efforts = [routeEffort];
		return false;
	};
	await open('list', opened(), s.answers);
	assert.match(words('run-segment-efforts') ?? '', /Canal Straight/);
	assert.equal(shown(UNTIMED), null);
});

for (const [failing, fail] of [
	['scored', (s) => (s.scored = null)],
	['passRan', (s) => (s.passRan = null)],
	['pending', (s) => (s.pending = 'fails')],
] as [string, (s: ReturnType<typeof server>) => void][]) {
	test(`a failed ${failing} read is an error with Retry, not an answer`, async () => {
		const s = server();
		fail(s);
		await open('list', opened(), s.answers);
		assert.ok(shown(FAILED));
		assert.equal(shown(NONE), null);
		assert.equal(shown(UNTIMED), null);
		s.scored = true;
		s.passRan = true;
		shown(FAILED)?.querySelector('button')?.click();
		await settle();
		assert.equal(shown(FAILED), null);
		assert.equal(words(NONE), 'segmentEfforts.none');
	});
}

test('a refresh that answers after a failed first read still asks before saying none', async () => {
	const s = server();
	s.efforts = null;
	await open('list', opened(), s.answers);
	assert.ok(shown(FAILED));
	s.efforts = [];
	world.refresh();
	await settle();
	assert.equal(words(LINK_NOTE), 'segmentEfforts.checking');
	assert.equal(shown(NONE), null);
});

test('a refresh made while the first read is out wins over it', async () => {
	const s = server();
	let answerFirst: (value: unknown) => void = () => {};
	let reads = 0;
	const answer = s.answers.fetchGlobalEffortsForRun;
	s.answers.fetchGlobalEffortsForRun = (...args) =>
		++reads === 1 ? new Promise((done) => (answerFirst = done)) : answer(...args);
	s.globals = [courseEffort('ok', 4)];
	await open('list', {}, s.answers);
	world.refresh();
	await settle();
	assert.match(words('run-catalogue-efforts') ?? '', /#4/);
	answerFirst([courseEffort('unclaimed', null)]);
	await settle();
	assert.match(words('run-catalogue-efforts') ?? '', /#4/);
	assert.equal(shown('effort-not-on-board'), null);
});

const courseTime = (state: string) => ({
	effort_id: 'ge-1',
	course_name: 'River Course',
	course_short_name: null,
	course_slug: 'river-course',
	park_slug: 'river-park',
	region_code: 'US-VA',
	time_seconds: 305,
	season: 2026,
	season_rank: null,
	month: 4,
	month_rank: null,
	state,
	counts_on_boards: state === 'ok',
});

test('Add to board tells the page, and a refused one does not', async () => {
	const told: unknown[] = [];
	let refuse = true;
	await open(
		'chips',
		{ runId: 'run-1', runOwnerId: 'me', onclaimed: (id: string) => told.push(id) },
		{
			fetchRunParkCourseTimes: async () => [courseTime(refuse ? 'unclaimed' : 'ok')],
			claimParkCourseEffort: async () => {
				if (refuse) throw new Error('offline');
				return 'ok';
			},
		},
	);
	shown('run-course-claim-add')?.click();
	await settle();
	assert.ok(shown('run-course-claim-refused'));
	assert.deepEqual(told, []);

	refuse = false;
	shown('run-course-claim-add')?.click();
	await settle();
	assert.deepEqual(told, ['run-1']);
	assert.equal(shown('run-course-claim-add'), null);
});

const adminEffort = (state: string) => ({
	effort_id: 'ge-1',
	user_id: 'runner',
	display_name: 'Runner',
	run_id: 'run-1',
	global_segment_id: 'gs-1',
	segment_name: 'River Course',
	time_seconds: 305,
	started_at: '2026-04-01T08:00:00Z',
	state,
	state_reason: null,
});

for (const [state, label, note] of [
	['unclaimed', 'courseClaim.adminState', 'courseClaim.adminNote'],
	['unknown', 'admin.reports.effort.stateUnknown', 'admin.reports.effort.unknownNote'],
]) {
	test(`the admin panel offers no decision on an ${state} time, an appeal's included`, async () => {
		await open('panel', { effortId: 'ge-1' }, {
			fetchAdminSegmentEffort: async () => adminEffort(state),
			fetchSegmentEffortHistory: async () => [],
			fetchAdminSegmentEffortAppeal: async () => ({ report_id: 'r', notes: null, created_at: '2026-04-02T08:00:00Z' }),
		});
		assert.equal(words('admin-effort-state'), label);
		assert.equal(words(`admin-effort-${state}`), note);
		assert.equal(shown('admin-effort-reason'), null);
		assert.equal(document.querySelectorAll(`${testid('admin-effort-panel')} button`).length, 0);
	});
}

test('the admin panel does offer decisions on a time on the boards', async () => {
	await open('panel', { effortId: 'ge-1' }, {
		fetchAdminSegmentEffort: async () => adminEffort('ok'),
		fetchSegmentEffortHistory: async () => [],
		fetchAdminSegmentEffortAppeal: async () => null,
	});
	assert.ok(shown('admin-effort-reason'));
	assert.ok(shown('admin-effort-excluded'));
	assert.ok(shown('admin-effort-under_review'));
});
