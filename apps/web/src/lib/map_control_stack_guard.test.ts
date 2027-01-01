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
// And the sweep's inventory (issue #1631's last line, decisions § 3138): every
// page that reaches a MapLibre map is in MAP_PAGES with the maps it hosts and
// the e2e spec measuring its stack's seat, or the reason it has none, so a new
// map page fails until it is placed. What a page still owes the rules is in
// OWED, which may only shrink.
//
// Invocation:
//   pnpm exec tsx --test src/lib/map_control_stack_guard.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { dirname, join, normalize, relative, resolve } from 'node:path';
import { stripComments } from '#lib/core/strip_comments.ts';

/** Characters replaced by spaces, newlines kept. */
const blank = (text: string) => text.replace(/[^\n]/g, ' ');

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
		"a run's or a route's read-only track, whose compass stays; a park course's or a catalogue segment's map (courseJump) takes the stack instead, pinned below",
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

const RECORDED_TRACK =
	"a recorded track drawn by RunMap, which keeps MapLibre's group and has no stack to seat (KEEPS_NAVIGATION_CONTROL)";
const EVENT_EDITOR =
	'no map is ever drawn here: EventEditor shows the course lines editor for a saved event only, and this page opens it on a new one (clubs/club-page-rules.spec.ts sees none); a saved one is measured on /clubs/[slug]/events/[id]';
const PREVIEW_SEAT = { spec: 'routes/preview-dialog-seat.spec.ts', stack: 'course-preview-controls' };

type MapPage = {
	/// The files constructing a MapLibre map this page reaches, read from its imports.
	hosts: string[];
	/// The spec under tests-e2e measuring this page's stack, and the stack's test id.
	seat?: { spec: string; stack: string };
	/// Why a map on this page has no seat measurement of its own.
	unmeasured?: string;
};

/// Every page that shows a map (docs/features/explore_map.md § Web map pages).
const MAP_PAGES: Record<string, MapPage> = {
	'routes/explore/+page.svelte': {
		hosts: ['lib/components/parks/ParksMap.svelte'],
		seat: { spec: 'explore/page.spec.ts', stack: 'explore-controls' },
	},
	'routes/parks/[region]/[park]/+page.svelte': {
		hosts: ['lib/components/parks/ParkCoursesMap.svelte'],
		seat: { spec: 'parks/parks-map-first.spec.ts', stack: 'park-overview-map-controls' },
	},
	'routes/parks/[region]/[park]/[course]/+page.svelte': {
		hosts: ['lib/components/RunMap.svelte'],
		seat: { spec: 'parks/park-course-where-i-am.spec.ts', stack: 'run-map-controls' },
	},
	'routes/routes/new/+page.svelte': {
		hosts: ['lib/components/RouteBuilder.svelte'],
		seat: { spec: 'routes/builder.spec.ts', stack: 'route-builder-controls' },
	},
	'routes/live/[id]/+page.svelte': {
		hosts: ['routes/live/[id]/+page.svelte'],
		seat: { spec: 'live/recenter.spec.ts', stack: 'live-controls' },
	},
	'routes/live/event/[id]/[instance]/+page.svelte': {
		hosts: ['routes/live/event/[id]/[instance]/+page.svelte'],
		seat: { spec: 'live/event-zoom.spec.ts', stack: 'live-event-controls' },
	},
	'routes/settings/privacy/+page.svelte': {
		hosts: ['lib/components/MapPointPicker.svelte'],
		seat: { spec: 'settings/privacy-zones-picker.spec.ts', stack: 'privacy-zone-controls' },
	},
	'routes/group-runs/new/+page.svelte': {
		hosts: ['lib/components/MapPointPicker.svelte'],
		seat: { spec: 'social/group-runs.spec.ts', stack: 'group-run-pin-controls' },
	},
	'routes/events/[id]/+page.svelte': {
		hosts: ['lib/components/MapPointPicker.svelte'],
		seat: { spec: 'social/group-runs.spec.ts', stack: 'group-run-pin-controls' },
	},
	'routes/clubs/[slug]/events/[id]/+page.svelte': {
		hosts: ['lib/components/CourseLinesMap.svelte'],
		seat: { spec: 'clubs/event-course-lines.spec.ts', stack: 'course-gate-map-controls' },
	},
	'routes/clubs/[slug]/events/new/+page.svelte': { hosts: ['lib/components/CourseLinesMap.svelte'], unmeasured: EVENT_EDITOR },
	'routes/clubs/[slug]/+page.svelte': { hosts: ['lib/components/CourseLinesMap.svelte'], unmeasured: EVENT_EDITOR },
	'routes/routes/[id]/+page.svelte': {
		hosts: ['lib/components/CoursePreview3D.svelte', 'lib/components/RunMap.svelte'],
		seat: { spec: 'routes/course-preview-3d.spec.ts', stack: 'course-preview-controls' },
		unmeasured: RECORDED_TRACK,
	},
	'routes/share/route/[id]/+page.svelte': {
		hosts: ['lib/components/CoursePreview3D.svelte', 'lib/components/RunMap.svelte'],
		seat: PREVIEW_SEAT,
		unmeasured: RECORDED_TRACK,
	},
	'routes/runs/[id]/+page.svelte': {
		hosts: ['lib/components/CoursePreview3D.svelte', 'lib/components/RunMap.svelte'],
		seat: PREVIEW_SEAT,
		unmeasured: RECORDED_TRACK,
	},
	'routes/races/[id]/+page.svelte': { hosts: ['lib/components/CoursePreview3D.svelte'], seat: PREVIEW_SEAT },
	'routes/segments/[id]/+page.svelte': {
		hosts: ['lib/components/RunMap.svelte'],
		seat: { spec: 'routes/segment-catalogue-browse.spec.ts', stack: 'run-map-controls' },
	},
	'routes/share/course/[region]/[park]/[course]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
	'routes/share/run/[id]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
	'routes/u/[id]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
};

const FRAMED_IN_A_FORM = "a map framed in a form, under that form's own label; the page is the form";
const ONE_SECTION = 'the map is one section of a page about something else, whose heading belongs to the whole page';
const DETAILS_COLUMN = 'the heading leads the details column beside the map, not a block over it; the 3D preview is a dialog titled by its own bar';

/// Rule 2, the title in one row with the way back and nothing else over the
/// map: the spec measuring it on each page, or why the page has no such row.
const HEADING_ROW: Record<string, { spec: string } | { why: string }> = {
	'routes/explore/+page.svelte': { spec: 'explore/page.spec.ts' },
	'routes/parks/[region]/[park]/+page.svelte': { spec: 'parks/parks-map-first.spec.ts' },
	'routes/parks/[region]/[park]/[course]/+page.svelte': { spec: 'parks/park-course-pages.spec.ts' },
	'routes/segments/[id]/+page.svelte': { spec: 'routes/segment-catalogue-browse.spec.ts' },
	'routes/live/[id]/+page.svelte': { spec: 'live/page-rules.spec.ts' },
	'routes/live/event/[id]/[instance]/+page.svelte': { why: 'the map is a card beside the leaderboard, or under it on a phone; the heading belongs to the board' },
	'routes/routes/new/+page.svelte': { why: 'the heading leads the form column, beside the map or under it, never over it' },
	'routes/settings/privacy/+page.svelte': { why: FRAMED_IN_A_FORM },
	'routes/group-runs/new/+page.svelte': { why: FRAMED_IN_A_FORM },
	'routes/events/[id]/+page.svelte': { why: FRAMED_IN_A_FORM },
	'routes/clubs/[slug]/events/[id]/+page.svelte': { why: ONE_SECTION },
	'routes/clubs/[slug]/events/new/+page.svelte': { why: EVENT_EDITOR },
	'routes/clubs/[slug]/+page.svelte': { why: EVENT_EDITOR },
	'routes/routes/[id]/+page.svelte': { why: DETAILS_COLUMN },
	'routes/runs/[id]/+page.svelte': { why: DETAILS_COLUMN },
	'routes/share/route/[id]/+page.svelte': { why: ONE_SECTION },
	'routes/share/run/[id]/+page.svelte': { why: ONE_SECTION },
	'routes/share/course/[region]/[park]/[course]/+page.svelte': { why: ONE_SECTION },
	'routes/u/[id]/+page.svelte': { why: ONE_SECTION },
	'routes/races/[id]/+page.svelte': { why: 'the page has no map of its own; the 3D preview is a dialog titled by its own bar' },
};

/// RunMap pages that give it `courseJump`, which puts it on the stack.
const COURSE_MAP_PAGES = ['routes/parks/[region]/[park]/[course]/+page.svelte', 'routes/segments/[id]/+page.svelte'];

type Owed = { rule: number; still: RegExp; why: string };

/// What the 2026-12-21 sweep left against the seven rules, each with the
/// source that shows it is still there. May only shrink: a fix drops its
/// entry, nothing joins.
const OWED: Record<string, Owed[]> = {};

