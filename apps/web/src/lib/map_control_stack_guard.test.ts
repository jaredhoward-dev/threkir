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

const RECORDED_TRACK =
	"a recorded track drawn by RunMap, which keeps MapLibre's group and has no stack to seat (KEEPS_NAVIGATION_CONTROL)";
const EVENT_EDITOR =
	'the course lines editor inside EventEditor; the same component is measured on /clubs/[slug]/events/[id] (clubs/event-course-lines.spec.ts)';
const PREVIEW_DIALOG =
	'the 3D preview dialog opened from this page; the same dialog is measured on /routes/[id] and /share/route/[id] (routes/course-preview-3d.spec.ts)';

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
		seat: { spec: 'explore/map-first.spec.ts', stack: 'explore-controls' },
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
		unmeasured:
			"a group run's edit form, the GroupRunForm measured on /group-runs/new (social/group-runs.spec.ts); no spec opens the edit form's map",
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
		seat: { spec: 'routes/course-preview-3d.spec.ts', stack: 'course-preview-controls' },
		unmeasured: RECORDED_TRACK,
	},
	'routes/runs/[id]/+page.svelte': {
		hosts: ['lib/components/CoursePreview3D.svelte', 'lib/components/RunMap.svelte'],
		unmeasured: `${PREVIEW_DIALOG}; and ${RECORDED_TRACK}`,
	},
	'routes/races/[id]/+page.svelte': { hosts: ['lib/components/CoursePreview3D.svelte'], unmeasured: PREVIEW_DIALOG },
	'routes/segments/[id]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
	'routes/share/course/[region]/[park]/[course]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
	'routes/share/run/[id]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
	'routes/u/[id]/+page.svelte': { hosts: ['lib/components/RunMap.svelte'], unmeasured: RECORDED_TRACK },
};

/// RunMap pages that give it `courseJump`, which puts it on the stack.
const COURSE_MAP_PAGES = ['routes/parks/[region]/[park]/[course]/+page.svelte'];

type Owed = { rule: number; still: RegExp; why: string };

/// What the 2026-12-21 sweep left against the seven rules, each with the
/// source that shows it is still there. May only shrink: a fix drops its
/// entry, nothing joins.
const OWED: Record<string, Owed[]> = {
	'routes/live/[id]/+page.svelte': [
		{
			rule: 3,
			still: /new maplibregl\.GeolocateControl\(/,
			why: "MapLibre's own locate button in the map's top corner, beside the stack whose locate seat is Re-centre; where the viewer's own place goes is a product choice",
		},
	],
	'lib/components/RunMap.svelte': [
		{
			rule: 3,
			still: /\.replay-btn\s*\{\s*position:\s*absolute/,
			why: 'a labelled Replay button over a recorded track; the track pages have no sheet or stack to move it to yet',
		},
		{
			rule: 3,
			still: /\.pace-control\s*\{\s*position:\s*absolute/,
			why: 'the labelled Pace colours chip and its legend over a recorded track',
		},
	],
	'lib/components/RouteBuilder.svelte': [
		{
			rule: 3,
			still: /\.draw-hint\s*\{\s*position:\s*absolute/,
			why: 'the freehand status note and the routing note float over the canvas, as the phone builder keeps its status pill: what the reader draws with',
		},
	],
	'routes/routes/new/+page.svelte': [
		{
			rule: 4,
			still: /\.canvas-empty\s*\{\s*position:\s*absolute/,
			why: 'the "click anywhere to start" card and the routing error float over the canvas rather than standing in the form column',
		},
	],
	'routes/share/course/[region]/[park]/[course]/+page.svelte': [
		{
			rule: 6,
			still: /class="btn btn-primary" href=\{appHref\}[\s\S]*class="btn btn-primary"\s+href="\/login\?signup=1/,
			why: 'a signed-out reader sees two filled buttons, See the boards and the sign-up card; which one leads is a conversion choice',
		},
	],
	'routes/share/route/[id]/+page.svelte': [
		{
			rule: 6,
			still: /class="btn btn-primary btn-sm" href="\/login\?signup=1"[\s\S]*class="btn btn-primary" href="\/login\?signup=1"/,
			why: 'a signed-out reader sees two filled sign-up buttons, the ask under the stats and the card at the foot',
		},
	],
	'lib/components/CoursePreview3D.svelte': [
		{
			rule: 6,
			still: /class="btn btn-primary preview-play"[\s\S]*class="btn btn-primary btn-sm preview-video"/,
			why: 'Play and Save video are both filled once a video is ready',
		},
	],
};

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

function mapsReached(page: string): string[] {
	const seen = new Set<string>();
	const queue = [page];
	while (queue.length > 0) {
		const path = queue.pop()!;
		if (seen.has(path)) continue;
		seen.add(path);
		const source = byPath.get(path)!;
		for (const [, spec] of source.matchAll(/(?:from|import\()\s*['"]([^'"]+\.svelte)['"]/g)) {
			const target = spec.startsWith('#lib/')
				? `lib/${spec.slice(5)}`
				: spec.startsWith('.')
					? normalize(join(dirname(path), spec))
					: null;
			if (target && byPath.has(target)) queue.push(target);
		}
	}
	return [...seen].filter((path) => /maplibregl\.Map\(/.test(byPath.get(path)!)).sort();
}

test('every page that reaches a map is in MAP_PAGES with the maps it hosts, and every entry is live (issue #1631)', () => {
	const reached = new Map<string, string[]>();
	for (const [path] of files) {
		if (!/(^|\/)\+page\.svelte$/.test(path)) continue;
		const hosts = mapsReached(path);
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

test("a map page's stack has its seat measured by an e2e spec, or says why not", () => {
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
		const text = readFileSync(spec, 'utf8');
		assert.ok(text.includes(`'${page.seat.stack}'`), `${page.seat.spec} no longer finds ${page.seat.stack}`);
		assert.match(text, /expectStackSeat\(|getBoundingClientRect\(\)\.bottom/, `${page.seat.spec} no longer measures the stack's seat`);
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

test('no keyboard hint or other block is pinned to a tool map\'s bottom end corner, the credit\'s and the stack\'s (rules 1 and 7)', () => {
	const corner = /\{[^{}]*position:\s*absolute;[^{}]*\}/g;
	for (const path of ON_THE_STACK) {
		const source = byPath.get(path)!;
		const style = source.slice(source.lastIndexOf('<style'));
		for (const block of style.match(corner) ?? []) {
			const foot = /(?<![-\w])(bottom|inset-block-end):\s*[\d.]+(px|rem)/.test(block);
			const end = /(?<![-\w])(right|inset-inline-end):\s*[\d.]+(px|rem)/.test(block);
			assert.ok(!(foot && end), `${path} pins a block to the map's bottom end corner:\n${block}`);
		}
	}
});
