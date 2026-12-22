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
// And the map-page layout rules (issue #1631, decisions § 2989): the stack
// takes one seat, at the map's foot over what covers it, never pinned to the
// map's top (rule 7); and the way back to the framed view is the stack's round
// Whole course, not a labelled or square button in a MapLibre corner (rule 3).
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
	'lib/components/MapPointPicker.svelte',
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

/// Maps whose stats, notes and cards are MapSheet's content, with the stack
/// and the credit lifted above what the sheet covers.
const ON_THE_SHEET = ['lib/components/MapBrowsePage.svelte', 'routes/live/[id]/+page.svelte'];

/// Tool maps the sheet does not fit, each with the reason
/// (docs/features/explore_map.md § Page list).
const NO_SHEET: Record<string, string> = {
	'lib/components/RouteBuilder.svelte':
		"the builder's panel is the /routes/new form column (name, draw and generate controls, coordinates, the point list, Save), beside the map in a split pane and under it on a phone, never over it; a sheet over the canvas would cover the line being drawn",
	'lib/components/MapPointPicker.svelte':
		'a map framed inside a form (the privacy zone, a posted group run\'s meeting point), with the form\'s own rows under it; nothing floats over the map',
};

/// Maps that keep MapLibre's own control group, each with the reason.
const KEEPS_NAVIGATION_CONTROL: Record<string, string> = {
	'lib/components/RunMap.svelte':
		"a run's or a route's read-only track, whose compass stays; a park course's map (courseJump) takes the stack instead, pinned below",
	'lib/components/parks/ParksMap.svelte':
		'the Explore canvas, which adds the control only when rendered outside MapBrowsePage (no memory key)',
};

/// Stack maps still pinning the stack to the map's top (rule 7). May only
/// shrink.
const TOP_SEAT: Record<string, string> = {};

/// Stack maps whose way back to the framed view is still a MapLibre corner
/// button rather than the stack's round Whole course (rule 3). May only
/// shrink.
const WHOLE_VIEW_OFF_STACK: Record<string, string> = {};

/// Pages still reading the browser's inset themselves rather than through
/// `--safe-area-bottom` (rule 1: one owner). May only shrink.
const READS_THE_INSET_ITSELF: Record<string, string> = {};