const systemBarInset = /env\(safe-area-inset-bottom/;

const offStackWholeView = /wholeViewControl\(|class=(?:"|\{\[\s*')maplibregl-ctrl maplibregl-ctrl-group/;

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
		assert.doesNotMatch(source, /class=(?:"|\{\[\s*')grip["']/, `${path} draws its own sheet grip; render MapSheet`);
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

/// Where an element whose static classes are exactly `names` opens: quoted, or
/// first in the array a conditional class makes of the attribute.
function classIs(names: string): RegExp {
	return new RegExp(`class=(?:"${names}"|\\{\\[\\s*'${names}',)`, 'g');
}

test("the live page's runner, stats and cards are the sheet's content, not blocks above the map", () => {
	const source = byPath.get('routes/live/[id]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('<style>'));
	const open = markup.indexOf('<MapSheet');
	const close = markup.indexOf('</MapSheet>');
	assert.ok(open > 0 && close > open, 'the live page renders no MapSheet');
	for (const part of ['live-strip', 'conclusion-card', 'cutoff-card', 'return-card']) {
		const drawn = [...markup.matchAll(classIs(part))];
		assert.equal(drawn.length, 1, `class="${part}" is drawn ${drawn.length} times`);
		assert.ok(drawn[0].index > open && drawn[0].index < close, `class="${part}" is outside the live page's sheet`);
	}
	assert.equal(
		(source.match(/offset: aboveSheet\(\)/g) ?? []).length,
		(source.match(/\bmap\.(easeTo|panTo|jumpTo)\(/g) ?? []).length,
		'every move to the runner centres them above the sheet; jumpTo takes no offset',
	);
	assert.ok(markup.indexOf('class="live-map-wrap"') < open, 'the map pane comes first, as on the template');
});

test("the live page's own-location button is the stack's locate seat, and Re-centre its top round button", () => {
	const source = byPath.get('routes/live/[id]/+page.svelte');
	assert.ok(source);
	assert.doesNotMatch(source, /GeolocateControl/, "MapLibre's own locate control stands in the top corner, outside the stack's seat (rule 7)");
	assert.doesNotMatch(source, /addControl\(/, 'the live map adds no MapLibre control of its own; the stack is the only one');
	const stack = /<MapControlStack[^>]*?\/>/s.exec(source.replace(/=>/g, '='))?.[0] ?? '';
	assert.match(stack, /onlocate=\{\(\) = void showWhereIAm\(\)\}/, "the locate seat shows the reader's own place, as on every stack map");
	assert.doesNotMatch(stack, /locateLabel|holdLocateSeat/, 'the locate seat keeps its shared name and is always there');
	assert.match(stack, /onwhole=\{recentreOnRunner\}/, 'Re-centre is the round button at the top of the stack');
	assert.match(stack, /wholeLabel=\{m\('live\.recentre'\)\}/);
	assert.match(stack, /wholeShown=\{userPanned && !!latestPosition\}/, 'Re-centre shows once the reader has moved the map');
	assert.match(source, /locateReader\(navigator\)/, 'the shared locate helper finds the reader');
	assert.match(source, /readerPlaceElement\(\)/, "the reader's place is the shared dot");
	assert.match(source, /Math\.max\(map\.getZoom\(\), LOCATE_ZOOM\)/, 'locating never zooms out');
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

/// Maps no reader sees, so no page hosts them, each with the reason.
const OFFSCREEN: Record<string, string> = {
	'lib/components/course_preview/flyover_video_export.ts':
		'the offscreen renderer the flyover video export records frame by frame (map_baseline_guard.test.ts registers it as still)',
};

function walkModules(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const full = join(dir, entry.name);
		if (entry.isDirectory()) walkModules(full, out);
		else if (/\.(svelte|ts)$/.test(entry.name) && !/\.(test|d)\.ts$/.test(entry.name)) out.push(full);
	}
	return out;
}

const modules = new Map(walkModules(SRC).map((f) => [relative(SRC, f), readFileSync(f, 'utf8')] as const));

/// The module a specifier names, among the paths `graph` holds: a `#lib` alias path, or
/// a relative path, with or without its `.ts` / `.svelte.ts` ending.
function resolveImport(graph: ReadonlyMap<string, string>, from: string, spec: string): string | null {
	const base = spec.startsWith('#lib/')
		? `lib/${spec.slice(5)}`
		: spec.startsWith('$lib/')
			? `lib/${spec.slice(5)}`
			: spec.startsWith('.')
				? normalize(join(dirname(from), spec))
				: null;
	if (base === null) return null;
	for (const path of [base, `${base}.ts`, `${base}.svelte.ts`, `${base}.svelte`, `${base}/index.ts`]) {
		if (graph.has(path)) return path;
	}
	return null;
}

/// Every file constructing a MapLibre map that `start` reaches through its
/// imports: static, dynamic and side-effect ones, through Svelte components
/// and `.ts` / `.svelte.ts` modules alike. A type-only import loads nothing.
function mapsReached(graph: ReadonlyMap<string, string>, start: string): string[] {
	const seen = new Set<string>();
	const queue = [start];
	while (queue.length > 0) {
		const path = queue.pop()!;
		if (seen.has(path)) continue;
		seen.add(path);
		const source = graph.get(path)!.replace(/\bimport\s+type\b[^;]*;/g, '');
		for (const [, spec] of source.matchAll(/(?:\bfrom|\bimport\(|\bimport)\s*['"]([^'"]+)['"]/g)) {
			const target = resolveImport(graph, path, spec);
			if (target) queue.push(target);
		}
	}
	return [...seen].filter((path) => /maplibregl\.Map\(/.test(graph.get(path)!)).sort();
}

const isRoot = (path: string) => /(^|\/)\+(page|layout)\.svelte$/.test(path);

test('mapsReached follows layouts, .ts helpers, dynamic and extensionless imports, and no type-only import', () => {
	const MAP = 'new maplibregl.Map({ container });';
	const graph = new Map([
		['routes/a/+page.svelte', "<script>import Card from '#lib/components/Card.svelte';</script>"],
		['lib/components/Card.svelte', "<script>import { build } from '#lib/geo/build.ts';</script>"],
		['lib/geo/build.ts', `import './side.ts';\nexport const build = () => ${MAP}`],
		['lib/geo/side.ts', 'export {};'],
		['routes/b/+layout.svelte', "<script>import { mount } from './mount';</script>"],
		['routes/b/mount.svelte.ts', `export const mount = () => ${MAP}`],
		['routes/b/+page.svelte', '<p>no map of its own</p>'],
		['routes/c/+page.svelte', "<script>const load = () => import('../../lib/components/Lazy.svelte');</script>"],
		['lib/components/Lazy.svelte', `<script>${MAP}</script>`],
		['routes/d/+page.svelte', "<script lang=\"ts\">import type { Built } from '#lib/geo/build.ts';</script>"],
		['routes/e/+page.svelte', "<script>import maplibregl from 'maplibre-gl';</script>"],
	]);
	assert.deepEqual(mapsReached(graph, 'routes/a/+page.svelte'), ['lib/geo/build.ts'], 'a map built by a .ts helper a component imports');
	assert.deepEqual(mapsReached(graph, 'routes/b/+layout.svelte'), ['routes/b/mount.svelte.ts'], 'a layout, through an extensionless .svelte.ts import');
	assert.deepEqual(mapsReached(graph, 'routes/c/+page.svelte'), ['lib/components/Lazy.svelte'], 'a dynamic import by relative path');
	assert.deepEqual(mapsReached(graph, 'routes/d/+page.svelte'), [], 'a type-only import loads no map');
	assert.deepEqual(mapsReached(graph, 'routes/e/+page.svelte'), [], 'a package import is no file in the tree');
	assert.deepEqual([...graph.keys()].filter(isRoot).sort(), [
		'routes/a/+page.svelte',
		'routes/b/+layout.svelte',
		'routes/b/+page.svelte',
		'routes/c/+page.svelte',
		'routes/d/+page.svelte',
		'routes/e/+page.svelte',
	]);
});

test('every page or layout that reaches a map is in MAP_PAGES with the maps it hosts, and every entry is live (issue #1631)', () => {
	const reached = new Map<string, string[]>();
	for (const path of modules.keys()) {
		if (!isRoot(path)) continue;
		const hosts = mapsReached(modules, path).filter((host) => !OFFSCREEN[host]);
		if (hosts.length > 0) reached.set(path, hosts);
	}
	for (const [path, hosts] of reached) {
		assert.ok(
			MAP_PAGES[path],
			`${path} shows a map (${hosts.join(', ')}) and is not in MAP_PAGES: add it with the spec measuring its stack's seat, and a row to docs/features/explore_map.md § Web map pages`,
		);
		assert.deepEqual([...MAP_PAGES[path].hosts].sort(), hosts, `${path} reaches other maps than MAP_PAGES lists`);
	}
	for (const path of Object.keys(MAP_PAGES)) {
		assert.ok(reached.has(path), `${path} reaches no map any more; drop it from MAP_PAGES`);
	}
	for (const [path, why] of Object.entries(OFFSCREEN)) {
		assert.match(modules.get(path) ?? '', /maplibregl\.Map\(/, `${path} builds no map any more; drop it from OFFSCREEN`);
		assert.ok(why.length > 40, `${path} needs a reason`);
	}
});

test('every map a page hosts is on the stack or keeps MapLibre\'s group for a listed reason', () => {
	for (const [path, page] of Object.entries(MAP_PAGES)) {
		for (const host of page.hosts) {
			assert.ok(
				ON_THE_STACK.includes(host) || KEEPS_NAVIGATION_CONTROL[host],
				`${path} hosts ${host}, which is neither in ON_THE_STACK nor in KEEPS_NAVIGATION_CONTROL`,
			);
		}
	}
	for (const path of COURSE_MAP_PAGES) {
		assert.match(byPath.get(path) ?? '', /<RunMap\b[^>]*\{courseJump\}/, `${path} no longer gives RunMap courseJump; drop it from COURSE_MAP_PAGES`);
	}
});

test('a course map page has Where I am on the stack and says a refused location on the page', () => {
	for (const path of COURSE_MAP_PAGES) {
		const source = byPath.get(path) ?? '';
		const tag = /<RunMap\b[^>]*\{courseJump\}[^>]*>/.exec(source)?.[0] ?? '';
		assert.match(tag, /\swhereIAm(?=[\s/>])/, `${path}: its course map has no Where I am on the stack (rule 3)`);
		assert.match(tag, /\sbind:locateNote(?=[\s/>])/, `${path}: nothing reads the map's refused or failed location`);
		assert.match(
			source,
			/\brole="status">\s*\{#if locateNote\}\s*<p\b[^>]*>\s*\{locateNote\}\s*<\/p>/,
			`${path}: the refused or failed location is not said on the page as a status note`,
		);
	}
});

type SpecUnit = { kind: 'test' | 'helper' | 'other'; name: string; text: string };

/// A spec cut into its tests and its helper functions, comments dropped. A
/// unit runs from its opening line to the closing line at the same indent;
/// while it is open nothing indented deeper opens another, so a
/// `test.skip(...)` or an arrow helper inside a test stays that test's. A
/// `test.describe` holds nothing: its tests and helpers are units of their own.
function specUnits(text: string): SpecUnit[] {
	const units: SpecUnit[] = [];
	let indent = -1;
	for (const line of stripComments(text).split('\n')) {
		const depth = /^\s*/.exec(line)![0].length;
		const helper = /^\s*(?:export\s+)?(?:async\s+)?function\s+(\w+)/.exec(line) ?? /^\s*const\s+(\w+)\s*=\s*(?:async\s*)?\(/.exec(line);
		const isTest = /^\s*test(?:\.(?:only|fail|slow))?\(/.test(line);
		const other = /^\s*test\.\w+/.test(line);
		if ((helper || isTest || other) && (indent < 0 || depth <= indent)) {
			units.push({ kind: isTest ? 'test' : helper ? 'helper' : 'other', name: helper?.[1] ?? '', text: '' });
			indent = /^\s*test\.describe\b/.test(line) || /[;]\s*$/.test(line) ? -1 : depth;
			units[units.length - 1].text += `${line}\n`;
			continue;
		}
		if (indent < 0) continue;
		units[units.length - 1].text += `${line}\n`;
		if (depth === indent && /^\s*\}\)?;?\s*$/.test(line)) indent = -1;
	}
	return units;
}

/// Whether a `goto` in `text` opens `route` (`/parks/[region]/[park]`): a
/// quoted or template path, or a constant the spec declares as one, read
/// without its query, a `${...}` standing for one `[param]` segment.
function opensRoute(text: string, spec: string, route: string): boolean {
	const want = route.split('/');
	for (const [, quote, literal, name] of text.matchAll(/\.goto\(\s*(?:(['"`])((?:(?!\1).)*)\1|([A-Za-z_]\w*)\s*[,)])/g)) {
		let path: string | undefined = literal;
		if (quote === undefined) {
			path = new RegExp(`const ${name} = (['"\`])((?:(?!\\1).)*)\\1`).exec(spec)?.[2];
		}
		if (path === undefined) continue;
		const got = path
			.replace(/\$\{[^{}]*\}/g, '\u0000')
			.replace(/[?#].*$/, '')
			.split('/');
		if (got.length !== want.length) continue;
		if (got.every((part, n) => (/^\[.+\]$/.test(want[n]) ? part.length > 0 : part === want[n]))) return true;
	}
	return false;
}

/// The seat rule: one test both opens the page (a `goto` of its route) and
/// measures that page's stack (the stack's test id, and `expectStackSeat(`
/// or a measured foot), in its own body or in a helper function it calls by
/// name. The id and the call appearing somewhere in the spec is not enough.
function measuresSeatOn(spec: string, route: string, stack: string): boolean {
	const units = specUnits(spec);
	const helpers = units.filter((unit) => unit.kind === 'helper');
	return units
		.filter((unit) => unit.kind === 'test')
		.some((unit) => {
			const body = unit.text + helpers.filter((h) => new RegExp(`\\b${h.name}\\(`).test(unit.text)).map((h) => h.text).join('');
			return (
				opensRoute(body, spec, route) &&
				body.includes(`'${stack}'`) &&
				/expectStackSeat\(|getBoundingClientRect\(\)\.bottom/.test(body)
			);
		});
}

const routeOf = (page: string) => `/${page.replace(/^routes\//, '').replace(/\/?\+page\.svelte$/, '')}`;

test('the seat rule wants the measurement in a test that opens the page, through a helper too', () => {
	const measure = "await expectStackSeat(page.getByTestId('x-controls'));";
	const inTest = `test('seat', async ({\n\tpage,\n}) => {\n\tawait page.goto(\`/things/\${id}?tab=map\`);\n\ttest.skip(!ok, 'needs webgl');\n\t${measure}\n});\n`;
	assert.ok(measuresSeatOn(inTest, '/things/[id]', 'x-controls'), 'a test that opens the page and measures');
	assert.ok(!measuresSeatOn(inTest, '/things/[id]/edit', 'x-controls'), 'a deeper route is another page');
	assert.ok(!measuresSeatOn(inTest, '/things/[id]', 'y-controls'), "another stack's id");

	const apart = `test('opens', async ({ page }) => {\n\tawait page.goto('/things/1');\n});\ntest('measures another page', async ({ page }) => {\n\tawait page.goto('/other');\n\t${measure}\n});\n`;
	assert.ok(!measuresSeatOn(apart, '/things/[id]', 'x-controls'), 'the goto in one test and the measurement in another');

	const mention = `test('opens', async ({ page }) => {\n\tawait page.goto('/things/1');\n\tawait expect(page.getByTestId('x-controls')).toBeVisible();\n});\n// expectStackSeat( is mentioned here\n`;
	assert.ok(!measuresSeatOn(mention, '/things/[id]', 'x-controls'), 'the id in a test that never measures');

	const helper = `async function fill(page: Page) {\n\t${measure}\n}\ntest('posts', async ({ page }) => {\n\tawait page.goto('/things/new');\n\tawait fill(page);\n});\n`;
	assert.ok(measuresSeatOn(helper, '/things/new', 'x-controls'), 'the measurement in a helper the test calls');
	assert.ok(!measuresSeatOn(helper.replace('await fill(page);', ''), '/things/new', 'x-controls'), 'a helper no test calls');

	const opener = `const PATH = \`/things/\${ID}\`;\ntest.describe('x', () => {\n\tasync function open(page: Page) {\n\t\tawait page.goto(PATH);\n\t}\n\ttest('seat', async ({ page }) => {\n\t\tawait open(page);\n\t\t${measure}\n\t});\n});\n`;
	assert.ok(measuresSeatOn(opener, '/things/[id]', 'x-controls'), 'the goto in a helper, by a constant path');
	assert.equal(routeOf('routes/parks/[region]/[park]/+page.svelte'), '/parks/[region]/[park]');
});

test("a map page's stack has its seat measured by an e2e test that opens that page, or says why not", () => {
	const E2E = resolve(SRC, '..', 'tests-e2e');
	for (const [path, page] of Object.entries(MAP_PAGES)) {
		const onStack =
			page.hosts.some((host) => ON_THE_STACK.includes(host)) ||
			COURSE_MAP_PAGES.includes(path) ||
			/<MapBrowsePage\b/.test(byPath.get(path)!);
		const recorded = page.hosts.includes('lib/components/RunMap.svelte') && !COURSE_MAP_PAGES.includes(path);
		assert.ok(page.seat || page.unmeasured, `${path} names neither a seat spec nor a reason`);
		if (onStack && !page.seat) assert.ok((page.unmeasured ?? '').length > 40, `${path} has a stack no spec measures and gives no reason`);
		if (recorded) assert.ok(page.unmeasured, `${path} hosts a recorded track's RunMap and does not say so`);
		if (!onStack) assert.equal(page.seat, undefined, `${path} has no stack to measure; drop its seat`);
		if (!page.seat) continue;
		const spec = join(E2E, page.seat.spec);
		assert.ok(existsSync(spec), `${path}: tests-e2e/${page.seat.spec} is gone`);
		assert.ok(
			measuresSeatOn(readFileSync(spec, 'utf8'), routeOf(path), page.seat.stack),
			`${page.seat.spec} has no test that opens ${routeOf(path)} and measures ${page.seat.stack}'s seat (expectStackSeat in that test or a helper it calls)`,
		);
	}
});

test('every map page has its heading row measured by an e2e test, or says why it has none (rule 2)', () => {
	assert.deepEqual(Object.keys(HEADING_ROW).sort(), Object.keys(MAP_PAGES).sort());
	for (const [page, entry] of Object.entries(HEADING_ROW)) {
		if ('why' in entry) {
			assert.ok(entry.why.length > 20, `${page}: say why it has no heading row over its map`);
			continue;
		}
		const spec = readFileSync(join(SRC, '../tests-e2e', entry.spec), 'utf8');
		assert.match(stripComments(spec), /await expectHeadingRowAboveMap\(/, `${page}: ${entry.spec} measures no heading row`);
	}
});

test('what the sweep left against the rules is still there, and MapLibre\'s locate button is nowhere else', () => {
	for (const [path, owed] of Object.entries(OWED)) {
		const source = byPath.get(path);
		assert.ok(source, `${path} is in OWED but missing; drop it`);
		assert.ok(
			MAP_PAGES[path] || Object.values(MAP_PAGES).some((page) => page.hosts.includes(path)),
			`${path} is in OWED but is no map page or map; drop it`,
		);
		for (const item of owed) {
			assert.ok(item.rule >= 1 && item.rule <= 7 && item.why.length > 40, `${path}: an OWED entry needs a rule and a reason`);
			assert.match(source, item.still, `${path} no longer breaks rule ${item.rule} this way (${item.why}); drop the entry`);
		}
	}
	for (const [path, source] of files) {
		if (!/GeolocateControl\(/.test(source)) continue;
		assert.ok(
			OWED[path]?.some((item) => item.still.test('new maplibregl.GeolocateControl(')),
			`${path} adds MapLibre's GeolocateControl; the reader's place is the stack's round locate button (rule 3)`,
		);
	}
});

test("a recorded track's Replay and Pace colours are a row under the map, and nothing of RunMap's own is positioned over it (rule 3, decisions § 3252)", () => {
	const source = byPath.get('lib/components/RunMap.svelte');
	assert.ok(source);
	const start = source.indexOf('<div bind:this={mapContainer}');
	const tools = source.indexOf('<div class="track-tools"');
	assert.ok(start > 0 && tools > start, 'RunMap no longer has the map container and the tools row this test reads');
	const canvas = source.slice(start, tools);
	assert.doesNotMatch(canvas, /<(button|a|p|span)\b/, "the map container holds the map and the round stack alone; a labelled control goes in the tools row");
	for (const id of ['run-map-replay', 'run-map-pace']) {
		assert.ok(source.indexOf(`data-testid="${id}"`) > tools, `${id} stands in the tools row under the map`);
	}
	const style = source.slice(source.indexOf('<style>'));
	for (const rule of style.replace(/\/\*[\s\S]*?\*\//g, '').match(/[^{}]+\{[^{}]*\}/g) ?? []) {
		if (!/position:\s*(absolute|fixed|sticky)/.test(rule)) continue;
		const selector = rule.slice(0, rule.indexOf('{')).trim();
		assert.match(
			selector,
			/^:global\(\.course-pin/,
			`RunMap positions ${selector} over the track; only a marker MapLibre places on its own point may be positioned (rule 3)`,
		);
	}
});

test("the route builder's notes stand in the form column, and nothing but the builder is in its map pane (rules 3 and 4)", () => {
	const source = byPath.get('routes/routes/new/+page.svelte');
	const builder = byPath.get('lib/components/RouteBuilder.svelte');
	assert.ok(source && builder);
	const pane = source.slice(source.indexOf('<aside class="sidebar">'), source.indexOf('</aside>'));
	const map = source.slice(source.indexOf('<main class="map-area">'), source.indexOf('</main>'));
	assert.ok(pane.length > 0 && map.includes('<RouteBuilder'), 'the builder page no longer has the form column and map pane this test reads');
	assert.doesNotMatch(map, /<(div|p|aside|section|button)\b/, 'the map pane holds the builder alone, nothing floating over it');
	for (const id of ['route-builder-status', 'route-builder-empty', 'draw-hint', 'route-builder-routing-notice']) {
		assert.ok(pane.includes(`data-testid="${id}"`), `${id} stands in the form column`);
	}
	const status = pane.match(/<div class="builder-status"[^>]*>/);
	assert.ok(status && /aria-live="polite"/.test(status[0]), 'the status line is a polite live region that is there before its text');
	const alert = pane.match(/<div class="builder-alert"[^>]*>/);
	assert.ok(alert && /role="alert"/.test(alert[0]) && !/aria-live/.test(alert[0]), 'a routing failure goes into an alert that is there before its text');
	const notices = pane.slice(pane.indexOf('<div class="builder-notices"'));
	const regions = notices.slice(0, notices.indexOf('<div class="controls">')).match(/\b(role|aria-live)=/g);
	assert.equal(regions?.length, 2, 'the two containers are the only live regions: nothing inside them, and not the notice, names a role or aria-live');
	const body = pane.match(/\{#snippet routingNoticeBody\(\)\}[\s\S]*?\{\/snippet\}/);
	assert.ok(body, 'the routing notice is no longer one snippet both containers render');
	assert.doesNotMatch(body[0], /\b(role|aria-live)=/, 'the routing notice is a live region inside a live region again');
	assert.match(notices, /class="builder-status"[\s\S]*routingErrorSeverity === 'warning'[\s\S]*@render routingNoticeBody\(\)[\s\S]*class="builder-alert"[\s\S]*routingErrorSeverity === 'error'[\s\S]*@render routingNoticeBody\(\)/, 'a partial success is read politely in the status container and a failure in the alert');
	const style = source.slice(source.lastIndexOf('<style'));
	for (const rule of ['canvas-empty', 'routing-error', 'routing-indicator', 'draw-hint', 'builder-notices']) {
		const blocks = style.match(new RegExp(`[^{}]*\\.${rule}\\b[^{}]*\\{[^}]*\\}`, 'g'));
		assert.ok(blocks, `.${rule} has no rule to read`);
		for (const block of blocks) assert.doesNotMatch(block, /position:\s*(absolute|fixed)/, `.${rule} floats again`);
	}
	assert.doesNotMatch(builder, /draw-hint|routing-indicator|calculatingRoute|routeBuilder\.drawHint/, 'RouteBuilder draws a status pill over the canvas again');
});

test('a share page and the 3D preview each show one filled button (rule 6)', () => {
	for (const path of ['routes/share/course/[region]/[park]/[course]/+page.svelte', 'routes/share/route/[id]/+page.svelte']) {
		const source = byPath.get(path);
		assert.ok(source);
		const card = source.match(/<section class="signup-cta"[\s\S]*?<\/section>/);
		assert.ok(card, `${path} has no sign-up card to read`);
		assert.match(card[0], /class="btn btn-outline"/, `${path}: the sign-up card at the foot repeats the offer, outlined`);
		assert.doesNotMatch(card[0], /btn-primary/, `${path}: the sign-up card is filled beside the filled action under the title`);
	}
	assert.match(byPath.get('routes/share/course/[region]/[park]/[course]/+page.svelte') ?? '', /class="btn btn-primary" href=\{appHref\}/);
	const ends = (byPath.get('routes/share/course/[region]/[park]/[course]/+page.svelte') ?? '').match(/<CourseEndsBlock[\s\S]*?\/>/);
	assert.ok(ends, 'the shared course page has no Getting there block to read');
	assert.doesNotMatch(ends[0], /^\s*primary\b/m, 'Get directions is outlined on the shared course page, where See the boards is the filled button');
	assert.match(byPath.get('routes/share/route/[id]/+page.svelte') ?? '', /class="btn btn-primary btn-sm" href="\/login\?signup=1"/);
	const preview = byPath.get('lib/components/CoursePreview3D.svelte');
	assert.ok(preview);
	const controls = preview.slice(preview.indexOf('<div class="preview-controls">'), preview.indexOf('<style'));
	assert.equal(controls.match(/btn-primary/g)?.length, 1, 'the preview controls fill Play alone');
	assert.match(controls, /class="btn btn-primary preview-play"/);
});

test("a shared run fills one button: Watch live while it is being run, else the sign-up card's (rule 6)", () => {
	const source = byPath.get('routes/share/run/[id]/+page.svelte');
	const view = byPath.get('lib/components/RunShareView.svelte');
	assert.ok(source && view);
	const shown = source.slice(source.indexOf('{#if hasRun}'), source.indexOf('<div class="notfound-card">'));
	assert.equal(shown.match(/btn-primary/g)?.length, 1, 'the shared run page fills Watch live alone above its sign-up card');
	assert.match(shown, /\{#if live\}[\s\S]*class="btn btn-primary" href="\/live\/\{data\.id\}"/);
	assert.match(shown, /<RunShareView[^>]*\bhideAnonCta\b/, "the page's own sign-up card stands in for the view's, which is filled");
	const card = source.match(/<section class="signup-cta"[\s\S]*?<\/section>/);
	assert.ok(card, 'the shared run page has no sign-up card to read');
	assert.match(card[0], /class=\{\['btn', \{ 'btn-primary': !live, 'btn-outline': live \}\]\}/, 'the sign-up card is filled only when Watch live is not on the page');
	assert.equal(view.match(/btn-primary/g)?.length, 1, 'RunShareView fills its signed-out sign-up button alone');
});

test('the live event page keeps its map card to the map and the stack, and fills Load map alone (rules 3 to 6)', () => {
	const source = byPath.get('routes/live/event/[id]/[instance]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('<div class="page">'), source.lastIndexOf('<style')).replace(/<!--[\s\S]*?-->/g, blank);
	const card = markup.match(/<div class="map-card">[\s\S]*?<MapControlStack[\s\S]*?\/>\s*<\/div>/);
	assert.ok(card, 'the live event page no longer has the map card this test reads');
	assert.doesNotMatch(card[0], /<(button|a|p|span|section|aside)\b/, 'the map card holds the map and the round stack alone (rule 3)');
	assert.equal(markup.match(/btn-primary/g)?.length, 1, 'one filled button: Load map, which is on the page only before the map is (rule 6)');
	assert.match(markup, /class="btn btn-primary" onclick=\{handsFocusToMap\(loadMapNow, /);
	assert.equal(markup.match(/<button\b/g)?.length, 5, 'the page has a Retry for the page, one for its results, one for the reads that failed beside them (decisions § 3441), one for when it has stopped checking a finished race (§ 3459), Load map, and no actions of its own; a new action goes in an ActionMenu in the hero (rule 5)');
	assert.doesNotMatch(markup, /<a\b[^>]*class=(?:"|\{\[\s*')btn/, 'a link drawn as a button is a page action; it goes in an ActionMenu in the hero (rule 5)');
});

test("the route builder's panel fills Save Route alone, with two export buttons beside it (rules 5 and 6)", () => {
	const source = byPath.get('routes/routes/new/+page.svelte');
	assert.ok(source);
	const pane = source.slice(source.indexOf('<aside class="sidebar">'), source.indexOf('</aside>'));
	assert.equal(pane.match(/btn-primary/g)?.length, 1, 'the form column fills Save Route alone');
	const row = pane.match(/<div class="primary-actions">[\s\S]*?<\/div>/);
	assert.ok(row, 'the builder no longer has the action row this test reads');
	assert.match(row[0], /class="btn btn-primary"[\s\S]*onclick=\{openSaveModal\}/);
	const others = (row[0].match(/<button\b/g)?.length ?? 0) - 1;
	assert.ok(others <= 2, `${others} buttons beside Save Route; three or more occasional actions are one ActionMenu (conventions.md § Web page header actions)`);
});

test("a race page's action row fills one button: the season plan, else the plan, else Import result (rule 6)", () => {
	const source = byPath.get('routes/races/[id]/+page.svelte');
	assert.ok(source);
	const start = source.indexOf('<div class="actions">');
	const row = source.slice(start, source.indexOf('</div>', start));
	assert.ok(start > 0 && row.includes('race-detail-import'), 'the race page no longer has the action row this test reads');
	assert.equal(row.match(/class=(?:"|\{\[\s*')btn btn-primary["']/g)?.length, 1, 'one button in the row is filled outright');
	assert.equal(row.match(/btn-primary/g)?.length, 3, 'and two more only when nothing before them is');
	assert.match(row, /class="btn \{chainHref \? 'btn-outline' : 'btn-primary'\}"[^>]*data-testid="race-detail-train"/);
	assert.match(row, /class="btn \{chainHref \|\| planHref \? 'btn-outline' : 'btn-primary'\}"[\s\S]{0,120}?data-testid="race-detail-import"/);
});

test("a race page's own site, results and Share are its header's ActionMenu, never buttons in the row (rule 5)", () => {
	const source = byPath.get('routes/races/[id]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('<style'));
	const header = markup.slice(markup.indexOf('<header class="race-header">'), markup.indexOf('</header>'));
	assert.match(
		header,
		/<h1 data-testid="race-detail-name">[\s\S]{0,120}?<ActionMenu items=\{pageActions\}[^>]*testid="race-actions"/,
		'the page actions sit beside the title, in the one ActionMenu',
	);
	for (const id of ['race-detail-register', 'race-detail-results', 'race-detail-share']) {
		assert.ok(!markup.includes(id), `${id} is drawn in the markup again; it is a pageActions item`);
		assert.ok(source.includes(`testid: '${id}'`), `${id} is no longer a pageActions item`);
	}
	assert.equal(markup.match(/<ActionMenu\b/g)?.length, 1);
});

test("a race page fills nothing outside its action row: an organiser's Post and Approve are outlined (rule 6)", () => {
	const source = byPath.get('routes/races/[id]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('<style'));
	const start = markup.indexOf('<div class="actions">');
	const rest = markup.slice(0, start) + markup.slice(markup.indexOf('</div>', start));
	assert.ok(start > 0);
	assert.doesNotMatch(rest, /btn-primary/, 'a second filled button on the race page, outside its action row');

	const alerts = byPath.get('lib/components/CourseAlerts.svelte');
	assert.ok(alerts && markup.includes('<CourseAlerts'));
	assert.doesNotMatch(alerts, /btn-primary/, 'CourseAlerts fills a button on a page that already fills one');
	assert.match(alerts, /class="btn btn-outline"\s+aria-disabled=\{[^}]*\}\s+data-testid="course-alert-post"/);

	const tools = byPath.get('lib/components/RaceCourseTools.svelte');
	assert.ok(tools && markup.includes('<RaceCourseTools'));
	const onPage = tools.slice(tools.indexOf('</script>'), tools.indexOf('<Modal'));
	assert.ok(onPage.includes('race-course-approve'), 'RaceCourseTools no longer draws Approve before its dialogs');
	assert.match(
		onPage,
		/class="btn \{placement === 'queue' \? 'btn-primary' : 'btn-outline'\} btn-sm"[\s\S]{0,120}?data-testid="race-course-approve"/,
		'Approve is filled in the review queue and outlined on a race page',
	);
	assert.equal(onPage.match(/btn-primary/g)?.length, 1, 'RaceCourseTools fills a second button before its dialogs');
	assert.match(tools, /placement = 'page'/, 'the default placement must be the one that fills nothing');
	const tag = (text: string) => text.match(/<RaceCourseTools\b[\s\S]*?\/>/)?.[0] ?? '';
	assert.doesNotMatch(tag(markup), /\bplacement\b/, 'the race page asks for a filled Approve beside its own filled button');
});

test("the course suggestions queue fills each row's Approve and nothing else (rule 6)", () => {
	const source = byPath.get('routes/races/course-suggestions/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('<style'));
	const tag = markup.match(/<RaceCourseTools\b[\s\S]*?\/>/)?.[0] ?? '';
	assert.match(tag, /\bplacement="queue"/, 'the queue draws Approve outlined, so it looks like Reject and nothing is filled');
	assert.doesNotMatch(markup, /btn-primary/, 'the queue page fills a button of its own beside Approve');
});

const DISPUTE_IN_MENU = [
	'routes/races/[id]/+page.svelte',
	'routes/plans/library/[id]/+page.svelte',
	'routes/challenges/[id]/+page.svelte',
	'routes/gym/routines/library/[id]/+page.svelte',
];
// The club page and the route page build the row with their other page
// actions (`clubActionItems`, the route page's own list), so they are held
// to the menu row alone.
const DISPUTE_IN_CLUB_MENU = ['routes/clubs/[slug]/+page.svelte', 'routes/routes/[id]/+page.svelte'];
const DISPUTE_AS_BUTTON: string[] = [];

test('Report as your organisation is a row of the page menu, never a button on the page (rule 5)', () => {
	const hosts = files.filter(([, source]) => source.includes('<OrganiserDisputeAction')).map(([path]) => path);
	assert.deepEqual([...hosts].sort(), [...DISPUTE_IN_MENU, ...DISPUTE_IN_CLUB_MENU, ...DISPUTE_AS_BUTTON].sort());
	for (const path of DISPUTE_IN_CLUB_MENU) {
		const tag = (byPath.get(path) ?? '').match(/<OrganiserDisputeAction\b[^>]*>/)?.[0] ?? '';
		assert.match(tag, /\bmenuRow\b/, `${path}: the dispute draws its own button`);
	}
	for (const path of DISPUTE_IN_MENU) {
		const source = byPath.get(path) ?? '';
		const tag = source.match(/<OrganiserDisputeAction\b[^>]*>/)?.[0] ?? '';
		assert.match(tag, /\bmenuRow\b/, `${path}: the dispute draws its own button`);
		assert.match(tag, /bind:this=\{dispute\}[\s\S]*bind:available=\{disputeAvailable\}/, path);
		assert.match(
			source,
			/organiserDisputeMenuItems\(disputeAvailable, \w+, \(\) => dispute\?\.open\(\)\)/,
			`${path}: the dispute is not a pageActions row`,
		);
		assert.match(source, /<ActionMenu\s+items=\{pageActions\}/, `${path}: no ActionMenu holds the page actions`);
	}
});

test('the dispute withdraws its menu row when it goes away or its target changes', () => {
	const source = byPath.get('lib/components/OrganiserDisputeAction.svelte');
	assert.ok(source);
	const writers = source.match(/\$effect\(\(\) => \{(?:(?!\$effect)[\s\S])*?\bavailable = [\s\S]*?\n\t\}\);/g) ?? [];
	assert.equal(writers.length, 1, 'one effect owns `available`');
	const effect = writers[0];
	assert.match(effect, /void targetKind;\s+void targetId;\s+available = clubs\.length > 0;/, 'the answer follows the target');
	assert.match(
		effect,
		/return \(\) => \{\s+available = false;\s+\};/,
		'a destroyed or retargeted dispute leaves its row on the page menu',
	);
	assert.doesNotMatch(effect.replace(/\bavailable = /g, ''), /\bavailable\b/, 'the effect reads what it writes, so it loops');
});

test("a segment page fills no button: its retries and Compare are outlined (rule 6)", () => {
	const source = byPath.get('routes/segments/[id]/+page.svelte');
	assert.ok(source);
	assert.doesNotMatch(source, /btn-primary/);
	assert.match(source, /class="btn btn-outline btn-sm h2h-open"/);
});

test("the route page's heading is one filled button, Drive and one menu: its page actions are ActionMenu rows (rules 5 and 6)", () => {
	const source = byPath.get('routes/routes/[id]/+page.svelte');
	assert.ok(source);
	const start = source.indexOf('<div class="actions">');
	const end = source.indexOf('</header>', start);
	assert.ok(start > 0 && end > start, 'the route page no longer has the heading action row this test reads');
	const row = source.slice(start, end);
	assert.match(row, /<ActionMenu\s[^>]*items=\{routeActions\}/, 'the page actions are one ActionMenu');
	assert.doesNotMatch(row, /<button|<a\s|class=(?:"|\{\[\s*')btn/, 'no hand-built button or link in the heading row: a page action is a row of the menu (rule 5)');
	assert.deepEqual(
		row.match(/<[A-Z]\w+/g),
		['<CoursePreviewButton', '<DriveCourseButton', '<ActionMenu', '<OrganiserDisputeAction'],
		'the preview, Drive, the menu, and the dispute dialog the menu opens',
	);
	assert.match(row, /<OrganiserDisputeAction[\s\S]*?\bmenuRow\b/, 'the dispute action draws no button of its own here');
	assert.match(
		source,
		/\.actions > :global\(\.action-menu\) \{\s*margin-inline-start: auto;/,
		'the menu keeps the end of a narrow heading, or its panel opens off the start edge',
	);
	assert.match(
		row,
		/<CoursePreviewButton\s[^<]*?primary=\{!editingDetails && !showReviewForm\}\s*\/>/,
		'the preview is filled only while no form is open, whose submit is then the one filled button (rule 6)',
	);
	assert.doesNotMatch(row, /btn-primary/);

	const menuStart = source.indexOf('const routeActions');
	const menu = source.slice(menuStart, source.indexOf('async function copyShareLink', menuStart));
	assert.ok(menuStart > 0 && menu.length > 0, 'the route page no longer builds routeActions where this test reads it');
	for (const id of ['share', 'send', 'audience', 'visibility', 'compare', 'gpx', 'kml', 'gpx-markers']) {
		assert.match(menu, new RegExp(`id: '${id}',\\s+label: [^\\n]+\\n\\s+description: `), `the ${id} row says what it does`);
	}
	for (const id of ['dispute', 'report', 'delete']) {
		assert.match(menu, new RegExp(`id: '${id}',[^}]*destructive: true`), `${id} is set apart at the menu's end, never a visible button`);
	}
	assert.match(menu, /id: 'delete',[^}]*onSelect: \(\) => void openDeleteConfirm\(\)/, 'Delete still goes through its confirm');
	assert.match(source, /data-testid="route-delete-confirm-dialog"/);
});

/// The components a page draws in `markup` that fill a button in the page
/// itself, before any dialog of their own. A count of `btn-primary` in the
/// page's source misses every one of them.
function inPageFills(source: string, markup: string, atLeast: number): string[] {
	const drawn = new Set(markup.match(/<[A-Z]\w+/g)?.map((tag) => tag.slice(1)));
	const imports = [...source.matchAll(/import (\w+) from '#lib\/(components\/[\w/]+\.svelte)'/g)].filter(([, name]) => drawn.has(name));
	assert.ok(imports.length >= atLeast, 'the page no longer imports its components the way this reads them');
	const fills: string[] = [];
	for (const [, name, file] of imports) {
		const child = byPath.get(`lib/${file}`);
		assert.ok(child, `${name} is drawn by the page but ${file} is missing`);
		const body = child.slice(child.indexOf('</script>'), child.includes('<style') ? child.lastIndexOf('<style') : undefined);
		const before = body.split(/<(?:Modal|ConfirmDialog|dialog)\b/)[0];
		if (!/Dialog$/.test(name) && /btn-primary/.test(before)) fills.push(`lib/${file}`);
	}
	return fills.sort();
}

test('a page listed as opening the event editor on a new event does, and the editor draws its map for a saved one only', () => {
	const editor = byPath.get('lib/components/EventEditor.svelte');
	assert.ok(editor);
	assert.equal(editor.match(/<CourseGateEditor\b/g)?.length, 1);
	assert.match(editor, /\{#if existing && !coursesLoadFailed && storedCourses\.length > 0\}\s*<section class="timing-lines"[\s\S]*?<CourseGateEditor\b/);
	const pages = Object.entries(MAP_PAGES).filter(([, page]) => page.unmeasured === EVENT_EDITOR);
	assert.equal(pages.length, 2);
	for (const [path] of pages) {
		const uses = byPath.get(path)!.match(/<EventEditor\b[\s\S]*?\/>/g) ?? [];
		assert.ok(uses.length > 0, `${path} no longer opens the event editor`);
		for (const use of uses) assert.doesNotMatch(use, /\bexisting\b/, `${path} edits a saved event now, so it draws the course lines map: measure its seat`);
	}
});

test('the course lines editor fills no button: the dialog it stands in fills its own Save (rule 6)', () => {
	assert.doesNotMatch(byPath.get('lib/components/CourseGateEditor.svelte')!, /btn-primary/);
});

test("the club page fills one button: Join for a visitor, New event for who runs events, else a member's Post (rule 6)", () => {
	const source = byPath.get('routes/clubs/[slug]/+page.svelte');
	assert.ok(source);
	const all = source.slice(source.indexOf('</script>'), source.lastIndexOf('<style')).replace(/<!--[\s\S]*?-->/g, blank);
	const markup = all.slice(0, all.indexOf('\n<ConfirmDialog'));
	assert.equal(markup.match(/btn-primary/g)?.length, 3, 'a fourth button on the club page is filled');
	assert.match(markup, /\{:else if !club\.viewer_role\}[\s\S]*?class="btn-primary"\s+onclick=\{handsFocus\(join,/);
	assert.match(markup, /\{#if canManageEvents\}\s*<button class="btn-primary"[^\n]*showEventModal = true/);
	assert.match(markup, /\{#if isMember\}\s*<form class="post-form"[\s\S]*?class=\{canManageEvents \? 'btn-secondary' : 'btn-primary'\} type="submit"/);
	assert.deepEqual(inPageFills(source, markup, 8), []);
});

test("the privacy page fills Add a zone alone (rule 6)", () => {
	const source = byPath.get('routes/settings/privacy/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.indexOf('\n<Modal'));
	assert.equal(markup.match(/btn-primary/g)?.length, 1);
	assert.match(markup, /class="btn btn-primary" type="button" onclick=\{openZonePicker\}/);
	assert.deepEqual(inPageFills(source, markup, 3), []);
});

test("a course page's report is a row of its menu, never a button among its notices (rule 5)", () => {
	const source = byPath.get('routes/parks/[region]/[park]/[course]/+page.svelte');
	assert.ok(source);
	const markup = source.slice(source.indexOf('</script>'), source.lastIndexOf('<style'));
	const heading = markup.slice(markup.indexOf('<header class="detail-header">'), markup.indexOf('</header>'));
	assert.match(heading, /<ActionMenu items=\{pageActions\}[^>]*\bmenuOnly\b[^>]*testid="park-course-actions"/);
	assert.match(source, /const pageActions = [\s\S]*?id: 'report',[\s\S]*?showReport = true/);
	assert.doesNotMatch(markup, /showReport = true/);
});

/// A component the route page draws in the page itself that still fills a
/// button, and who answers for it. Everything else it imports fills nothing.
const ROUTE_PAGE_FILLS: Record<string, string> = {
	'lib/components/CoursePreviewButton.svelte': "the page's one filled button, through `primary`, which the page turns off while a form of its own is open",
	'lib/components/RunMap.svelte':
		'Load map on the tile consent card, drawn in place of the map for a reader who has not accepted map tiles; whether it or the preview is that reader\'s primary is an owner choice not yet made',
};

test("the route page fills one button whichever forms are open: the preview, else the details Save, else the review Submit (rule 6)", () => {
	const path = 'routes/routes/[id]/+page.svelte';
	const source = byPath.get(path);
	assert.ok(source);
	const markup = source.slice(source.indexOf('<SplitPane'), source.lastIndexOf('<style')).replace(/<!--[\s\S]*?-->/g, blank);
	assert.ok(markup.startsWith('<SplitPane'), 'the route page no longer draws its loaded state in the SplitPane this test reads');

	assert.match(markup, /<CoursePreviewButton\s[^<]*?primary=\{!editingDetails && !showReviewForm\}/);
	const fills = markup.match(/<(?:button|a)\b[^>]*btn-primary[^>]*>/g) ?? [];
	assert.equal(fills.length, 2, 'the loaded route page fills a button besides the details Save and the review Submit');
	const details = markup.slice(markup.indexOf('{#if editingDetails}'), markup.indexOf('{:else if route.description}'));
	assert.equal(details.match(/btn-primary/g)?.length, 1, 'the details editor fills its Save alone');
	assert.match(details, /<button type="submit" class="btn btn-primary btn-sm" aria-disabled=\{detailsSaving\}>/);
	assert.match(
		markup,
		/class="btn \{editingDetails \? 'btn-secondary' : 'btn-primary'\} btn-sm"[^>]*data-testid="route-review-submit"/,
		'with both forms open the details Save is the filled button and the review Submit steps down',
	);

	const seen = inPageFills(source, markup, 15);
	assert.deepEqual(seen, Object.keys(ROUTE_PAGE_FILLS).sort(), 'a component the route page draws fills a button of its own (make its submit tonal, btn-secondary, as SegmentsPanel\'s is), or ROUTE_PAGE_FILLS names one that no longer does');

	for (const [file, submit] of [
		['lib/components/SegmentsPanel.svelte', /<button class="btn btn-secondary btn-sm" type="submit"/],
		['lib/components/RouteMarkerEditor.svelte', /<button type="submit" class="btn btn-secondary btn-sm" aria-disabled=\{saving\}>/],
		['lib/components/RoutePhotos.svelte', /<button class="btn btn-secondary btn-sm" type="button" onclick=\{handsFocus\(uploadPending,/],
		['lib/components/RouteConditions.svelte', /<button type="submit" class="btn btn-secondary btn-sm" aria-disabled=\{submitting\}>/],
	] as const) {
		assert.match(byPath.get(file) ?? '', submit, `${file}: the composer's submit is tonal, a step above its outlined Cancel`);
	}
});

test("the event page fills one button: the race director's next control around the start, else the paid Register, else a class's Log as workout (rule 6)", () => {
	const source = byPath.get('routes/clubs/[slug]/events/[id]/+page.svelte');
	assert.ok(source);
	const all = source.slice(source.indexOf('</script>'), source.lastIndexOf('<style')).replace(/<!--[\s\S]*?-->/g, blank);
	const from = all.indexOf('</EmptyState>');
	const to = all.indexOf('\n<Modal');
	assert.ok(from > 0 && to > from, 'the event page no longer has the loaded branch and the dialogs after it that this test reads');
	const markup = all.slice(from, to);

	const yields = "class=\"btn {racePrimary ? 'btn-outline' : 'btn-primary'} register-cta\"";
	assert.equal(markup.split(yields).length - 1, 3, 'sign in to register, Claim and Register each give the fill to the race control');
	assert.match(markup, /class="btn \{racePrimary === 'arm' \? 'btn-primary' : 'btn-secondary'\} btn-sm"[^<]*?data-testid="race-arm"/, 'Arm race is filled around the start and tonal days ahead');
	assert.match(markup, /class="btn \{racePrimary === 'go' \? 'btn-primary' : 'btn-outline'\} btn-sm race-go"[^<]*?data-testid="race-go"/);
	assert.match(markup, /class="btn \{registerFills \? 'btn-outline' : 'btn-primary'\}"\s+data-testid="log-as-workout"/);
	assert.equal(markup.match(/btn-primary/g)?.length, 6, 'a button on the event page is filled outright, or a seventh can be');
	assert.doesNotMatch(markup, /class=(?:"|\{\[\s*')btn btn-danger["'][^>]*btn-primary/);
	assert.match(markup, /class="btn btn-danger" onclick=\{\(\) => handleEnd\('finished'\)\}/, 'End race is never the filled button');

	assert.match(source, /racePrimary = \$derived\(\s*raceDirectorPrimary\(\{/);
	assert.match(source, /registerFills = \$derived\(\s*!isPast &&\s*!!pricing &&\s*pricingKnown &&\s*activeException === null &&\s*registerButtonDrawn\(/);
	assert.match(markup, /\{:else if !isPast && pricing && pricingKnown\}\s*<div class="register-box"/, 'registerFills no longer says when the register box is drawn');

	for (const [testid, cls] of [
		['occurrence-refunds-retry', 'btn btn-outline btn-sm'],
		['event-post-submit', 'btn btn-secondary'],
		['open-board', 'btn btn-outline btn-sm'],
		['event-submit-my-time', 'btn btn-outline btn-sm'],
		['edit-result-save', 'btn btn-secondary btn-sm'],
		['import-results-confirm', 'btn btn-secondary btn-sm'],
	]) {
		const tag = markup.match(new RegExp(`<(?:button|a)\\b[^<]*?data-testid="${testid}"`))?.[0];
		assert.ok(tag?.includes(`class="${cls}"`), `${testid} is ${cls.includes('outline') ? 'outlined' : 'tonal'}: it is never the reason someone opened the event`);
	}

	assert.deepEqual(inPageFills(source, markup, 8), [], 'a component the event page draws fills a button beside the page\'s own');
	for (const [path, text] of byPath) {
		if (!path.endsWith('.svelte')) continue;
		assert.doesNotMatch(
			text,
			/btn-primary-sm/,
			`${path}: btn-primary-sm was a page's own filled class and is styled nowhere; use btn-secondary or btn-outline with btn-sm, or btn-primary on the page's one filled button`,
		);
	}
});

/// Every action about the event itself and every way out of it, by the id
/// of its menu row. The reader's own answer (Register, the RSVP, a held
/// place) and the race director's controls are what the page is for and
/// stay on it; leaving is a row here (decisions § 3609).
const EVENT_PAGE_ACTIONS = ['calendar', 'calendar-series', 'give-up-place', 'cancel-registration', 'leave-waitlist', 'edit', 'cancel-occurrence', 'cancel-series', 'report', 'delete'];

test("the event page's actions are rows of one ActionMenu in its hero, and it has no picked card (rules 4 and 5)", () => {
	const source = byPath.get('routes/clubs/[slug]/events/[id]/+page.svelte');
	assert.ok(source);
	const script = source.slice(0, source.indexOf('</script>'));
	const all = source.slice(source.indexOf('</script>'), source.lastIndexOf('<style')).replace(/<!--[\s\S]*?-->/g, blank);
	const hero = all.slice(all.search(/<header class=(?:"hero"|\{\['hero',)/), all.indexOf('</header>'));
	assert.ok(hero.length > 0, 'the event page no longer has the hero this test reads');

	assert.equal(all.match(/<ActionMenu\b/g)?.length, 1, 'one menu holds the page actions');
	assert.match(
		hero,
		/\{#if pageActions\.length > 0\}\s*<ActionMenu\s+items=\{pageActions\}[^>]*\bmenuOnly\b[^>]*testid="event-actions"/,
		"the menu stands in the hero and keeps one shape whatever the reader's role, so a spec opens it the same way",
	);

	const start = script.indexOf('const pageActions');
	const menu = script.slice(start, script.indexOf('\n\t});', start));
	assert.ok(start > 0 && menu.length > 0, 'the event page no longer builds pageActions where this test reads it');
	assert.deepEqual(
		[...menu.matchAll(/\bid: '([\w-]+)'/g)].map(([, id]) => id),
		EVENT_PAGE_ACTIONS,
		'a row was added to or taken from the event menu: say so here',
	);
	for (const id of ['give-up-place', 'cancel-registration', 'leave-waitlist', 'cancel-occurrence', 'cancel-series', 'report', 'delete']) {
		assert.match(menu, new RegExp(`id: '${id}',[^}]*destructive: true`), `${id} is set apart at the menu's end, never a visible button`);
	}
	for (const id of ['calendar', 'calendar-series', 'edit']) {
		assert.match(menu, new RegExp(`id: '${id}',\\s+label: [^\\n]+\\n\\s+icon: [^\\n]+\\n\\s+description: `), `the ${id} row says what it does`);
	}
	for (const id of ['edit', 'cancel-occurrence', 'cancel-series', 'delete']) {
		assert.match(
			menu,
			new RegExp(`id: '${id}',[^}]*description: eventGone \\? m\\('clubEvent\\.eventGone'\\) : [^\\n]+\\n\\s+disabled: eventGone`),
			`${id} writes, so it is held while the event cannot be read, and its row says why`,
		);
	}
	assert.match(menu, /id: 'delete',[^}]*onSelect: handleDeleteEvent/, 'Delete still goes through its confirm');
	assert.match(all, /<ConfirmDialog\s[^>]*open=\{showDeleteEventConfirm\}/);

	for (const handler of ['addToCalendar', 'addSeriesToCalendar', 'handleDeleteEvent', 'showEditEvent = true', 'showCancelInstance = true', 'showCancelSeries = true', 'showReportDialog = true']) {
		assert.doesNotMatch(
			all.split('\n<Modal')[0],
			new RegExp(`on(?:click|select)=\\{[^}]*${handler.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`),
			`${handler}: a page action is drawn as a button on the event page again (rule 5)`,
		);
	}
	assert.doesNotMatch(source, /class=(?:"|\{\[\s*')admin-actions["']|btn-ghost danger|class=(?:"|\{\[\s*')[^"']*\badd-to-calendar\b/);

	// Rule 4 is about a card for something picked on a map. The event page's
	// maps pick nothing: the course lines map and the meeting point are
	// drawings in the hero, each with its text beside it.
	const lines = hero.match(/<CourseLinesMap\b[\s\S]*?\/>/)?.[0] ?? '';
	assert.ok(lines.length > 0, 'the hero no longer draws the course lines map this test reads');
	assert.doesNotMatch(lines, /\bon(?:pick|select|change)\b|\bbind:/, 'the hero\'s course lines map picks something now: its card owes rule 4');
	assert.doesNotMatch(hero.match(/<EventMeetPoint\b[^>]*>/)?.[0] ?? '', /\bon\w+=|\bbind:/, 'the meeting point map picks something now: its card owes rule 4');
});

test("a posted group run fills one button: I'm going until it is answered, else sign in to go (rule 6)", () => {
	const source = byPath.get('routes/events/[id]/GroupRunView.svelte');
	assert.ok(source);
	const all = source.slice(source.indexOf('</script>'), source.lastIndexOf('<style'));
	const markup = all.slice(all.indexOf('</EmptyState>'), all.indexOf('<ReportDialog'));
	assert.ok(markup.length > 0, 'the group run page no longer has the loaded branch this test reads');
	assert.equal(markup.match(/btn-primary/g)?.length, 2);
	assert.match(
		markup,
		/\{:else if myId\}\s*<button[^>]*class=\{\['btn', \{ 'btn-primary': !going, 'btn-secondary': going \}\]\}[\s\S]*?\{:else\}\s*<a class="btn btn-primary"[^>]*data-testid="group-run-sign-in"/,
		'the answer is filled until it is given, and a signed-out reader has the sign-in in its place',
	);
	assert.deepEqual(inPageFills(source, markup, 3), []);
});

test('the park page keeps a picked course and its map in sight on a small or turned phone (decisions § 3666)', () => {
	const source = byPath.get('routes/parks/[region]/[park]/+page.svelte');
	assert.ok(source);
	const words = source.indexOf('<div class="preview-body">');
	const note = source.indexOf('data-testid="park-course-preview-start"');
	const foot = source.indexOf('<div class="preview-actions">');
	assert.ok(words > 0 && words < note && note < foot, 'the words are in the part of the card that scrolls');
	const opened = source.slice(words, foot).match(/<div\b/g)?.length ?? 0;
	const closed = source.slice(words, foot).match(/<\/div>/g)?.length ?? 0;
	assert.equal(opened, closed, 'the button is outside the part of the card that scrolls');
	assert.match(source, /\.preview-body \{[^}]*overflow-y: auto;/);

	const query = source.match(/const turned = new MediaQuery\('([^']+)'\);/)?.[1];
	assert.ok(query, 'the page knows when the phone is turned');
	const at = source.indexOf(`@media ${query} {`);
	assert.ok(at > 0, 'a phone on its side has its own layout, on the query the script watches');
	const turned = source.slice(at, source.indexOf('\n\t}\n', at));
	assert.match(turned, /\.page:has\(\.side\.picked\) \{\s*margin-inline-start: calc\(\(100vw - var\(--main-offset\)\) \/ 2\);/);
	assert.match(turned, /\.side\.picked \.preview \{[^}]*inset-inline: var\(--main-offset\) auto;[^}]*width: calc\(\(100vw - var\(--main-offset\)\) \/ 2\);/, 'the card stands beside the rail, not over it');

	const stack = byPath.get(STACK);
	assert.ok(stack);
	assert.match(stack, /\.locate,\s*\.round \{[^}]*width: 52px;\s*height: 52px;/, 'the round buttons do not grow with the text');
	assert.match(stack, /\.controls \{[^}]*flex-flow: column-reverse wrap-reverse;[^}]*max-height: 100%;/);
	const leaves = [...stack.matchAll(/@container [^{]*\{\s*\.([\w-]+) \{\s*display: none;/g)];
	assert.deepEqual(
		leaves.map((l) => l[1]),
		['round', 'round', 'locate'],
		'on a map too small for the stack Whole course goes, then locate; the zoom pair goes only with the whole stack',
	);
	assert.match(stack, /fits = box\.clientHeight >= pair\.offsetHeight;/, 'by the pair as drawn, never a number that can fall behind it');
	assert.match(stack, /\.controls\.crowded \{\s*visibility: hidden;/);
	const upright = source.slice(source.indexOf('@media (max-width: 63.99rem) {'), at);
	assert.match(upright, /\.preview \{[^}]*inset-inline: var\(--main-offset\) 0;/, 'upright too the card stands beside the rail (decisions § 3673)');
});

test('the stack is laid out in the map a reader can see, on every map (decisions § 3673)', () => {
	const stack = byPath.get(STACK) ?? '';
	const foot = /--seat-foot: calc\(var\(--sheet-cover, 0px\) \+ var\(--credit-clear, 2\.25rem\) \+/;
	assert.match(stack, foot, 'above the sheet and the credit');
	assert.match(stack, /height: calc\(100% - var\(--seat-foot\) - var\(--bar-clear, var\(--space-xs\)\)\);\s*container-type: size;/, 'and under the bar');
	const browse = byPath.get('lib/components/MapBrowsePage.svelte') ?? '';
	assert.match(browse, /<MapSearchBar bind:cover=\{barHeight\}>/);
	assert.match(browse, /--bar-clear: calc\(var\(--bar-height\) \+ 2 \* var\(--space-sm\)\);/, 'the template keeps the stack under its search bar');

	for (const [file, source] of byPath) {
		if (!source.includes('<MapSearchBar') || !source.includes('<MapControlStack')) continue;
		assert.match(source, /<MapSearchBar bind:cover=/, `${file} draws a bar on its map, so it reads the bar's height`);
		assert.match(source, /--bar-clear: calc\(/, `${file} keeps the stack under its bar`);
	}

	const live = byPath.get('routes/live/[id]/+page.svelte') ?? '';
	const sheet = byPath.get('lib/components/MapSheet.svelte') ?? '';
	const query = /@media ([^{]+) \{\s*\.sheet\.turns \{/.exec(sheet)?.[1];
	assert.ok(query, 'the sheet has its own query for a short turned screen');
	assert.ok(live.includes(`@media ${query} {`), 'the live page lays its columns out on the query its sheet turns on');
	assert.ok(live.includes(`(min-width: 64rem), ${query}'`), 'and centres the runner on the same one');
});

test("a picked card on Explore and on the park page has at most two buttons, and its name opens the details (rule 4)", () => {
	const cards: [string, string, string, string][] = [
		['routes/explore/+page.svelte', 'data-testid="explore-card-title-link"', 'data-testid="explore-card-open"', '{/snippet}'],
		['routes/parks/[region]/[park]/+page.svelte', 'data-testid="park-course-preview-open"', 'data-testid="park-course-preview-directions"', '</section>'],
	];
	for (const [path, title, last, close] of cards) {
		const source = byPath.get(path);
		assert.ok(source);
		const start = source.indexOf(title);
		const end = source.indexOf(close, source.indexOf(last, start));
		assert.ok(start > 0 && end > start, `${path} no longer has the picked card this test reads`);
		const head = source.slice(source.lastIndexOf('<a', start), start);
		assert.match(head, /<a\s[^>]*href=/, `${path}: the picked card's name is a link to the details`);
		const card = source.slice(start, end);
		const shown = card.replace(/\{:else\}[\s\S]*?\{\/if\}/g, '{/if}');
		const buttons = shown.match(/class=(?:"|\{\[\s*')btn[\s"']/g)?.length ?? 0;
		assert.ok(buttons >= 1 && buttons <= 2, `${path}: the picked card shows ${buttons} buttons, at most two`);
	}
});

test("run detail keeps the map-match status and the picked stretch's card in its info pane (rule 4)", () => {
	const source = byPath.get('routes/runs/[id]/+page.svelte');
	assert.ok(source);
	const pane = source.indexOf('<aside class="stats-panel">');
	const map = source.slice(source.indexOf('<main class="map-panel">'), source.indexOf('</main>'));
	assert.ok(pane > 0 && map.includes('<RunMap'), 'the run page no longer has the map panel and info pane this test reads');
	assert.doesNotMatch(map, /<(aside|section|button)\b/, 'the map panel holds the map and its empty state, nothing floating over them');
	for (const id of ['run-match-status', 'run-segment-card']) {
		assert.ok(source.indexOf(`data-testid="${id}"`) > pane, `${id} stands in the info pane`);
	}
	const style = source.slice(source.lastIndexOf('<style'));
	assert.doesNotMatch(style, /\.(match-status|segment-card)\s*\{[^{}]*position:\s*(absolute|fixed)/, 'neither is positioned over the page');
});

test("run detail's actions are rows of one ActionMenu in its heading (rule 5)", () => {
	const source = byPath.get('routes/runs/[id]/+page.svelte');
	assert.ok(source);
	const start = source.indexOf('<div class="detail-title-block">');
	const heading = source.slice(start, source.indexOf('</header>', start));
	assert.ok(start > 0 && heading.length > 0, 'the run page no longer has the heading this test reads');
	const after = heading.slice(heading.indexOf('{#if runActions.length > 0}'));
	assert.match(after, /<ActionMenu\s[^>]*items=\{runActions\}[^>]*\bmenuOnly\b[^>]*testid="run-actions"/);
	assert.doesNotMatch(after, /<button|<a\s/, 'no hand-built action beside the menu');
	assert.doesNotMatch(source, /class=(?:"|\{\[\s*')icon-btn|role="toolbar"/, 'the icon toolbar is gone');

	const from = source.indexOf('const runActions');
	const menu = source.slice(from, source.indexOf('\n\t});', from));
	for (const id of ['edit', 'share', 'audience', 'make-private', 'share-image', 'save-as-route', 'gpx', 'delete', 'report']) {
		assert.match(menu, new RegExp(`id: '${id}'`), `${id} is a row of the menu`);
		if (id !== 'delete' && id !== 'report') assert.match(menu, new RegExp(`id: '${id}',[^}]*description: `), `the ${id} row says what it does`);
	}
	for (const id of ['delete', 'report']) {
		assert.match(menu, new RegExp(`id: '${id}',[^}]*destructive: true`), `${id} is set apart at the menu's end`);
	}
	assert.match(menu, /id: 'delete',[^}]*onSelect: handleDelete/, 'Delete still goes through its dialog');
	assert.match(source, /function handleDelete\(\) \{\s*if \(!run\) return;\s*showDeleteConfirm = true;/);
});

/// A CSS value's parts, split on spaces outside brackets.
function cssParts(value: string): string[] {
	const parts: string[] = [];
	let depth = 0;
	let part = '';
	for (const ch of value.trim()) {
		if (ch === '(') depth++;
		if (ch === ')') depth--;
		if (/\s/.test(ch) && depth === 0) {
			if (part) parts.push(part);
			part = '';
		} else part += ch;
	}
	if (part) parts.push(part);
	return parts;
}

/// Whether a rule's declarations pin a positioned block into its container's
/// bottom end corner: a foot edge and an end edge given any value but `auto`
/// (a length, `0`, a custom property, `calc()`), longhand or through `inset`,
/// `inset-block` or `inset-inline`. Not a block that covers its whole
/// container (all four edges: the map itself, a veil), and not one centred
/// along the foot by `margin-inline: auto` between both inline edges.
function pinsBottomEndCorner(block: string): boolean {
	const edges: Record<'top' | 'foot' | 'start' | 'end', string | undefined> = { top: undefined, foot: undefined, start: undefined, end: undefined };
	let positioned = false;
	let centred = false;
	for (const declaration of block.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^[^{]*\{|\}\s*$/g, '').split(';')) {
		const at = declaration.indexOf(':');
		if (at < 0) continue;
		const prop = declaration.slice(0, at).trim().toLowerCase();
		const value = declaration.slice(at + 1).replace(/!important/, '').trim();
		const [a, b, c, d] = cssParts(value);
		if (prop === 'position') positioned = /^(absolute|fixed)$/.test(value);
		else if (prop === 'top' || prop === 'inset-block-start') edges.top = value;
		else if (prop === 'bottom' || prop === 'inset-block-end') edges.foot = value;
		else if (prop === 'left' || prop === 'inset-inline-start') edges.start = value;
		else if (prop === 'right' || prop === 'inset-inline-end') edges.end = value;
		else if (prop === 'inset-block') [edges.top, edges.foot] = [a, b ?? a];
		else if (prop === 'inset-inline') [edges.start, edges.end] = [a, b ?? a];
		else if (prop === 'inset') [edges.top, edges.end, edges.foot, edges.start] = [a, b ?? a, c ?? a, d ?? b ?? a];
		else if (prop === 'margin-inline' || prop === 'margin') centred ||= cssParts(value).slice(prop === 'margin' ? 1 : 0).includes('auto');
	}
	const set = (value: string | undefined) => value !== undefined && value !== '' && value !== 'auto';
	if (!positioned || !set(edges.foot) || !set(edges.end)) return false;
	if (set(edges.top) && set(edges.start)) return false;
	return !(centred && set(edges.start));
}

test('the corner matcher reads any value and every way to name the two edges', () => {
	const pinned = [
		'position: absolute; bottom: 12px; inset-inline-end: 12px;',
		'position: absolute; bottom: var(--space-md); inset-inline-end: var(--space-md);',
		'position: absolute; bottom: 0; right: 0;',
		'position: fixed; inset-block-end: calc(var(--sheet-cover) + 1rem); right: 1rem;',
		'position: absolute; inset: auto 0 0 auto;',
		'position: absolute; inset: auto var(--space-sm) var(--space-sm) auto;',
		'position: absolute; inset-block: auto 0.5rem; inset-inline: auto 0.5rem;',
		'position: absolute; inset-inline: 0; bottom: 0;',
		'position: absolute; /* note: here */ bottom: 0 !important; right: env(safe-area-inset-right, 0px);',
	];
	for (const css of pinned) assert.ok(pinsBottomEndCorner(`.hint { ${css} }`), `not read as the bottom end corner: ${css}`);
	const clear = [
		'bottom: 0; right: 0;',
		'position: relative; bottom: 0; right: 0;',
		'position: absolute; inset: 0;',
		'position: absolute; top: 0; left: 0; right: 0; bottom: 0;',
		'position: absolute; bottom: 12px; inset-inline-start: 12px;',
		'position: absolute; top: 1rem; inset-inline-end: 1rem;',
		'position: absolute; bottom: auto; right: 0;',
		'position: absolute; inset: 0 0 auto auto;',
		'position: absolute; bottom: 40px; inset-inline: 0; margin-inline: auto; width: fit-content;',
		'position: absolute; padding-bottom: 1rem; margin-right: 1rem; border-bottom: 0; top: 0;',
	];
	for (const css of clear) assert.ok(!pinsBottomEndCorner(`.note { ${css} }`), `read as the bottom end corner: ${css}`);
});

test('no keyboard hint or other block is pinned to a tool map\'s bottom end corner, the credit\'s and the stack\'s (rules 1 and 7)', () => {
	for (const path of ON_THE_STACK) {
		const source = byPath.get(path)!;
		const style = source.slice(source.lastIndexOf('<style'));
		for (const block of style.match(/[^{}]*\{[^{}]*\}/g) ?? []) {
			assert.ok(!pinsBottomEndCorner(block), `${path} pins a block to the map's bottom end corner:\n${block.trim()}`);
		}
	}
});
