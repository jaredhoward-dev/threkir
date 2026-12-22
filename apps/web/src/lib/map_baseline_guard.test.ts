// Every map is checked against the one written baseline in
// docs/features/explore_map.md § The "Every map" baseline (issue #1601,
// decisions § 2915): pan, zoom, a way to open a movable map when the map
// itself takes no gestures, one tap back to the framed view, where I am, and
// a camera that never moves on its own once the reader has moved it.
//
// The web half of apps/mobile_android/test/map_baseline_guard_test.dart:
//   * every `new maplibregl.Map(` site under src is in REGISTER, so a new map
//     is checked against the baseline before it merges, and a registration
//     whose site is gone fails until it is dropped;
//   * a site built without gestures (`interactive: false`, or dragPan /
//     scrollZoom / touchZoomRotate off) names either the one-tap way to a
//     movable map or the issue line that owes one, and the entry fails when
//     the option is gone, so the exemption can never go stale;
//   * a tool map that opens framed on something keeps its one tap back.
// The control column and north-up are map_control_stack_guard.test.ts's.
//
// Invocation:
//   npx tsx --test src/lib/map_baseline_guard.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

const SRC = resolve(new URL('.', import.meta.url).pathname, '..');

/// Why a map takes no gestures, with exactly one of: the one-tap way to a
/// movable map, or the issue line (`#N`) that owes one.
type Still = { why: string; opener?: string; owed?: string };
type Site = { sites?: number; still?: Still };

const REGISTER: Record<string, Site> = {
	'lib/components/CourseLinesMap.svelte': {},
	'lib/components/CoursePreview3D.svelte': {},
	'lib/components/MapPointPicker.svelte': {},
	'lib/components/RouteBuilder.svelte': {},
	'lib/components/RunMap.svelte': {},
	'lib/components/parks/ParkCoursesMap.svelte': {},
	'lib/components/parks/ParksMap.svelte': {},
	'routes/live/[id]/+page.svelte': {},
	'routes/live/event/[id]/[instance]/+page.svelte': {},
	'lib/components/course_preview/flyover_video_export.ts': {
		still: {
			why: 'the offscreen renderer the flyover video export records frame by frame; nobody sees this map',
			opener: 'not a map on screen: the 3D preview it renders beside pans and zooms',
		},
	},
};

/// Maps that open framed on something: each keeps its one tap back to that
/// frame, offered through FramedView only once the reader has moved the map
/// (lib/routes/map_whole_view.ts, whose suite pins the latch).
const BACK_TO_FRAME: Record<string, RegExp> = {
	'lib/components/CourseLinesMap.svelte': /onwhole=\{backToFrame\}/,
	'lib/components/CoursePreview3D.svelte': /onwhole=\{showWholeCourse\}/,
	'lib/components/parks/ParkCoursesMap.svelte': /onwhole=\{backToFrame\}/,
	'routes/live/event/[id]/[instance]/+page.svelte': /onwhole=\{showEveryone\}/,
};

const GESTURES_OFF = /\binteractive:\s*false|\b(?:dragPan|scrollZoom|touchZoomRotate|doubleClickZoom):\s*false/;

function walk(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const full = join(dir, entry.name);
		if (entry.isDirectory()) walk(full, out);
		else if (/\.(svelte|ts)$/.test(entry.name) && !/\.test\.ts$/.test(entry.name)) out.push(full);
	}
	return out;
}

/// The constructor call opening at `open` (the index of its `(`), to the
/// paren that closes it; quoted strings are skipped.
function callSpan(code: string, open: number): string {
	let depth = 0;
	let quote: string | null = null;
	for (let i = open; i < code.length; i++) {
		const c = code[i];
		if (quote) {
			if (c === '\\') i++;
			else if (c === quote) quote = null;
			continue;
		}
		if (c === "'" || c === '"' || c === '`') quote = c;
		else if (c === '(') depth++;
		else if (c === ')' && --depth === 0) return code.slice(open, i + 1);
	}
	return code.slice(open);
}

