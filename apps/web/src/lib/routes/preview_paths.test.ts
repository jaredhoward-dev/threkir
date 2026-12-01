import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { previewPaths } from './preview_paths';
import { MAX_PREVIEW_POINTS } from './static_map';
import { projectTrack } from './track_projection';

/// A loop of `radiusM` sampled at `n` fixes with ~2 m of GPS jitter: an hour
/// of 1 Hz recording is 3,600 of these.
function loop(n: number, lat0 = 38.9, lng0 = -77.05, radiusM = 2000) {
	const dLat = radiusM / 111_320;
	const dLng = radiusM / (111_320 * Math.cos((lat0 * Math.PI) / 180));
	const out: { lat: number; lng: number }[] = [];
	for (let i = 0; i < n; i++) {
		const t = (2 * Math.PI * i) / (n - 1);
		const jitter = (Math.sin(i * 12.9898) * 2) / 111_320;
		out.push({ lat: lat0 + dLat * Math.sin(t) + jitter, lng: lng0 + dLng * Math.cos(t) });
	}
	return out;
}

test('a long track is drawn with at most MAX_PREVIEW_POINTS points', () => {
	const track = loop(20_000);
	assert.equal(projectTrack(track, 240, 100, 4).length, 20_000);
	const [line] = previewPaths([track], 240, 100, 4);
	assert.ok(line.length >= 2);
	assert.ok(line.length <= MAX_PREVIEW_POINTS, `drew ${line.length} points`);
});

test('a short line is drawn exactly as projectTrack draws it', () => {
	const track = loop(30);
	assert.deepEqual(previewPaths([track], 100, 100, 4), [projectTrack(track, 100, 100, 4)]);
});

test('several lines share one frame and keep their relative places', () => {
	const west = loop(5_000, 38.9, -77.1, 500);
	const east = loop(5_000, 38.9, -77.0, 500);
	const [w, e] = previewPaths([west, east], 200, 100, 6);
	assert.ok(w.length <= MAX_PREVIEW_POINTS && e.length <= MAX_PREVIEW_POINTS);
	const maxX = (pts: { x: number }[]) => Math.max(...pts.map((p) => p.x));
	const minX = (pts: { x: number }[]) => Math.min(...pts.map((p) => p.x));
	assert.ok(maxX(w) < minX(e), 'the western course stays west of the eastern one');
});

test('lines under two points are dropped; none left draws nothing', () => {
	assert.deepEqual(previewPaths([], 100, 100, 4), []);
	assert.deepEqual(previewPaths([[{ lat: 1, lng: 1 }]], 100, 100, 4), []);
	assert.equal(previewPaths([[{ lat: 1, lng: 1 }], loop(10)], 100, 100, 4).length, 1);
});

// cwd is apps/web (see `test:unit` in package.json).
function readComponent(...parts: string[]): string {
	return readFileSync(resolve('src', 'lib', 'components', ...parts), 'utf-8');
}

test('the SVG thumbnails draw through previewPaths, never the raw track', () => {
	for (const file of [['TrackPreview.svelte'], ['parks', 'ParkCourseLinesThumb.svelte']]) {
		const src = readComponent(...file);
		assert.match(src, /previewPaths\(/, `${file.join('/')} draws through previewPaths`);
		assert.doesNotMatch(src, /projectTrack\(/, `${file.join('/')} projects the raw track`);
	}
});

test('list thumbnails keep the simplified line, not the downloaded track', () => {
	const run = readComponent('RunTrackPreview.svelte');
	assert.match(run, /isTrackRenderable\(track\) \? previewPolyline\(track\) : \[\]/);
	assert.match(run, /new Map<string, Waypoint\[\] \| null>/);
	const route = readComponent('RouteTrackPreview.svelte');
	assert.match(route, /points = previewPolyline\(waypoints\)/);
	assert.match(route, /previewPolyline\(await fetchClippedRouteForViewer\(routeId\)\)/);
});

test('Avatar defers offscreen images', () => {
	assert.match(readComponent('Avatar.svelte'), /<img src=\{safeUrl\} alt="" loading="lazy"/);
});
