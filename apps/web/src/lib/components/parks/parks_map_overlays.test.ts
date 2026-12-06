// Guard-rail: the parks maps keep their basemap credit on screen and their
// crowd pill opaque.
//
// MapTiler and OpenStreetMap both require "(c) MapTiler (c) OpenStreetMap
// contributors" visible whenever their map is. On a phone the /parks List
// button (now the list sheet) floated over MapLibre's bottom-right corner, where the credit sits,
// and a park page's course preview, which floats over the foot of the screen,
// covered the lower part of its map, credit included (issue #1484). The "N
// parks" pill was filled with a 10-14% alpha tint, so the map's labels read
// through it (issue #1485). The placement and the fill live in CSS and in a
// MapLibre constructor, which no unit test can lay out, so this reads the
// source; the Playwright spec parks-map-first.spec.ts measures the boxes.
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

test('/parks lifts the map corners above the list sheet by its measured height', () => {
	const page = read('routes/parks/+page.svelte');
	assert.match(page, /bind:height=\{sheetHeight\}/, 'the sheet height is measured');
	assert.match(page, /style:--sheet-cover="\{sheetHeight\}px"/, 'and handed to the map pane');
	const phone = ruleBody(page, '.map-pane :global(.maplibregl-ctrl-bottom-right)');
	assert.match(phone, /bottom:\s*calc\(var\(--sheet-cover, 0px\) \+ var\(--space-xs\)\)/);
	// The sheet stands on the map's foot, so the corners must clear its whole height.
	assert.match(ruleBody(page, '.sheet-slot {'), /align-self:\s*end;/);
	const sheet = read('lib/components/parks/ParksSheet.svelte');
	assert.match(sheet, /bind:offsetHeight=\{height\}/, 'the sheet reports its own height');
	// The selector list names both bottom corners: a credit moved to the left must not slip under it.
	assert.match(page, /\.map-pane :global\(\.maplibregl-ctrl-bottom-left\),\s*\n\s*\.map-pane :global\(\.maplibregl-ctrl-bottom-right\) \{\n\s*bottom: calc/);
	// From 64rem the sheet sits beside the map, so the corners return to the foot.
	const wide = page.slice(page.indexOf('@media (min-width: 64rem)'));
	assert.match(ruleBody(wide, '.map-pane :global(.maplibregl-ctrl-bottom-right)'), /bottom:\s*0;/);
});

test("a park page's map puts its credit on the top edge, clear of the course preview", () => {
	const map = read('lib/components/parks/ParkCoursesMap.svelte');
	assert.match(map, /attributionControl:\s*false/, 'the default bottom-right credit is off');
	assert.match(map, /addControl\(new maplibregl\.AttributionControl\(\), 'top-left'\)/, 'and one is added top-left');
	// The zoom buttons hold the other top corner.
	assert.match(map, /NavigationControl\(\{ showCompass: false \}\), 'top-right'\)/);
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

test('the list sheet is filled opaque with the surface colour', () => {
	// It lies over the map's foot on a phone (issue #1548), so the map's labels
	// must not read through it, as with the chips (issue #1485).
	const sheet = read('lib/components/parks/ParksSheet.svelte');
	assert.match(ruleBody(sheet, '.parks-sheet {'), /background:\s*var\(--color-surface\);/);
	assert.doesNotMatch(ruleBody(sheet, '.parks-sheet {'), /#[0-9A-Fa-f]{3,8}\b/, 'no fixed hex');
});