const systemBarInset = /env\(safe-area-inset-bottom/;

const offStackWholeView = /wholeViewControl\(|class="maplibregl-ctrl maplibregl-ctrl-group/;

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

test("a park course's RunMap is on the stack: the stack inside the map with its Whole course, no NavigationControl, north-up", () => {
	const source = byPath.get('lib/components/RunMap.svelte');
	assert.ok(source);
	assert.match(
		source,
		/class="run-map"[^>]*>\s*\{#if courseJump\}\s*<MapControlStack/,
		'the course map renders MapControlStack inside the map element, so its buttons are the map\'s',
	);
	assert.match(source, /if \(jumpControl\) lockNorthUp\(map\);\s*else map\.addControl\(new maplibregl\.NavigationControl\(\)/);
	assert.doesNotMatch(source, /iconControl\('map-where-i-am'/, 'locate is the stack\'s round button, not a MapLibre one');
	assert.match(
		source,
		/<MapControlStack\s+idPrefix="run-map"[\s\S]{0,300}?onwhole=\{[\s\S]{0,200}?wholeShown=\{awayFromCourse\}/,
		'Whole course is the stack\'s round button, shown once the camera has left the whole course (rule 3)',
	);
	assert.match(source, /if \(!jumpControl\) \{\s*const wholeView = wholeViewControl\(/, 'a course map adds no whole-view button in a MapLibre corner');
});

test('a map on the sheet renders MapSheet and lifts the stack and the credit by what it covers', () => {
	for (const path of ON_THE_SHEET) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is registered but missing; update ON_THE_SHEET`);
		assert.match(source, /<MapSheet\b[\s\S]{0,600}?bind:cover=\{(\w+)\}/, `${path} does not bind MapSheet's cover`);
		const cover = /<MapSheet\b[\s\S]{0,600}?bind:cover=\{(\w+)\}/.exec(source)![1];
		assert.ok(
			source.includes(`style:--sheet-cover="{${cover}}px"`),
			`${path} does not hand the sheet's cover to the map as --sheet-cover`,
		);
		assert.match(
			source,
			/maplibregl-ctrl-bottom-right\)[^{]*\{\s*bottom:\s*var\(--sheet-cover/,
			`${path} leaves the basemap credit under the sheet`,
		);
		assert.match(
			source,
			/@media \(min-width: 64rem\)[\s\S]*--sheet-cover:\s*0px/,
			`${path} lifts the stack on a wide screen, where the sheet stands beside the map`,
		);
	}
});

test('the sheet and a card floating over a map end above the system bar (rule 1)', () => {
	const sheet = byPath.get('lib/components/MapSheet.svelte');
	assert.ok(sheet);
	const phone = sheet.slice(sheet.indexOf('<style>'), sheet.indexOf('@media (min-width: 64rem)'));
	assert.match(
		phone,
		/\.sheet\s*\{[^}]*padding:[^;]*var\(--safe-area-bottom\)/,
		'MapSheet lies on the viewport foot on a phone and does not pad --safe-area-bottom',
	);
	const fixedCard = /\{[^{}]*position:\s*fixed;[^{}]*\}/g;
	for (const [path, source] of files) {
		if (path === STACK || !/<MapControlStack\b|maplibregl\.Map\(|Map\.svelte'/.test(source)) continue;
		const style = source.slice(source.lastIndexOf('<style>'));
		for (const block of style.match(fixedCard) ?? []) {
			if (!/(?<![-\w])(inset-block-end|bottom):/.test(block) && !/inset:\s*auto\s/.test(block)) continue;
			assert.match(
				block,
				READS_THE_INSET_ITSELF[path] ? systemBarInset : /var\(--safe-area-bottom\)/,
				`${path} pins a card to the viewport foot over a map without padding --safe-area-bottom`,
			);
		}
	}
});

test('the system bar inset has one owner, --safe-area-bottom (rule 1)', () => {
	const tokens = readFileSync(join(SRC, 'app.css'), 'utf8');
	assert.equal(
		(tokens.match(/--safe-area-bottom:/g) ?? []).length,
		1,
		'app.css declares --safe-area-bottom once, so a page or a test that sets it moves everything that pads it',
	);
	assert.match(
		tokens,
		/--safe-area-bottom:\s*env\(safe-area-inset-bottom, 0px\);/,
		'--safe-area-bottom is the inset the browser reports, and 0 where it reports none',
	);
	assert.equal((tokens.match(systemBarInset) ?? []).length, 1, 'app.css reads the inset in the token alone');
	for (const [path, source] of files) {
		if (!systemBarInset.test(source)) continue;
		assert.ok(
			READS_THE_INSET_ITSELF[path],
			`${path} reads env(safe-area-inset-bottom) itself; pad var(--safe-area-bottom), which the seat's e2e measures`,
		);
	}
	for (const path of Object.keys(READS_THE_INSET_ITSELF)) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is listed but missing; drop it from READS_THE_INSET_ITSELF`);
		assert.match(source, systemBarInset, `${path} pads the token now; drop it from READS_THE_INSET_ITSELF`);
	}
});

test("the live page's runner, stats and cards are the sheet's content, not blocks above the map", () => {
	const source = byPath.get('routes/live/[id]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('<style>'));
	const open = markup.indexOf('<MapSheet');
	const close = markup.indexOf('</MapSheet>');
	assert.ok(open > 0 && close > open, 'the live page renders no MapSheet');
	for (const part of ['class="live-strip"', 'class="conclusion-card"', 'class="cutoff-card"', 'class="return-card"']) {
		const at = markup.indexOf(part);
		assert.ok(at > open && at < close, `${part} is outside the live page's sheet`);
		assert.equal(markup.indexOf(part, at + 1), -1, `${part} is drawn twice`);
	}
	assert.equal(
		(source.match(/offset: aboveSheet\(\)/g) ?? []).length,
		(source.match(/\bmap\.(easeTo|panTo|jumpTo)\(/g) ?? []).length,
		'every move to the runner centres them above the sheet; jumpTo takes no offset',
	);
	assert.ok(markup.indexOf('class="live-map-wrap"') < open, 'the map pane comes first, as on the template');
});

test("the live page's grip says what a tap does to the stats, in every locale", () => {
	const source = byPath.get('routes/live/[id]/+page.svelte');
	assert.ok(source);
	assert.ok(
		source.includes("gripLabel={sheetOpen ? m('live.hideStats') : m('live.showStats')}"),
		'the grip is named by live.showStats / live.hideStats, not by the region or by Explore\'s list strings',
	);
	const dir = join(SRC, 'lib/i18n/locales');
	for (const file of readdirSync(dir).filter((name) => name.endsWith('.ts'))) {
		const catalogue = readFileSync(join(dir, file), 'utf8');
		const value = (key: string) => new RegExp(`"${key.replace('.', '\\.')}": "([^"]+)"`).exec(catalogue)?.[1];
		const labels = [value('live.showStats'), value('live.hideStats'), value('live.liveStatsAria')];
		assert.ok(labels.every(Boolean), `${file} is missing a grip string`);
		assert.equal(new Set(labels).size, 3, `${file} names the grip's two states and the stats group alike`);
	}
});

test('a tool map the sheet does not fit says why, and the list is live', () => {
	for (const [path, reason] of Object.entries(NO_SHEET)) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is listed but missing; drop it from NO_SHEET`);
		assert.ok(reason.length > 40, `${path} needs a reason`);
		assert.ok(ON_THE_STACK.includes(path) && !ON_THE_SHEET.includes(path), `${path} is listed twice`);
		assert.doesNotMatch(source, /<MapSheet\b/, `${path} renders MapSheet now; move it to ON_THE_SHEET`);
	}
});

test('the control stack takes one seat, at the map\'s foot (rule 7)', () => {
	for (const [path, source] of files) {
		if (!/<MapControlStack\b[^>]*\bedge="top"/.test(source)) continue;
		assert.ok(TOP_SEAT[path], `${path} pins MapControlStack to the map's top; keep the map's foot clear instead`);
	}
	for (const path of Object.keys(TOP_SEAT)) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is listed but missing; drop it from TOP_SEAT`);
		assert.match(source, /<MapControlStack\b[^>]*\bedge="top"/, `${path} takes the bottom seat now; drop it from TOP_SEAT`);
	}
});

test('a stack map goes back to its frame through the stack\'s round button (rule 3)', () => {
	for (const path of ON_THE_STACK) {
		const source = byPath.get(path);
		assert.ok(source);
		if (!offStackWholeView.test(source)) continue;
		assert.ok(
			WHOLE_VIEW_OFF_STACK[path],
			`${path} draws its way back to the framed view in a MapLibre corner; pass onwhole and wholeShown to MapControlStack`,
		);
	}
	for (const path of Object.keys(WHOLE_VIEW_OFF_STACK)) {
		const source = byPath.get(path);
		assert.ok(source && ON_THE_STACK.includes(path), `${path} is listed but not a stack map; drop it`);
		assert.match(source, offStackWholeView, `${path} uses the stack's Whole course now; drop it from WHOLE_VIEW_OFF_STACK`);
	}
});
