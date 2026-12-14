// Invocation:
//   npx tsx --test src/lib/routes/map_whole_view.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { buildWholeViewControl, FramedView, zoomStep, type LabelWatch } from './map_whole_view.ts';

type FakeElement = {
	tag: string;
	className: string;
	title: string;
	type: string;
	textContent: string;
	style: Record<string, string>;
	dataset: Record<string, string>;
	attrs: Record<string, string>;
	children: FakeElement[];
	listeners: Record<string, () => void>;
	removed: boolean;
	setAttribute(name: string, value: string): void;
	appendChild(child: FakeElement): void;
	addEventListener(type: string, run: () => void): void;
	remove(): void;
};

function fakeElement(tag: string): FakeElement {
	return {
		tag,
		className: '',
		title: '',
		type: '',
		textContent: '',
		style: {},
		dataset: {},
		attrs: {},
		children: [],
		listeners: {},
		removed: false,
		setAttribute(name, value) {
			this.attrs[name] = value;
		},
		appendChild(child) {
			this.children.push(child);
		},
		addEventListener(type, run) {
			this.listeners[type] = run;
		},
		remove() {
			this.removed = true;
		},
	};
}

/// A watch the test drives by hand, standing in for the effect the
/// component-side wrapper supplies.
function handWatch() {
	const state = { rerun: null as (() => void) | null, stopped: 0 };
	const watch: LabelWatch = (apply) => {
		state.rerun = apply;
		return () => {
			state.rerun = null;
			state.stopped += 1;
		};
	};
	return { state, watch };
}

function add(control: ReturnType<typeof buildWholeViewControl>): FakeElement {
	(globalThis as { document?: unknown }).document = { createElement: fakeElement };
	const group = control.onAdd(null as never) as unknown as FakeElement;
	delete (globalThis as { document?: unknown }).document;
	return group;
}

test('the way back is offered only once the reader has moved the map', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	assert.equal(view.away, false);
	assert.equal(view.claimed, false);
	view.readerMoved();
	view.readerMoved();
	assert.equal(view.away, true);
	assert.equal(view.claimed, true);
	assert.deepEqual(seen, [true]);
});

test('pressing the way back hides it and keeps the camera the reader\'s', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	view.readerMoved();
	view.wentBack();
	assert.equal(view.away, false);
	assert.equal(view.claimed, true, 'data landing later must not re-frame after the press');
	view.readerMoved();
	assert.deepEqual(seen, [true, false, true]);
});

test('a press with no gesture before it still claims the camera', () => {
	const view = new FramedView();
	view.wentBack();
	assert.equal(view.claimed, true);
	assert.equal(view.away, false);
});

test('a frame the page takes on a pick releases the camera and hides the way back', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	view.readerMoved();
	view.reframed();
	assert.equal(view.claimed, false);
	assert.equal(view.away, false);
	view.reframed();
	assert.deepEqual(seen, [true, false]);
});

test('the button is named when it is added and renamed when its name changes', () => {
	let locale = 'en';
	const name = () => (locale === 'en' ? 'Whole course' : 'Ganze Strecke');
	const { state, watch } = handWatch();
	const control = buildWholeViewControl('park-map-whole-view', name, () => {}, watch);
	const button = add(control).children[0];
	assert.equal(button.title, 'Whole course');
	assert.equal(button.attrs['aria-label'], 'Whole course');
	assert.equal(button.dataset.testid, 'park-map-whole-view');
	assert.ok(state.rerun, 'the name is watched for as long as the button is on a map');
	locale = 'de';
	state.rerun();
	assert.equal(button.title, 'Ganze Strecke');
	assert.equal(button.attrs['aria-label'], 'Ganze Strecke');
});

test('a name that changed while the button was off the map is read when it is added', () => {
	let label = 'Show the whole route';
	const { watch } = handWatch();
	const control = buildWholeViewControl('map-whole-course', () => label, () => {}, watch);
	label = 'Afficher tout le parcours';
	assert.equal(add(control).children[0].title, 'Afficher tout le parcours');
});

test('removing the button stops the watch, and adding it again starts one', () => {
	const { state, watch } = handWatch();
	const control = buildWholeViewControl('x', () => 'Whole course', () => {}, watch);
	const group = add(control);
	control.onRemove(null as never);
	assert.equal(state.stopped, 1);
	assert.equal(state.rerun, null);
	assert.equal(group.removed, true);
	control.onRemove(null as never);
	assert.equal(state.stopped, 1);
	add(control);
	assert.ok(state.rerun);
});

