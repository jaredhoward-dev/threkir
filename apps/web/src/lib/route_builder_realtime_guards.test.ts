// Source-level guards for two recent fixes on the web side. Each
// test reads a Svelte file as text and asserts a pattern is present,
// with a reason a future editor can read before deciding it's safe
// to break.
//
// 1. RouteBuilder.svelte mutate functions (addWaypoint /
//    insertWaypoint / removeWaypoint / undoWaypoint) all end in
//    `emitUpdate()`. The parent page reads waypointCount + the
//    Calculate-button gating + the "Click to start" overlay off
//    the update event; missing this call leaves the sidebar UI
//    stuck at "0 waypoints" even after the user has dropped pins.
//    Pre-fix, only updateStraightLine's <2-waypoint early return
//    emitted, which silently broke the Calculate gate from the
//    second click onwards. See `apps/web/src/lib/components/
//    RouteBuilder.svelte` and the in-line addWaypoint comment.
//
// 2. /clubs/[slug] + /clubs/[slug]/events/[id] expose a
//    `realtime-ready` class on the page wrapper via a broadcast
//    roundtrip: subscribe → on SUBSCRIBED, send a self-broadcast
//    "ready-ping" → listen for the echo → flip realtimeReady true.
//    The roundtrip proves the channel is fully wired bidirectionally;
//    a plain SUBSCRIBED ack trails the postgres_changes filter
//    setup by a tick and isn't a safe signal on its own. The
//    multi-context e2e suite (event-race-control.spec.ts +
//    realtime.spec.ts) relies on this signal. Pin the shape so a
//    refactor that drops it from either page fails here loudly.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

function read(...parts: string[]): string {
	return readFileSync(resolve(...parts), 'utf-8');
}

test('RouteBuilder.svelte: addWaypoint emits an update', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	// Match `export function addWaypoint` up to the next `}` that
	// matches the function's body, then assert emitUpdate is inside.
	const m = src.match(
		/export function addWaypoint\([^)]*\) \{[\s\S]*?\n\t\}/,
	);
	assert.ok(m, 'addWaypoint must exist as a top-level exported function');
	assert.match(
		m![0],
		/emitUpdate\(\)/,
		'addWaypoint must call emitUpdate() so the parent page learns ' +
			'about the new waypoint. Without it, waypointCount stays ' +
			'wrong, Calculate stays disabled, and the empty-state overlay ' +
			'never clears — exactly the regression def4839 fixed.',
	);
});

test('RouteBuilder.svelte: insertWaypoint emits an update', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const m = src.match(
		/export function insertWaypoint\([^)]*\) \{[\s\S]*?\n\t\}/,
	);
	assert.ok(m, 'insertWaypoint must exist');
	assert.match(
		m![0],
		/emitUpdate\(\)/,
		'insertWaypoint mutates `waypoints` (splice) and must emit so ' +
			'the parent sees the new count.',
	);
});

test('RouteBuilder.svelte: removeWaypoint emits an update', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const m = src.match(
		/export function removeWaypoint\([^)]*\) \{[\s\S]*?\n\t\}/,
	);
	assert.ok(m, 'removeWaypoint must exist');
	assert.match(
		m![0],
		/emitUpdate\(\)/,
		'removeWaypoint mutates `waypoints` and must emit so the parent ' +
			'sees the decreased count + the Calculate button re-disables ' +
			'when count drops below 2.',
	);
});

test('RouteBuilder.svelte: undoWaypoint emits an update', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const m = src.match(
		/export function undoWaypoint\([^)]*\) \{[\s\S]*?\n\t\}/,
	);
	assert.ok(m, 'undoWaypoint must exist');
	assert.match(
		m![0],
		/emitUpdate\(\)/,
		'undoWaypoint pops `waypoints` and must emit so Ctrl+Z is ' +
			'visible in the sidebar (waypointCount drops, Calculate ' +
			're-evaluates).',
	);
});

