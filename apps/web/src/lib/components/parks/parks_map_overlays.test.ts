// Guard-rail: the parks maps keep their basemap credit on screen and their
// crowd pill opaque.
//
// MapTiler and OpenStreetMap both require "(c) MapTiler (c) OpenStreetMap
// contributors" visible whenever their map is. A park page's course preview,
// which floats over the foot of the screen, covered the lower part of its
// map, credit included (issue #1484). The "N parks" pill was filled with a
// 10-14% alpha tint, so the map's labels read through it (issue #1485). The placement and the fill live in CSS and in a
// MapLibre constructor, which no unit test can lay out, so this reads the
// source.
//
// Invocation:
//   npx tsx --test src/lib/components/parks/parks_map_overlays.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const srcRoot = resolve(import.meta.dirname, '../../..');
const read = (rel: string) => readFileSync(resolve(srcRoot, rel), 'utf8');

/** The body of the first CSS rule whose selector list contains `selector`. */
function ruleBody(css: string, selector: string, from = 0): string {
	const at = css.indexOf(selector, from);
	assert.ok(at >= 0, `no rule for ${selector}`);
	const open = css.indexOf('{', at);
	const close = css.indexOf('}', open);
	return css.slice(open + 1, close);
}

test("a park page's map keeps its credit and the stack at its foot, the one seat (issue #1631)", () => {
	const map = read('lib/components/parks/ParkCoursesMap.svelte');
	assert.doesNotMatch(map, /attributionControl:\s*false/, 'the default bottom-right credit stays, under the stack');
	assert.doesNotMatch(map, /AttributionControl\(\), 'top-left'/);
	// The stack takes the bottom seat every map takes: the page keeps the
	// map's foot clear of the floating course preview instead.
	assert.doesNotMatch(map, /\bedge=/);
	assert.doesNotMatch(map, /NavigationControl/);
});

test('the parks map keeps MapLibre\'s credit (it is never switched off there)', () => {
	const map = read('lib/components/parks/ParksMap.svelte');
	assert.doesNotMatch(map, /attributionControl:\s*false/);
});

test('every marker chip is filled opaque with the surface colour', () => {
	// Design B (decisions § 2663): one chip family, the park chip and the
	// "N parks" chip alike, so the map's labels never read through either
	// (issue #1485).
	const map = read('lib/components/parks/ParksMap.svelte');
	assert.match(ruleBody(map, ':global(.park-marker-chip) {'), /background:\s*var\(--color-surface\);/);
	assert.match(map, /span\('park-marker-chip park-pin-chip'\)/, 'the park chip is a marker chip');
	assert.match(map, /span\('park-marker-chip park-group-chip'\)/, 'and so is the group chip');
	// --color-surface is a solid colour in both themes, so the fill is opaque.
	const css = read('app.css');
	const surfaces = [...css.matchAll(/--color-surface:\s*([^;]+);/g)].map((x) => x[1].trim());
	assert.ok(surfaces.length >= 2, 'light and dark surface tokens found');
	for (const v of surfaces) assert.match(v, /^#[0-9A-Fa-f]{6}$/, `--color-surface ${v} is opaque`);
});

test('a park chip keeps its name on one line inside 168 px, cut with an ellipsis', () => {
	// Issue #1508: "First Landing State Park" wrapped to two lines and ran off the screen.
	const map = read('lib/components/parks/ParksMap.svelte');
	assert.match(ruleBody(map, ':global(.park-pin-chip) {'), /max-width:\s*10\.5rem;/);
	assert.match(ruleBody(map, ':global(.park-marker-chip) {'), /white-space:\s*nowrap;/);
	// A floor, not a fixed height, so the chip grows with the reader's text
	// size instead of spilling its tag and disc (the grouping box grows with
	// it: markerBox in map_marker_clamp.test.ts).
	assert.match(ruleBody(map, ':global(.park-marker-chip) {'), /min-height:\s*var\(--tap-target-min\);/);
	assert.doesNotMatch(ruleBody(map, ':global(.park-marker-chip) {'), /(^|[^-])height:/);
	assert.match(map, /parseFloat\(getComputedStyle\(document\.documentElement\)\.fontSize\)/, 'the root font size is read');
	assert.match(map, /markerBox\(rootFontPx\(\)\)/, 'the grouping box is read from the root font size');
	assert.match(map, /return chipEdgeShift\(x, chip, width, EDGE_MARGIN, chip \/ 2 - inset\);/, 'grouping reads the slid-in chips');
	// Issue #1556: a group is a count bubble, not a named pill, and its
	// marker sits on its anchor park, not its lead.
	assert.match(map, /const at = parks\[g\.anchor\];/, 'a marker sits on its group\'s anchor');
	assert.doesNotMatch(map, /park-group-place|park-group-zoom|mapPlaceMore/, 'a group bubble carries no place text');
	// The stem inset follows the chip's height, measured or (for grouping)
	// the box's, never a fixed 16 px (decisions § 2663).
	assert.match(map, /stemInset\(chipHeights\[i\] \?\? 0\)/, 'the clamp reads each chip\'s measured height');
	assert.match(map, /stemInset\(box\.chipHeight\)/, 'grouping reads the box\'s chip height');
	assert.doesNotMatch(map, /STEM_INSET/);
	const name = ruleBody(map, ':global(.park-pin-name) {');
	assert.match(name, /overflow:\s*hidden;/);
	assert.match(name, /text-overflow:\s*ellipsis;/);
	assert.match(name, /min-width:\s*0;/);
});

test("a park page's map offers every course again once the reader has moved it, round, in the stack", () => {
	const map = read('lib/components/parks/ParkCoursesMap.svelte');
	assert.doesNotMatch(map, /wholeViewControl/, 'no square MapLibre corner button (issue #1631 rule 3)');
	assert.match(map, /onwhole=\{backToFrame\}/, "the way back is the stack's round button");
	assert.match(map, /wholeShown=\{away\}/, 'shown only while the reader is away from the frame');
	assert.match(map, /new FramedView\(\(moved\) => \(away = moved\)\)/);
	assert.match(map, /view\.wentBack\(\);\s*frame\(true\);/, 'a press frames the courses and stays the reader\'s move');
	assert.match(map, /if \(!view\.claimed\) frame\(false\)/, 'courses landing later do not re-frame a claimed camera');
	assert.match(map, /selectedId \? 'parks\.mapJumpWholeCourse' : 'parks\.mapEveryCourse'/, 'named for what it frames');
});
