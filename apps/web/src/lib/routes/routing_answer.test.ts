import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import {
	fetchRoutingAnswer,
	segmentFromAnswer,
	snappedLineFromAnswer,
	stitchSegments,
	straightSegment,
} from './routing_answer.ts';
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

const never = () => false;
const noWait = async () => {};
const plainText = { ok: true, json: () => Promise.reject(new SyntaxError('Unexpected token < in JSON')) };

test('a body that is not JSON is asked for again, then read as a refusal: it never rejects', async () => {
	let asked = 0;
	const answer = await fetchRoutingAnswer({ ask: async () => (asked++, plainText), cancelled: never, wait: noWait });
	assert.deepEqual(answer, { code: 'Error' });
	assert.equal(asked, 3);
	assert.deepEqual(segmentFromAnswer(B, C, answer), straightSegment(B, C));
});

test('one segment answered with plain text leaves its neighbours snapped', async () => {
	const answers = await Promise.all([
		fetchRoutingAnswer({ ask: async () => ({ ok: true, json: async () => ok(A, B) }), cancelled: never, wait: noWait }),
		fetchRoutingAnswer({ ask: async () => plainText, cancelled: never, wait: noWait }),
		fetchRoutingAnswer({ ask: async () => ({ ok: true, json: async () => ok(C, D) }), cancelled: never, wait: noWait }),
	]);
	const built = [segmentFromAnswer(A, B, answers[0]), segmentFromAnswer(B, C, answers[1]), segmentFromAnswer(C, D, answers[2])];
	assert.deepEqual(
		built.map((s) => s.ok),
		[true, false, true],
	);
});

test('a plain-text body followed by a good answer is the good answer', async () => {
	const bodies = [plainText, { ok: true, json: async () => ok(A, B) }];
	const answer = await fetchRoutingAnswer({ ask: async () => bodies.shift() ?? plainText, cancelled: never, wait: noWait });
	assert.equal(segmentFromAnswer(A, B, answer).ok, true);
});

test('a refused request and a thrown one are each retried with a growing wait, then read as a refusal', async () => {
	const waits: number[] = [];
	const wait = async (attempt: number) => void waits.push(attempt);
	assert.deepEqual(await fetchRoutingAnswer({ ask: async () => ({ ok: false, json: async () => ok(A, B) }), cancelled: never, wait }), { code: 'Error' });
	assert.deepEqual(waits, [0, 1]);
	let thrown = 0;
	const down = async () => { thrown++; throw new Error('timeout'); };
	assert.deepEqual(await fetchRoutingAnswer({ ask: down, cancelled: never, retries: 1, wait }), { code: 'Error' });
	assert.equal(thrown, 2);
	assert.deepEqual(waits, [0, 1, 0]);
});

test('a cancelled route asks nothing more and reads no answer', async () => {
	let asked = 0;
	const ask = async () => (asked++, { ok: true, json: async () => ok(A, B) });
	assert.deepEqual(await fetchRoutingAnswer({ ask, cancelled: () => true, wait: noWait }), { code: 'Error' });
	assert.equal(asked, 0);
	let cancelled = false;
	const cancelsMidway = async () => { cancelled = true; return { ok: true, json: async () => ok(A, B) }; };
	assert.deepEqual(await fetchRoutingAnswer({ ask: cancelsMidway, cancelled: () => cancelled, wait: noWait }), { code: 'Error' });
});

test('the route builder asks for each segment through the tested helper', () => {
	const source = readFileSync(new URL('../components/RouteBuilder.svelte', import.meta.url), 'utf8');
	const body = /function fetchSegment\([\s\S]*?\n\t\t\t\}/.exec(source)?.[0] ?? '';
	assert.match(body, /return fetchRoutingAnswer\(/);
	assert.doesNotMatch(body, /\.json\(\)/);
});
