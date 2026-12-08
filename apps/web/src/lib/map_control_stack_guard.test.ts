// Guard-rail: every map draws one control column, MapControlStack (decisions
// § 2881, § 2887). A map that adds MapLibre's NavigationControl beside it, or
// draws its own zoom or locate button, gives the reader two looks for one
// job, which is what the tool maps had before they adopted the stack.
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
];

/// Maps that keep MapLibre's own control group, each with the reason.
const KEEPS_NAVIGATION_CONTROL: Record<string, string> = {
	'lib/components/RunMap.svelte':
		'a read-only track with a whole-course jump in the same MapLibre control group; its stack is owed with the mobile tool maps',
	'lib/components/CourseLinesMap.svelte': 'a course editor in a dialog; its stack is owed with the mobile tool maps',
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