// ──────────────────────────────────────────────────────────────────
// Realtime-ready broadcast roundtrip

function assertRealtimeReadyBroadcastRoundtrip(
	source: string,
	pageName: string,
): void {
	// Channel is opted into receiving its own broadcasts.
	assert.match(
		source,
		/config:\s*\{\s*broadcast:\s*\{\s*self:\s*true\s*\}\s*\}/,
		`${pageName}: channel must declare \`config: { broadcast: { self: true } }\` ` +
			'so the ready-ping echoes back to the sender. Without ' +
			'self-receive, the broadcast handler below never fires and ' +
			'realtimeReady stays false — every test that waits on ' +
			'.realtime-ready times out.',
	);

	// The ready-ping listener is registered.
	assert.match(
		source,
		/\.on\(\s*['"]broadcast['"]\s*,\s*\{\s*event:\s*['"]ready-ping['"]\s*\}/,
		`${pageName}: the ready-ping broadcast handler must be ` +
			"registered with `.on('broadcast', { event: 'ready-ping' }, ...)`. " +
			'It is what flips realtimeReady = true.',
	);

	// On SUBSCRIBED the page sends the self-broadcast.
	assert.match(
		source,
		/\.send\(\s*\{\s*type:\s*['"]broadcast['"],\s*event:\s*['"]ready-ping['"]/,
		`${pageName}: the .subscribe() callback must send a ` +
			"`{ type: 'broadcast', event: 'ready-ping', ... }` message " +
			'on SUBSCRIBED so the roundtrip can complete.',
	);

	// The wrapper's class attribute carries realtime-ready while it holds.
	assert.match(
		source,
		/class=\{\['page', \{[^{}]*'realtime-ready': realtimeReady\s*(?:,[^{}]*)?\}\]\}/,
		`${pageName}: the rendered page wrapper must carry ` +
			"`'realtime-ready': realtimeReady` in its class. The e2e suite waits " +
			'on `.realtime-ready` before triggering its service-role ' +
			'INSERTs / Arm-race clicks; without the class binding the ' +
			'multi-context tests race the postgres_changes filter wiring.',
	);
}

test('/clubs/[slug] page exposes the realtime-ready broadcast roundtrip', () => {
	const src = read('src/routes/clubs/[slug]/+page.svelte');
	assertRealtimeReadyBroadcastRoundtrip(src, '/clubs/[slug]');
});

test('/clubs/[slug]/events/[id] page exposes the realtime-ready broadcast roundtrip', () => {
	const src = read('src/routes/clubs/[slug]/events/[id]/+page.svelte');
	assertRealtimeReadyBroadcastRoundtrip(src, '/clubs/[slug]/events/[id]');
});

// ──────────────────────────────────────────────────────────────────
// Linked cursor: ElevationProfile hover → RunMap hover-marker.
// The chart raises `onhover(idx | null)`; the parent state propagates
// idx to RunMap, which paints a pulsing dot at track[idx]. Source-
// level guards on each piece so a refactor can't silently disconnect
// the chain.

test('ElevationProfile.svelte: exposes onhover prop driven by crosshair', () => {
	const src = read('src/lib/components/ElevationProfile.svelte');
	assert.match(
		src,
		/onhover\?:\s*\(idx:\s*number\s*\|\s*null\)\s*=>\s*void/,
		'ElevationProfile must declare an onhover prop of shape (idx | null) ' +
			'so the parent can drive a chart-to-map linked cursor.',
	);
	// And the prop must actually fire — search for the effect that
	// dispatches the current crosshair idx.
	assert.match(
		src,
		/onhover\?\.\(/,
		'ElevationProfile must invoke onhover (e.g. via an effect on the ' +
			"crosshair index) — declaring the prop alone doesn't help if it's never fired.",
	);
	assert.match(
		src,
		/lastEmittedIdx/,
		'ElevationProfile should dedupe identical idx emits across rapid ' +
			'pointermove ticks (lastEmittedIdx guard); otherwise the parent ' +
			'gets a callback storm.',
	);
});

test('RunMap.svelte: accepts hoverIdx + renders the hover-marker', () => {
	const src = read('src/lib/components/RunMap.svelte');
	assert.match(
		src,
		/hoverIdx\?:\s*number\s*\|\s*null/,
		'RunMap must declare a hoverIdx prop of shape (number | null).',
	);
	assert.match(
		src,
		/renderHoverMarker/,
		'RunMap must define a renderHoverMarker helper that paints a ' +
			'marker at track[hoverIdx].',
	);
	// The marker is reused across ticks (mutated, not rebuilt) — keep
	// that contract so dragging the chart cursor doesn't churn DOM.
	assert.match(
		src,
		/hoverMarker\.setLngLat/,
		'RunMap should reuse the same hover-marker handle and only ' +
			'mutate its position (not rebuild on every tick).',
	);
	// data-testid is the affordance the e2e suite waits on.
	assert.match(
		src,
		/data-testid['"][^>]*chart-hover-marker/,
		'RunMap should tag the hover-marker DOM with ' +
			'data-testid="chart-hover-marker" so the e2e test can pin it.',
	);
});

test('/runs/[id] wires ElevationProfile.onhover into RunMap.hoverIdx', () => {
	const src = read('src/routes/runs/[id]/+page.svelte');
	assert.match(
		src,
		/let chartHoverIdx\s*=\s*\$state<number \| null>/,
		'/runs/[id] must hold chartHoverIdx state so the chart can feed ' +
			'the map.',
	);
	assert.match(
		src,
		/hoverIdx=\{chartHoverIdx\}/,
		'RunMap must receive hoverIdx={chartHoverIdx}.',
	);
	assert.match(
		src,
		/onhover=\{\(idx\)\s*=>\s*\(chartHoverIdx = idx\)\}/,
		'ElevationProfile must feed chartHoverIdx via its onhover prop.',
	);
});

test('/share/run/[id] (RunShareView) wires the same linked cursor', () => {
	const src = read('src/lib/components/RunShareView.svelte');
	assert.match(
		src,
		/let chartHoverIdx/,
		'RunShareView must hold chartHoverIdx state.',
	);
	assert.match(src, /hoverIdx=\{chartHoverIdx\}/);
	assert.match(src, /onhover=\{\(idx\)\s*=>\s*\(chartHoverIdx = idx\)\}/);
});

test('/routes/[id] wires the linked cursor and aligns elevations with displayWaypoints', () => {
	const src = read('src/routes/routes/[id]/+page.svelte');
	// The profile must be drawn from displayWaypoints (not the raw
	// route.waypoints) so the chart idx-space matches the clipped
	// polyline non-owners see. Without this, the chart's idx → map
	// marker lookup lands at a point the user can't see. routeElevation
	// returns its profile 1:1 with the waypoints it is given.
	assert.match(
		src,
		/let elevation\s*=\s*\$derived\(routeElevation\([^,]+,\s*displayWaypoints\)\)/,
		'/routes/[id] elevations must derive from displayWaypoints, not ' +
			'route.waypoints — keeps the chart idx-space aligned with the ' +
			'polyline (matters for non-owners with a clipped trace).',
	);
	assert.match(src, /elevations=\{elevation\.profile\}/);
	assert.match(src, /let chartHoverIdx/);
	assert.match(src, /hoverIdx=\{chartHoverIdx\}/);
	assert.match(src, /onhover=\{\(idx\)\s*=>\s*\(chartHoverIdx = idx\)\}/);
});

// ──────────────────────────────────────────────────────────────────
// Generate-by-distance picker markers.
//
// Field report: picking a start on the map only confirmed the
// selection in the sidebar (a lat,lng text label); the visual
// marker on the map appeared only after clicking Generate, leaving
// the user to verify the pick by side effect. The fix exposes
// setGenerationStart / setGenerationEnd on RouteBuilder and the page
// wires them via $effect so the marker tracks the picked coords in
// real time. Pin the API + the wiring so a refactor that drops
// either side fails here loudly.

test('RouteBuilder.svelte: exposes setGenerationStart + setGenerationEnd', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	assert.match(
		src,
		/export function setGenerationStart\(/,
		'setGenerationStart export must exist — the page calls it from a ' +
			'$effect to paint the picked start point on the map.',
	);
	assert.match(
		src,
		/export function setGenerationEnd\(/,
		'setGenerationEnd export must exist for parity with the optional ' +
			'end-point picker.',
	);
	// data-testid lets the e2e suite assert presence without coupling
	// to a CSS-class-only marker.
	assert.match(
		src,
		/data-testid['"]?[^'"]*generation-endpoint-/,
		'Endpoint markers must be tagged with data-testid="generation-' +
			'endpoint-start" / "-end" so the e2e suite can assert on them.',
	);
});

test('/routes/new wires picked start/end into RouteBuilder markers', () => {
	const src = read('src/routes/routes/new/+page.svelte');
	assert.match(
		src,
		/builder\?\.setGenerationStart\(startPoint\)/,
		'Page must feed startPoint into builder.setGenerationStart() ' +
			'(inside a $effect) so the green flag tracks every change.',
	);
	assert.match(
		src,
		/builder\?\.setGenerationEnd\(endPoint\)/,
		'Page must feed endPoint into builder.setGenerationEnd() so the ' +
			'red flag tracks every change.',
	);
});

test('RouteTrackPreview renders a static map image when a key is available', () => {
	const src = read('src/lib/components/RouteTrackPreview.svelte');
	assert.match(
		src,
		/trackThumbnailUrlFromEnv\(/,
		'RouteTrackPreview must call trackThumbnailUrlFromEnv to construct a ' +
			'static map URL with the polyline drawn on top — ' +
			'fixes the "I only see the line, not the map" complaint on ' +
			'the /routes grid.',
	);
	assert.match(
		src,
		/<StaticMapImage\b[^>]*\blazy\b/,
		'Static-map images must be lazy-loaded — a long list of route ' +
			'cards otherwise fires N MapTiler requests on page load.',
	);
	assert.match(
		src,
		/<StaticMapImage\b[^>]*\btestid="route-preview-map"/,
		'The static-map img must be tagged with ' +
			'data-testid="route-preview-map" so the e2e can pin it.',
	);
});

test('events page also broadcasts race-state-changed alongside DB writes', () => {
	// Reason: race_sessions writes (Arm / GO / End) on a freshly
	// subscribed channel can land inside the postgres_changes
	// filter-wiring window and get dropped on the subscriber side.
	// The event page works around this by emitting a
	// `race-state-changed` broadcast right after each write — the
	// broadcast path is gated only on the JOIN ack (which we've
	// already proven complete via the ready-ping roundtrip above).
	// Members listen for both: broadcast = fast path, postgres_changes
	// = late-joiner fallback. See fix in 2b08d04.
	const src = read('src/routes/clubs/[slug]/events/[id]/+page.svelte');
	assert.match(
		src,
		/broadcastRaceStateChanged/,
		'event page must declare the `broadcastRaceStateChanged()` helper.',
	);
	assert.match(
		src,
		/event:\s*['"]race-state-changed['"]/,
		"helper must emit a `'race-state-changed'` broadcast event.",
	);
	// And the handlers all call it after their respective writes.
	for (const hdr of ['handleArm', 'handleStart', 'confirmEndRace']) {
		const fn = src.match(
			new RegExp(`async function ${hdr}\\([^)]*\\)[\\s\\S]*?\\n\\t\\}`),
		);
		assert.ok(fn, `${hdr} must exist`);
		assert.match(
			fn![0],
			/broadcastRaceStateChanged\(\)/,
			`${hdr} must call broadcastRaceStateChanged() after the ` +
				'race_sessions write so the fast-path delivers to ' +
				'subscribed members without waiting for postgres_changes.',
		);
	}
});

// 3. Route-builder "locate / set point" affordances must recentre the
//    map, and the keyboard-shortcuts hint must not share the bottom-left
//    corner with the empty-state onboarding card. Both came from the
//    "this page feels very unusable" field report:
//      - the start/end "use my location" + typed-coord buttons set a
//        sidebar label + painted a marker but never panned the map, so
//        on the default world view the click looked dead;
//      - the "Click anywhere to start" card (.canvas-empty, z-index 5)
//        sat UNDER a keyboard shortcuts hint pinned to the same corner;
//        the hint is off the canvas now (issue #1631).

test('RouteBuilder.svelte: exposes a flyTo export that recentres the map', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	assert.match(
		src,
		/export function flyTo\(\s*lngLat[^)]*\)(?::\s*\w+)?\s*\{[\s\S]*?recentreMap\(/,
		'RouteBuilder must export flyTo() that recentres the map — the page ' +
			'uses it to recentre on a located / typed Generate start/end so ' +
			'the click has visible feedback.',
	);
});

test('RouteBuilder.svelte: recentre jumps instead of animating until the map is loaded', () => {
	// An animated flyTo silently no-ops until the map's style has loaded (the
	// render loop that advances the easing only starts then). A recentre fired
	// in that window — MapTiler slow to return the style, or no style at all in
	// e2e — was dropped and the map sat frozen at its initial centre, which is
	// exactly what failed three tests-e2e/routes/builder.spec.ts cases on shard
	// 9/14 (runs 27278730321 on main, 27279121404 on the PR; Received 31.6 =
	// the untouched [0,20] world-view centre, both retries). recentreMap() must
	// gate on map.loaded(): jumpTo (instant, load-independent) before load, the
	// bounded flyTo after. Reverting to a bare animated flyTo brings the flake
	// back. The three recentre sites (search pick, locate button, flyTo export)
	// must route through recentreMap so none of them can re-introduce a raw
	// pre-load flyTo.
	const src = read('src/lib/components/RouteBuilder.svelte');
	const fn = src.match(/function recentreMap\([^)]*\)(?::\s*\w+)?\s*\{[\s\S]*?\n\t\}/);
	assert.ok(fn, 'recentreMap() must exist');
	assert.match(fn![0], /map\.loaded\(\)/, 'recentreMap must gate on map.loaded()');
	assert.match(
		fn![0],
		/map\.flyTo\(\{[^}]*duration:\s*RECENTRE_FLY_MS/,
		'recentreMap must animate with a bounded duration once loaded',
	);
	assert.match(
		fn![0],
		/map\.jumpTo\(/,
		'recentreMap must jumpTo before load so the recentre is never dropped',
	);
	// No recentre call site may animate directly: the only map.flyTo in the
	// file lives inside recentreMap (guarded by map.loaded()).
	const flyToCount = (src.match(/map\.flyTo\(/g) ?? []).length;
	assert.equal(flyToCount, 1, 'the only map.flyTo must be the load-gated one inside recentreMap');
});

test('the keyboard shortcuts are the panel\'s Tips & shortcuts list, never a hint floating on the canvas', () => {
	// The hint used to float in the canvas's bottom corner: first on the
	// .canvas-empty card (bottom-left), then on the basemap credit and in the
	// control stack's seat (bottom-right; issue #1631 rules 1, 3 and 7).
	const builder = read('src/lib/components/RouteBuilder.svelte');
	assert.doesNotMatch(builder, /shortcuts-hint|<kbd>/, 'RouteBuilder draws a keyboard hint over the map again');
	const page = read('src/routes/routes/new/+page.svelte');
	const help = page.match(/<details class="help"[\s\S]*?<\/details>/);
	assert.ok(help, 'the /routes/new panel has no Tips & shortcuts list');
	for (const key of ['routeNew.tipUndo', 'routeNew.tipEsc', 'routeNew.tipRightClick']) {
		assert.ok(help![0].includes(`m('${key}')`), `the Tips & shortcuts list lost ${key}`);
	}
});

test('routes/new/+page.svelte: useMyLocation pans the map and locates through locateReader', () => {
	const src = read('src/routes/routes/new/+page.svelte');
	const fn = src.match(/function useMyLocation\([^)]*\)\s*\{[\s\S]*?\n\t\}/);
	assert.ok(fn, 'useMyLocation must exist');
	assert.match(
		fn![0],
		/locateReader\(navigator\)/,
		'useMyLocation must locate through locateReader, which says why a ' +
			'browser with no geolocation, a refusal or a missing position found nothing.',
	);
	assert.match(
		fn![0],
		/builder\?\.flyTo\(/,
		'useMyLocation must call builder.flyTo on success so the map recentres ' +
			'on the located point — without it the button looks dead on the ' +
			'default world view.',
	);
});

test('routes/new/+page.svelte: every way of choosing a point drops a position still on its way', () => {
	// A position used to be dropped only when the point had changed, so a start
	// typed and then cleared, or a pick on the map under way, was overwritten.
	const src = read('src/routes/routes/new/+page.svelte');
	const writer = src.match(/\tfunction setPoint\([\s\S]*?\n\t\}/);
	assert.ok(writer, 'setPoint must exist');
	assert.match(writer[0], /dropLocate\(target\)/);
	assert.doesNotMatch(
		src.replace(writer[0], ''),
		/(?<!let )\b(?:startPoint|endPoint) = (?!\$state|null\))/,
		'write the start and end through setPoint',
	);
	assert.match(src.match(/function pickOnMap\([\s\S]*?\n\t\}/)?.[0] ?? '', /dropLocate\(target\)/);
	for (const target of ['start', 'end']) {
		assert.ok(src.includes(`aria-busy={locating.${target}}`) && src.includes(`aria-disabled={locating.${target}}`));
	}
});

test('routes/new/+page.svelte: every generation waits for a position still on its way', () => {
	// Generate pressed while the start was being located drew the loop from the
	// map's centre, and the page then showed the position as its start
	// (decisions § 3541).
	const src = read('src/routes/routes/new/+page.svelte');
	const calls = [...src.matchAll(/builder\?\.generateLoop\(/g)].length;
	let waiting = 0;
	for (const name of ['handleGenerateLoop']) {
		const fn = src.match(new RegExp(`async function ${name}\\(\\) \\{[\\s\\S]*?\\n\\t\\}`))?.[0] ?? '';
		const wait = fn.indexOf(`waitsForLocation(${name})`);
		assert.ok(wait > 0 && wait < fn.indexOf('builder?.generateLoop('), `${name} must wait first`);
		waiting++;
	}
	assert.equal(calls, waiting, 'a new caller of generateLoop must wait for the position too');
	assert.match(src.match(/function dropLocate\([\s\S]*?\n\t\}/)?.[0] ?? '', /if \(locating\[target\]\) generateWaiting = null;/);
});

test('routes/new/+page.svelte: a generation is stopped once the choices it was asked for change', () => {
	// A start chosen while a loop was being generated was shown as the start of
	// the loop drawn from the old one (decisions § 3634).
	const src = read('src/routes/routes/new/+page.svelte');
	const key = src.match(/const generateInputs = \$derived\([\s\S]*?\n\t\);/)?.[0] ?? '';
	for (const input of ['start: startPoint', 'end: endPoint', 'targetKm', 'preference', 'allowedStreets']) {
		assert.ok(key.includes(input), `${input} must be one of the choices a request belongs to`);
	}
	assert.match(
		src,
		/\$effect\(\(\) => \{\n\t\tif \(generating && generating\.inputs !== generateInputs\) untrack\(cancelGenerating\);/,
	);
	assert.match(
		src,
		/\$effect\(\(\) => \{\n\t\tif \(answered && answered\.inputs !== generateInputs\) untrack\(withdrawAnswer\);/,
		'an offer made for the old choices must go with them',
	);
	const calls = [...src.matchAll(/builder\?\.(?:generateLoop|drawGeneratedLoop)\(/g)].length;
	const owned = [...src.matchAll(/generateWith\(\(\) => (?:\{[^}]*return )?builder\?\.(?:generateLoop|drawGeneratedLoop)\(/g)].length;
	assert.ok(owned > 0 && owned === calls, 'draw a loop through generateWith, so a changed choice stops it');
	const run = src.match(/async function generateWith\([\s\S]*?\n\t\}/)?.[0] ?? '';
	const stale = run.indexOf('if (generating !== run) return false;');
	assert.ok(stale > run.indexOf('await draw()') && stale < run.indexOf('routed ='), 'a stopped run must not touch the page');
});

test('RouteBuilder: a stopped generation drops its request and leaves the map to what came next', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const fn = (name: string) => src.match(new RegExp(`function ${name}\\([\\s\\S]*?\\n\\t\\}`))?.[0] ?? '';
	const stop = fn('stopGeneration');
	for (const step of ['generation.abort()', 'generation = null', 'routeVersion++', 'restoreBeforeGeneration()', 'isRouting = false']) {
		assert.ok(stop.includes(step), `stopGeneration must do ${step}`);
	}
	assert.match(fn('generateLoopFromServer'), /fetch\('\/api\/routes\/generate', \{[\s\S]*?\n\t\t\t\tsignal,/);
	for (const name of ['drawGeneratedLoop', 'generateLoop']) {
		const end = fn(name).split('} finally {')[1] ?? '';
		assert.match(end, /^\s*if \(generation === run\) \{/, `${name} must not clean up after a newer run`);
	}
	// Clear used to be undone when the old request ended and put its points back.
	for (const name of ['clearWaypoints', 'invalidateCalculatedRoute', 'undoWaypoint', 'outAndBack']) {
		assert.match(fn(name), /^[^\n]*\n\t\tstopGeneration\(\);/, `${name} must stop the generation first`);
	}
	const match = fn('matchDrawing');
	assert.ok(
		match.indexOf('keepBeforeGeneration()') > 0 && match.indexOf('keepBeforeGeneration()') < match.indexOf('clearWaypoints()'),
		'a drawing must keep what it replaces, so Cancel can put it back',
	);
	assert.match(match, /generation = run;/, 'Cancel must also end the matching of a drawing');
	const leave = src.match(/\n\tonDestroy\(\(\) => \{[\s\S]*?\n\t\}\);/)?.[0] ?? '';
	assert.ok(leave.includes('generation?.abort()') && leave.includes('routeVersion++'));
	const click = src.match(/map\.on\('click', [\s\S]*?\n\t\t\}\);/)?.[0] ?? '';
	assert.ok(
		click.indexOf('onmapclick(e.lngLat)') > 0 && click.indexOf('onmapclick(e.lngLat)') < click.indexOf('if (isRouting) return;'),
		'Pick on map must work while a route is being generated',
	);
});

test('RouteBuilder: opening the map reads a position only when location is already allowed', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const start = src.match(/\n\tfunction startMap\(\)\s*\{[\s\S]*?\n\t\}/);
	assert.ok(start, 'startMap must exist');
	assert.match(start![0], /quietFix\(/, 'the opening centre comes from quietFix, which never prompts');
	assert.doesNotMatch(start![0], /navigator\.geolocation/);
	const setup = src.match(/\n\tfunction setupMap\(\)\s*\{[\s\S]*?\n\t\}/);
	assert.ok(setup, 'setupMap must exist');
	assert.doesNotMatch(setup![0], /navigator\.geolocation/);
	assert.match(
		setup![0],
		/locatePermission\(navigator\)[\s\S]*?'granted'\) watchReader\(\)/,
		'the reader dot is watched on load only with a grant already held',
	);
});

test('routes/new/+page.svelte: applyCoords pans the map to the typed point', () => {
	const src = read('src/routes/routes/new/+page.svelte');
	const fn = src.match(/function applyCoords\([^)]*\)\s*\{[\s\S]*?\n\t\}/);
	assert.ok(fn, 'applyCoords must exist');
	assert.match(
		fn![0],
		/builder\?\.flyTo\(/,
		'applyCoords must call builder.flyTo so a typed Generate start/end ' +
			'(likely off-screen) is brought into view.',
	);
});

// 4. routes/new export filenames must survive a non-ASCII route name: both
//    exports name the file through safeFileStem, whose fallback covers a name
//    with nothing a filesystem accepts.
test('routes/new/+page.svelte: both exports name the file through safeFileStem', () => {
	const src = read('src/routes/routes/new/+page.svelte');
	for (const h of ['handleExportGpx', 'handleExportKml']) {
		const hh = src.match(new RegExp(`function ${h}\\([^)]*\\)\\s*\\{[\\s\\S]*?\\n\\t\\}`));
		assert.ok(hh, `${h} must exist`);
		assert.match(hh![0], /safeFileStem\(name, 'route'\)/, `${h} must name its file through safeFileStem`);
	}
});

// 5. RouteBuilder mid-route insertion must use the pure point-to-segment
//    helper, not a distance-to-midpoint heuristic. The midpoint version
//    mis-picked the segment for a click near the far end of a long
//    segment (a shorter neighbour's midpoint scored closer), inserting
//    the new waypoint into the wrong segment. See insert_index.ts +
//    insert_index.test.ts.
test('RouteBuilder.svelte: findInsertIndex delegates to nearestInsertIndex', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	assert.match(
		src,
		/import \{ nearestInsertIndex \} from '#lib\/routes\/insert_index\.ts'/,
		'RouteBuilder must import the pure nearestInsertIndex helper.',
	);
	const fn = src.match(/function findInsertIndex\([^)]*\)[^{]*\{[\s\S]*?\n\t\}/);
	assert.ok(fn, 'findInsertIndex must exist');
	assert.match(
		fn![0],
		/nearestInsertIndex\(/,
		'findInsertIndex must delegate to nearestInsertIndex (point-to-segment).',
	);
	assert.doesNotMatch(
		fn![0],
		/midpoint|\(a\.lng \+ b\.lng\) \/ 2/,
		'findInsertIndex must NOT reintroduce the distance-to-midpoint heuristic.',
	);
});

// 6. Numbered pin labels must be renumbered after a waypoint splice.
//    createWaypointMarker bakes the 1-based number in at creation, so a
//    mid-route insert / middle delete shifts later indices and leaves
//    stale numbers (a duplicate appears, the top number goes missing).
//    updateMarkerStyles is the mutation funnel, so it must renumber.
test('RouteBuilder.svelte: updateMarkerStyles renumbers pin labels after a splice', () => {
	const src = read('src/lib/components/RouteBuilder.svelte');
	const fn = src.match(/function updateMarkerStyles\([^)]*\)[^{]*\{[\s\S]*?\n\t\}/);
	assert.ok(fn, 'updateMarkerStyles must exist');
	assert.match(
		fn![0],
		/renumberMarkers\(\)/,
		'updateMarkerStyles must call renumberMarkers() so insert / remove ' +
			'keep the 1..N pin numbers correct.',
	);
	const rn = src.match(/function renumberMarkers\([^)]*\)[^{]*\{[\s\S]*?\n\t\}/);
	assert.ok(rn, 'renumberMarkers helper must exist');
	assert.match(
		rn![0],
		/waypoint-marker-label[\s\S]*textContent\s*=\s*String\(i \+ 1\)/,
		'renumberMarkers must rewrite each label span to its current index+1.',
	);
});
