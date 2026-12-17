import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { TrackPoint } from '../types';
import { stripComments } from '../core/strip_comments';
import { routeLinePoints } from './route_line_points';

test('a route stores only position and elevation', () => {
	const recorded: Required<Pick<TrackPoint, 'lat' | 'lng' | 'ele' | 'ts' | 'bpm' | 'distM' | 'baroEle'>>[] = [
		{ lat: 1.5, lng: 2.5, ele: 10, ts: '2030-01-01T00:00:00Z', bpm: 140, distM: 0, baroEle: 11 },
		{ lat: 1.6, lng: 2.6, ele: 0, ts: '2030-01-01T00:01:00Z', bpm: 141, distM: 90, baroEle: 12 },
	];
	assert.deepEqual(routeLinePoints(recorded), [
		{ lat: 1.5, lng: 2.5, ele: 10 },
		{ lat: 1.6, lng: 2.6, ele: 0 },
	]);
});

test('a missing elevation leaves no key behind', () => {
	const line = routeLinePoints([
		{ lat: 1, lng: 2, ele: undefined },
		{ lat: 1, lng: 2, ele: null },
		{ lat: 1, lng: 2, ele: Number.NaN },
		{ lat: 1, lng: 2, ele: 'high' },
	]);
	assert.equal(line.length, 4);
	for (const p of line) assert.deepEqual(Object.keys(p), ['lat', 'lng']);
});

test('an entry that is not on the line is dropped, in order', () => {
	assert.deepEqual(
		routeLinePoints([
			null,
			'x',
			[1, 2],
			{ lat: 1 },
			{ lat: '1', lng: 2 },
			{ lat: Number.NaN, lng: 2 },
			{ lat: 3, lng: 4, offTrack: true },
			{ lat: 5, lng: 6 },
			{ lat: 7, lng: 8, offTrack: false },
		]),
		[
			{ lat: 5, lng: 6 },
			{ lat: 7, lng: 8 },
		],
	);
	assert.deepEqual(routeLinePoints([]), []);
});

test('every route insert in core/data.ts builds its waypoints with routeLinePoints', () => {
	const source = stripComments(readFileSync(resolve('src/lib/core/data.ts'), 'utf-8'));
	const inserts = [...source.matchAll(/\.from\('routes'\)\s*\.(?:insert|upsert)\(\{([\s\S]*?)\n\t\t\}\)/g)];
	assert.equal(inserts.length, 2, 'saveRunAsRoute and saveRoute are the two route inserts');
	for (const [, body] of inserts) assert.match(body, /waypoints: routeLinePoints\(/);
});
