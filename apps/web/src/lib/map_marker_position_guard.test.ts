// Guard-rail: a map marker's own element is placed by MapLibre, which gives it
// `position: absolute` and an inline transform. A `position` set on that same
// element competes with MapLibre's rule at equal weight, so whichever
// stylesheet loaded last wins: right on a direct visit, and wrong on a page
// reached from another map, where `position: relative` stacked each route pin
// under the one before it (decisions § 3258). An absolute element still
// anchors an absolute child, so nothing needs `relative` there.
//
//   * every `new maplibregl.Marker(` given an element is in MARKER_ELEMENTS
//     with the classes that element takes, so a new marker joins the check;
//   * no rule whose subject is one of those classes, in any component or
//     stylesheet, sets `position` to anything but `absolute`;
//   * no builder of a marker element sets it inline.
//
// Invocation:
//   npx tsx --test src/lib/map_marker_position_guard.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { stripComments } from '#lib/core/strip_comments.ts';

const SRC = resolve(new URL('.', import.meta.url).pathname, '..');

/// Per file: how many markers it gives an element of its own, and the classes
/// those elements carry. `readerPlaceElement` (lib/routes/reader_place.ts)
/// carries none; its inline styles are checked below.
const MARKER_ELEMENTS: Record<string, { markers: number; classes: string[] }> = {
	'lib/components/RouteBuilder.svelte': {
		markers: 5,
		classes: [
			'crossing-marker',
			'crossing-marker-selected',
			'waypoint-marker',
			'waypoint-marker-implicated',
			'km-marker',
			'generation-endpoint',
			'user-location-dot',
		],
	},
	'lib/components/RunMap.svelte': {
		markers: 9,
		classes: ['animated-dot', 'map-tag', 'map-tag-action', 'hover-marker', 'segment-pin', 'course-pin'],
	},
	'lib/components/CourseLinesMap.svelte': { markers: 2, classes: ['gate-marker'] },
	'lib/components/CoursePreview3D.svelte': { markers: 1, classes: ['course-preview-position'] },
	'lib/components/parks/ParksMap.svelte': { markers: 2, classes: ['park-marker', 'park-pin', 'park-group'] },
	'lib/components/parks/ParkCoursesMap.svelte': { markers: 2, classes: ['park-start-here'] },
	'routes/live/[id]/+page.svelte': { markers: 2, classes: ['runner-dot'] },
};

function walk(dir: string): string[] {
	return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
		const path = join(dir, e.name);
		if (e.isDirectory()) return walk(path);
		return /\.(svelte|ts|css)$/.test(e.name) && !/\.test\.ts$/.test(e.name) ? [path] : [];
	});
}

const FILES = walk(SRC).map((path) => ({
	path: relative(SRC, path),
	source: stripComments(readFileSync(path, 'utf8')),
}));

/// The options of every `new <x>.Marker(` in `source` that names an element.
function elementMarkers(source: string): number {
	return [...source.matchAll(/new\s+[\w.]*\bMarker\(\s*\{\s*(\w+)/g)].filter((m) => m[1] === 'element').length;
}

/// Each rule placing one of `classes` other than absolutely, as its selector.
function misplaced(css: string, classes: Iterable<string>): string[] {
	const roots = new Set(classes);
	const hits: string[] = [];
	for (const [, selectors, body] of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
		const position = /(?:^|[;\s])position\s*:\s*([\w-]+)/.exec(body)?.[1];
		if (!position || position === 'absolute') continue;
		for (const selector of selectors.split(',')) {
			const subject = selector
				.replace(/:global\(([^()]*)\)/g, '$1')
				.trim()
				.split(/[\s>+~]+/)
				.at(-1)!;
			if (subject.includes('::')) continue;
			if ([...subject.matchAll(/\.([\w-]+)/g)].some((c) => roots.has(c[1]))) {
				hits.push(`${selector.trim()} { position: ${position} }`);
			}
		}
	}
	return hits;
}

/// The stylesheet part of a file; a script's braces are not rules.
function stylesOf(path: string, source: string): string {
	if (path.endsWith('.css')) return source;
	return [...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style(?=[\s/>])[^>]*>/g)].map((m) => m[1]).join('\n');
}

test('every marker given an element is registered with its classes', () => {
	const found: Record<string, number> = {};
	for (const { path, source } of FILES) {
		const markers = elementMarkers(source);
		if (markers > 0) found[path] = markers;
	}
	const registered = Object.fromEntries(Object.entries(MARKER_ELEMENTS).map(([path, m]) => [path, m.markers]));
	assert.deepEqual(found, registered, 'add the marker and its element classes to MARKER_ELEMENTS');
	for (const [path, { classes }] of Object.entries(MARKER_ELEMENTS)) {
		const source = FILES.find((f) => f.path === path)!.source;
		for (const name of classes) assert.ok(source.includes(name), `${path} no longer uses .${name}`);
	}
});

test('no marker element is positioned by a class of its own', () => {
	const classes = Object.values(MARKER_ELEMENTS).flatMap((m) => m.classes);
	const hits = FILES.flatMap(({ path, source }) =>
		misplaced(stylesOf(path, source), classes).map((hit) => `${path}: ${hit}`),
	);
	assert.deepEqual(hits, [], 'MapLibre places a marker element; drop its own position');
});

test('no marker element is positioned inline', () => {
	const builder = FILES.find((f) => f.path === 'lib/routes/reader_place.ts')!.source;
	assert.match(builder, /const place = document\.createElement/);
	assert.doesNotMatch(builder, /\bplace\.style\.position\b/);
	for (const path of Object.keys(MARKER_ELEMENTS)) {
		const source = FILES.find((f) => f.path === path)!.source;
		assert.doesNotMatch(source, /\bel\.style\.position\s*=/, path);
	}
});

test('the check reads the rule that misplaced the route pins', () => {
	const roots = ['waypoint-marker'];
	assert.deepEqual(misplaced(':global(.waypoint-marker) {\n\tposition: relative;\n\tcursor: pointer;\n}', roots), [
		':global(.waypoint-marker) { position: relative }',
	]);
	assert.equal(misplaced('.map .waypoint-marker:hover, .x { position: static }', roots).length, 1);
	assert.deepEqual(misplaced('.waypoint-marker { position: absolute }', roots), []);
	assert.deepEqual(misplaced('.waypoint-marker .flag { position: relative }', roots), []);
	assert.deepEqual(misplaced('.waypoint-marker-dot { position: relative }', roots), []);
	assert.deepEqual(misplaced('.waypoint-marker::after { position: relative }', roots), []);
});
