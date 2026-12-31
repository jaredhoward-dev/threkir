import assert from 'node:assert/strict';
import { test } from 'node:test';

import { segmentFromAnswer, snappedLineFromAnswer, stitchSegments, straightSegment } from './routing_answer.ts';
import { identifyFailedWaypoints } from './routing_quality.ts';

const A = { lat: 37.5, lng: -77.5 };
const B = { lat: 37.51, lng: -77.5 };
const C = { lat: 37.52, lng: -77.49 };
const D = { lat: 37.53, lng: -77.48 };

function ok(from: typeof A, to: typeof A, distance: unknown = 1234) {
	const mid: [number, number] = [(from.lng + to.lng) / 2 + 0.001, (from.lat + to.lat) / 2];
	return {
		code: 'Ok',
		routes: [{ geometry: { coordinates: [[from.lng, from.lat], mid, [to.lng, to.lat]] }, distance }],
	};
}

test('a usable answer is its snapped line and the length the engine gave', () => {
	const line = snappedLineFromAnswer(ok(A, B));
	assert.equal(line?.polyline.length, 3);
	assert.equal(line?.distanceM, 1234);
});

test('an answer that is not a usable route reads as none', () => {
	const malformed: unknown[] = [
		null,
		undefined,
		'<html>Bad gateway</html>',
		42,
		[],
		{},
		{ code: 'Error' },
		{ code: 'NoSegment', routes: [] },
		{ code: 'Ok' },
		{ code: 'Ok', routes: [] },
		{ code: 'Ok', routes: [null] },
		{ code: 'Ok', routes: [{}] },
		{ code: 'Ok', routes: [{ geometry: null }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: 'x' } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5]] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5], [null, 37.6]] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5], ['-77.5', '37.6']] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5], [Number.NaN, 37.6]] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5], [-77.5, 137.6]] } }] },
		{ code: 'Ok', routes: [{ geometry: { coordinates: [[-77.5, 37.5], [-77.5]] } }] },
	];
	for (const answer of malformed) {
		assert.equal(snappedLineFromAnswer(answer), null, JSON.stringify(answer) ?? String(answer));
	}
});

test('a missing or impossible length is measured off the line, never zero', () => {
	for (const distance of [undefined, null, 'far', Number.NaN, -5, Number.POSITIVE_INFINITY]) {
		const line = snappedLineFromAnswer(ok(A, B, distance));
		assert.ok(line);
		assert.ok(line.distanceM > 1000 && line.distanceM < 1500, `${String(distance)} read as ${line.distanceM}`);
	}
});

test('a malformed answer for one segment is a straight line for that segment only', () => {
	const built = [
		segmentFromAnswer(A, B, ok(A, B)),
		segmentFromAnswer(B, C, { code: 'Ok', routes: [{ geometry: {} }] }),
		segmentFromAnswer(C, D, ok(C, D)),
	];
	assert.deepEqual(
		built.map((s) => s.ok),
		[true, false, true],
	);
	assert.deepEqual(built[1], straightSegment(B, C));
	assert.deepEqual(built[1].polyline, [
		[B.lng, B.lat],
		[C.lng, C.lat],
	]);

	const line = stitchSegments(built);
	// Three points, then one more for the straight line, then two more.
	assert.equal(line.length, 6);
	assert.deepEqual(line[0], [A.lng, A.lat]);
	assert.deepEqual(line[2], [B.lng, B.lat]);
	assert.deepEqual(line[3], [C.lng, C.lat]);
	assert.deepEqual(line[5], [D.lng, D.lat]);
	// Both neighbours snapped, so no waypoint is blamed: the notice counts
	// the segment instead.
	assert.deepEqual(identifyFailedWaypoints(built), []);
});

test('a failed answer for the newest point keeps every earlier segment', () => {
	const built = [segmentFromAnswer(A, B, ok(A, B)), segmentFromAnswer(B, C, ok(B, C)), segmentFromAnswer(C, D, null)];
	const line = stitchSegments(built);
	assert.equal(line.length, 6);
	assert.deepEqual(line[line.length - 1], [D.lng, D.lat]);
	assert.deepEqual(line[line.length - 2], [C.lng, C.lat]);
	assert.equal(built.filter((s) => s.ok).length, 2);
});

test('every answer failing still leaves the whole route as straight lines', () => {
	const built = [segmentFromAnswer(A, B, { code: 'Error' }), segmentFromAnswer(B, C, undefined)];
	assert.deepEqual(stitchSegments(built), [
		[A.lng, A.lat],
		[B.lng, B.lat],
		[C.lng, C.lat],
	]);
});

test('stitching nothing is an empty line', () => {
	assert.deepEqual(stitchSegments([]), []);
});