test('the button stays hidden until shown, on the map or before it is added, and a press runs the way back', () => {
	let pressed = 0;
	const { watch } = handWatch();
	const control = buildWholeViewControl('x', () => 'Whole course', () => (pressed += 1), watch);
	control.show(true);
	const group = add(control);
	assert.equal(group.style.display, '');
	control.show(false);
	assert.equal(group.style.display, 'none');
	group.children[0].listeners.click();
	assert.equal(pressed, 1);
	const { watch: second } = handWatch();
	assert.equal(add(buildWholeViewControl('y', () => 'Whole course', () => {}, second)).style.display, 'none');
});

test('components get the control with its name read in an effect, and nothing else builds one', () => {
	const here = (path: string) => readFileSync(fileURLToPath(new URL(path, import.meta.url)), 'utf8');
	const wrapper = here('./map_whole_view.svelte.ts');
	assert.match(
		wrapper,
		/buildWholeViewControl\(id, name, run, \(apply\) =>\s*\$effect\.root\(\(\) => \{\s*\$effect\(apply\);\s*\}\),\s*\)/,
		'the name is read in an effect, so a language switch renames the button without rebuilding the map',
	);
	for (const path of [
		'../components/RunMap.svelte',
		'../components/CourseLinesMap.svelte',
		'../components/parks/ParkCoursesMap.svelte',
		'../../routes/live/event/[id]/[instance]/+page.svelte',
	]) {
		const code = here(path);
		assert.match(code, /import \{ wholeViewControl \} from '#lib\/routes\/map_whole_view\.svelte\.ts'/, path);
		assert.doesNotMatch(code, /buildWholeViewControl/, path);
		for (const call of code.matchAll(/wholeViewControl\(\s*'[\w-]+',\s*([^\n]*)/g)) {
			assert.match(call[1], /^(\(\) =>|[A-Za-z]\w*,)/, `${path}: the name is a function read on every locale, not a string read once`);
		}
	}
});

test('a zoom button step hands MapLibre the press, so a reader-move latch counts it', () => {
	const calls: { dir: string; options: unknown; eventData: { originalEvent?: Event } | undefined }[] = [];
	const map = {
		zoomIn(options?: unknown, eventData?: { originalEvent?: Event }) {
			calls.push({ dir: 'in', options, eventData });
			return this as never;
		},
		zoomOut(options?: unknown, eventData?: { originalEvent?: Event }) {
			calls.push({ dir: 'out', options, eventData });
			return this as never;
		},
	};
	const press = new Event('click');
	zoomStep(map, 1, press);
	zoomStep(map, -1, press);
	assert.deepEqual(calls.map((c) => c.dir), ['in', 'out']);
	for (const c of calls) assert.equal(c.eventData?.originalEvent, press);

	// The same check every map's zoomstart listener makes.
	const view = new FramedView();
	const onZoomStart = (e: { originalEvent?: Event }) => {
		if (e.originalEvent) view.readerMoved();
	};
	onZoomStart({ ...calls[0].eventData });
	assert.equal(view.claimed, true, 'a resize after a button zoom keeps the reader\'s camera');
});

test('every map control stack zooms through zoomStep, never a bare zoomIn()', () => {
	const here = (path: string) => readFileSync(fileURLToPath(new URL(path, import.meta.url)), 'utf8');
	const stack = here('../components/MapControlStack.svelte');
	assert.match(stack, /onclick=\{\(e\) => onzoom\(1, e\)\}/);
	assert.match(stack, /onclick=\{\(e\) => onzoom\(-1, e\)\}/);
	for (const path of [
		'../components/RunMap.svelte',
		'../components/CourseLinesMap.svelte',
		'../components/CoursePreview3D.svelte',
		'../components/PrivacyZonePicker.svelte',
		'../components/RouteBuilder.svelte',
		'../components/parks/ParkCoursesMap.svelte',
		'../../routes/live/[id]/+page.svelte',
		'../../routes/live/event/[id]/[instance]/+page.svelte',
	]) {
		const code = here(path);
		assert.match(code, /zoomStep\(map, /, path);
		assert.doesNotMatch(code, /\.zoom(In|Out)\(\)/, `${path}: a bare zoom step carries no originalEvent, so the latch misses it`);
	}
});

test('the course lines editor does not count a zoom button press as finding its place', () => {
	const src = readFileSync(fileURLToPath(new URL('../components/CourseLinesMap.svelte', import.meta.url)), 'utf8');
	const latch = src.match(/map\.on\('moveend'[\s\S]*?located = true;/)?.[0] ?? '';
	assert.match(latch, /originalEvent\.type !== 'click'/, 'a button zoom keeps the 0,0 centre, so it must not set located (#1358)');
});