const sites: { path: string; still: boolean }[] = [];
for (const file of walk(SRC).sort()) {
	const code = readFileSync(file, 'utf8');
	const path = relative(SRC, file);
	for (const m of code.matchAll(/\bmaplibregl\.Map\(/g)) {
		const span = callSpan(code, m.index + m[0].length - 1);
		sites.push({ path, still: GESTURES_OFF.test(span) });
	}
}

test('every MapLibre map is registered against the baseline, and every registration is live', () => {
	const counts = new Map<string, number>();
	for (const s of sites) counts.set(s.path, (counts.get(s.path) ?? 0) + 1);
	for (const path of counts.keys()) {
		assert.ok(
			REGISTER[path],
			`${path} builds a map the baseline has not seen: add it to REGISTER and a row to the inventory table in docs/features/explore_map.md`,
		);
	}
	for (const [path, site] of Object.entries(REGISTER)) {
		const n = counts.get(path);
		assert.ok(n, `${path} builds no MapLibre map any more; drop its entry`);
		assert.equal(n, site.sites ?? 1, `${path} builds ${n} maps, ${site.sites ?? 1} registered`);
	}
});

test('a map built without gestures names its one-tap way to a movable map or the issue line that owes one, and the entry goes when the option does', () => {
	const stillByPath = new Map<string, boolean>();
	for (const s of sites) stillByPath.set(s.path, (stillByPath.get(s.path) ?? false) || s.still);
	for (const [path, site] of Object.entries(REGISTER)) {
		const still = stillByPath.get(path) ?? false;
		if (still) {
			assert.ok(
				site.still,
				`${path} is built without gestures: give it a one-tap way to a movable map, or record the gap with the issue line that owes it`,
			);
		} else {
			assert.equal(site.still, undefined, `${path} takes gestures now; drop its still entry`);
		}
		if (!site.still) continue;
		const hasOpener = site.still.opener !== undefined;
		const hasOwed = site.still.owed !== undefined;
		assert.notEqual(hasOpener, hasOwed, `${path}: exactly one of opener or owed`);
		if (hasOwed) assert.match(site.still.owed!, /#\d+/, `${path}: owed names no issue`);
	}
});

test('the guard reads the export renderer as still and a browse map as movable', () => {
	const byPath = new Map(sites.map((s) => [s.path, s.still]));
	assert.equal(byPath.get('lib/components/course_preview/flyover_video_export.ts'), true);
	assert.equal(byPath.get('lib/components/parks/ParksMap.svelte'), false);
});

test('every whole-view button in MapLibre\'s control column is the shared wholeViewControl', () => {
	const builders: string[] = [];
	for (const file of walk(SRC)) {
		const path = relative(SRC, file);
		if (path === 'lib/routes/map_whole_view.ts') continue;
		if (/className\s*=\s*['"`][^'"`]*maplibregl-ctrl-group/.test(readFileSync(file, 'utf8'))) builders.push(path);
	}
	assert.deepEqual(builders, [], 'a control group built by hand: add the button with wholeViewControl (lib/routes/map_whole_view.ts)');
	const runMap = readFileSync(join(SRC, 'lib/components/RunMap.svelte'), 'utf8');
	assert.equal(
		runMap.match(/wholeViewControl\(\s*'map-whole-course'/g)?.length,
		1,
		'RunMap draws a recorded track\'s Show the whole route with the shared control; a park course\'s Whole course is the stack\'s round button',
	);
	assert.match(
		runMap,
		/if \(!jumpControl\) \{\s*const wholeView = wholeViewControl\([\s\S]*?wholeView\.show\(true\);\s*map\.addControl\(wholeView, 'top-right'\);\s*\}/,
	);
});

test('a map that opens framed keeps its one tap back, latched through FramedView', () => {
	for (const [path, control] of Object.entries(BACK_TO_FRAME)) {
		assert.ok(REGISTER[path], `${path} is not a registered map; drop it from BACK_TO_FRAME`);
		const code = readFileSync(join(SRC, path), 'utf8');
		assert.match(code, control, `${path} lost its one tap back to the framed view`);
		assert.match(code, /new FramedView\(/, `${path} no longer latches the reader's move through FramedView`);
		assert.match(code, /\.wentBack\(\)/, `${path}: a press on the way back must count as the reader's own move`);
		assert.doesNotMatch(code, /NavigationControl/, `${path} adds MapLibre's NavigationControl beside its tap back`);
	}
});
