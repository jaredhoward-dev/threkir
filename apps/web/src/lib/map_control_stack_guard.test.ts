// Guard-rail: every map draws one control column, MapControlStack (decisions
// § 2881, § 2887). A map that adds MapLibre's NavigationControl beside it, or
// draws its own zoom or locate button, gives the reader two looks for one
// job, which is what the tool maps had before they adopted the stack.
//
// The same holds for the other two shared parts (§ 2891): the bar floating on
// the map's top edge is MapSearchBar and the sheet over its foot is MapSheet,
// so a map that draws its own grip, or positions a sheet or search shell of
// its own, fails here. And every map on the stack stays north-up through
// `lockNorthUp`, because the stack carries no compass.
//
// Invocation:
//   npx tsx --test src/lib/map_control_stack_guard.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

const SRC = resolve(new URL('.', import.meta.url).pathname, '..');
const STACK = 'lib/components/MapControlStack.svelte';

/// Every surface that hosts a map a reader pans, and the look it must take.
const ON_THE_STACK = [
	'lib/components/MapBrowsePage.svelte',
	'lib/components/RouteBuilder.svelte',
	'lib/components/PrivacyZonePicker.svelte',
	'routes/live/[id]/+page.svelte',
	'routes/live/event/[id]/[instance]/+page.svelte',
	'lib/components/parks/ParkCoursesMap.svelte',
	'lib/components/CourseLinesMap.svelte',
	'lib/components/CoursePreview3D.svelte',
];

/// Stack maps that turn and tilt, each with the way back to north-up.
const TURNS: Record<string, string> = {
	'lib/components/CoursePreview3D.svelte':
		'a 3D flight whose camera follows the course; Show the whole course puts it back north-up',
};

/// The Explore canvas is on the stack through MapBrowsePage, so it is held
/// north-up with the rest.
const NORTH_UP = [...ON_THE_STACK.filter((path) => !TURNS[path]), 'lib/components/parks/ParksMap.svelte'];

/// Maps that still draw a sheet or search shell of their own. Empty, and may
/// only shrink: an adopter removes itself, nothing joins.
const DRAWS_OWN_CHROME: Record<string, string> = {};

/// Maps that keep MapLibre's own control group, each with the reason.
const KEEPS_NAVIGATION_CONTROL: Record<string, string> = {
	'lib/components/RunMap.svelte':
		"a run's or a route's read-only track, whose compass stays; a park course's map (courseJump) takes the stack instead, pinned below",
	'lib/components/parks/ParksMap.svelte':
		'the Explore canvas, which adds the control only when rendered outside MapBrowsePage (no memory key)',
};

function walk(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const full = join(dir, entry.name);
		if (entry.isDirectory()) walk(full, out);
		else if (entry.name.endsWith('.svelte')) out.push(full);
	}
	return out;
}

const files = walk(SRC).map((f) => [relative(SRC, f), readFileSync(f, 'utf8')] as const);
const byPath = new Map(files);

test('every registered map surface renders MapControlStack and adds no NavigationControl', () => {
	for (const path of ON_THE_STACK) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is registered but missing; update ON_THE_STACK`);
		assert.match(source, /MapControlStack/, `${path} does not render MapControlStack`);
		assert.doesNotMatch(source, /NavigationControl/, `${path} adds MapLibre's NavigationControl beside the stack`);
	}
});

test('a map that keeps NavigationControl is listed with its reason, and the list is live', () => {
	for (const [path, source] of files) {
		if (path === STACK || !/NavigationControl/.test(source)) continue;
		assert.ok(
			KEEPS_NAVIGATION_CONTROL[path],
			`${path} adds NavigationControl; render MapControlStack instead, or list it in KEEPS_NAVIGATION_CONTROL with a reason`,
		);
	}
	for (const path of Object.keys(KEEPS_NAVIGATION_CONTROL)) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is exempted but missing; drop it from KEEPS_NAVIGATION_CONTROL`);
		assert.match(source, /NavigationControl/, `${path} no longer adds NavigationControl; drop its exemption`);
	}
});

test('the zoom pair and the round locate button are drawn by MapControlStack alone', () => {
	for (const [path, source] of files) {
		if (path === STACK || !/maplibregl\.Map\(/.test(source)) continue;
		assert.doesNotMatch(source, /-zoom-in"|-zoom-out"/, `${path} draws its own zoom button`);
		assert.doesNotMatch(source, />\s*near_me\s*</, `${path} draws its own locate button`);
	}
});

test('every map on the stack is held north-up by lockNorthUp, and no map shows a compass', () => {
	for (const path of NORTH_UP) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is registered but missing`);
		if (!/maplibregl\.Map\(/.test(source)) continue;
		assert.match(source, /lockNorthUp\(/, `${path} constructs a map without lockNorthUp`);
	}
	for (const path of Object.keys(TURNS)) {
		const source = byPath.get(path);
		assert.ok(source && ON_THE_STACK.includes(path), `${path} turns but is not on the stack; drop it from TURNS`);
		assert.doesNotMatch(source, /lockNorthUp\(/, `${path} is held north-up now; drop it from TURNS`);
		assert.match(source, /wholeCourseView\(/, `${path} turns with no way back to north-up`);
	}
	for (const [path, source] of files) {
		assert.doesNotMatch(source, /showCompass:\s*true/, `${path} shows MapLibre's compass; the stack has none`);
	}
});

test('the floating search bar and the sheet frame are MapSearchBar and MapSheet alone', () => {
	const own = ['lib/components/MapSearchBar.svelte', 'lib/components/MapSheet.svelte'];
	const shell = /\.[\w-]*(sheet|search)[\w-]*[^{}]*\{[^}]*position:\s*(absolute|fixed)/;
	for (const [path, source] of files) {
		if (own.includes(path) || !/MapControlStack|maplibregl\.Map\(/.test(source)) continue;
		if (DRAWS_OWN_CHROME[path]) {
			assert.ok(
				/class="grip"/.test(source) || shell.test(source),
				`${path} no longer draws its own chrome; drop it from DRAWS_OWN_CHROME`,
			);
			continue;
		}
		assert.doesNotMatch(source, /class="grip"/, `${path} draws its own sheet grip; render MapSheet`);
		assert.doesNotMatch(source, shell, `${path} positions its own sheet or search shell; render MapSheet or MapSearchBar`);
	}
});

test("a park course's RunMap is on the stack: the stack inside the map, no NavigationControl, north-up", () => {
	const source = byPath.get('lib/components/RunMap.svelte');
	assert.ok(source);
	assert.match(
		source,
		/class="run-map"[^>]*>\s*\{#if courseJump\}\s*<MapControlStack/,
		'the course map renders MapControlStack inside the map element, so its buttons are the map\'s',
	);
	assert.match(source, /if \(jumpControl\) lockNorthUp\(map\);\s*else map\.addControl\(new maplibregl\.NavigationControl\(\)/);
	assert.doesNotMatch(source, /iconControl\('map-where-i-am'/, 'locate is the stack\'s round button, not a MapLibre one');
});
