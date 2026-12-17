import { test } from 'node:test';
import assert from 'node:assert/strict';

import { COURSE_GATE_BOX_DEPTH_M } from '../races/course_gates';
import { GLOBAL_SEGMENT_BOX_SLACK_M } from '../segments/segments';
import { SQUARE, toPoint, walk, type Xy } from './route_follow_fixture';
import { ROUTE_SLICE_END_REACH_M, routeSliceEfforts, type TimedFix } from './route_slice_efforts';

const T0 = Date.parse('2026-12-16T06:00:00Z');
const square = SQUARE.map(toPoint);

/** A run along `path` at `mps`, one fix every `stepM`, optionally with pauses `[afterM, seconds]`. */
function timed(path: Xy[], opts: { mps?: number; stepM?: number; pauses?: [number, number][] } = {}): TimedFix[] {
	const { mps = 2.5, stepM = 10, pauses = [] } = opts;
	const run = walk(path, { stepM });
	return run.fixes.map((f, i) => {
		const waited = pauses.filter(([afterM]) => run.ran[i] > afterM).reduce((s, [, sec]) => s + sec, 0);
		return { ...toPoint(f), ts: new Date(T0 + (run.ran[i] / mps + waited) * 1000).toISOString() };
	});
}

const near = (actual: number | undefined, expected: number, tol: number) =>
	assert.ok(actual !== undefined && Math.abs(actual - expected) <= tol, `${actual}, not within ${tol} of ${expected}`);

test('the reach at either end of a recording is the catalogue matcher\'s', () => {
	assert.equal(ROUTE_SLICE_END_REACH_M, COURSE_GATE_BOX_DEPTH_M + GLOBAL_SEGMENT_BOX_SLACK_M);
});

test('a slice is timed between the moments the run passes its ends on the line', () => {
	const [first, middle, last] = routeSliceEfforts(square, timed(SQUARE), [
		{ startM: 0, endM: 1000 },
		{ startM: 2000, endM: 3000 },
		{ startM: 4000, endM: 5000 },
	]);
	near(first?.timeSeconds, 400, 5);
	near(middle?.timeSeconds, 400, 5);
	near(last?.timeSeconds, 400, 5);
	near(Date.parse(middle!.startedAt), T0 + 800_000, 5000);
});

test('a late start earns no time for the stretch before it, and the right time after', () => {
	const run = timed([[1250, 100], [1250, 1250], [0, 1250], [0, 0]]);
	const [missed, partly, ran] = routeSliceEfforts(square, run, [
		{ startM: 0, endM: 1000 },
		{ startM: 1000, endM: 2000 },
		{ startM: 2500, endM: 3500 },
	]);
	assert.equal(missed, null);
	assert.equal(partly, null);
	near(ran?.timeSeconds, 400, 5);
	near(Date.parse(ran!.startedAt), T0 + (1150 / 2.5) * 1000, 5000);
});

test('a detour off the line earns no time for the slice it left', () => {
	const run = timed([[0, 0], [400, 0], [400, -150], [900, -150], [900, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 0]]);
	const [left, after] = routeSliceEfforts(square, run, [
		{ startM: 200, endM: 1100 },
		{ startM: 1300, endM: 2300 },
	]);
	assert.equal(left, null);
	near(after?.timeSeconds, 400, 5);
});

test('a run that stops short earns no time for a slice it did not finish', () => {
	const [done, unfinished] = routeSliceEfforts(square, timed([[0, 0], [1250, 0], [1250, 250]]), [
		{ startM: 100, endM: 1100 },
		{ startM: 1000, endM: 2000 },
	]);
	near(done?.timeSeconds, 400, 5);
	assert.equal(unfinished, null);
});

test('a pause inside a slice is part of its time', () => {
	const [effort] = routeSliceEfforts(square, timed(SQUARE, { pauses: [[500, 60]] }), [{ startM: 0, endM: 1000 }]);
	near(effort?.timeSeconds, 460, 5);
});

test('the fastest lap is the effort', () => {
	const lap1 = timed(SQUARE, { mps: 2 });
	const lap2 = timed(SQUARE.slice(), { mps: 4 }).map((f) => ({
		...f,
		ts: new Date(Date.parse(f.ts!) + 2500_000).toISOString(),
	}));
	const [effort] = routeSliceEfforts(square, [...lap1, ...lap2.slice(1)], [{ startM: 1000, endM: 2000 }]);
	near(effort?.timeSeconds, 250, 5);
});

test('a slice at the start or the end of a loop is timed across the lap line, not from the next fix', () => {
	const lap1 = timed(SQUARE, { mps: 2, stepM: 9 });
	const lap2 = timed(SQUARE, { mps: 4, stepM: 9 }).map((f) => ({
		...f,
		ts: new Date(Date.parse(f.ts!) + 2500_000).toISOString(),
	}));
	const [first, last, whole] = routeSliceEfforts(square, [...lap1, ...lap2], [
		{ startM: 0, endM: 1000 },
		{ startM: 4000, endM: 5000 },
		{ startM: 0, endM: 5000 },
	]);
	near(first?.timeSeconds, 250, 1.5);
	near(last?.timeSeconds, 250, 1.5);
	near(whole?.timeSeconds, 1250, 1.5);
});

test('a route run backwards times no slice', () => {
	const [effort] = routeSliceEfforts(square, timed([...SQUARE].reverse()), [{ startM: 1000, endM: 2000 }]);
	assert.equal(effort, null);
});

test('a recording that starts or ends within reach of a slice end still times it', () => {
	const [fromStart] = routeSliceEfforts(square, timed([[12, 0], [1250, 0], [1250, 500]]), [{ startM: 0, endM: 1000 }]);
	near(fromStart?.timeSeconds, 395, 5);
	const [toEnd] = routeSliceEfforts(square, timed([[0, 0], [990, 0]]), [{ startM: 0, endM: 1000 }]);
	near(toEnd?.timeSeconds, 396, 5);
	const [tooLate] = routeSliceEfforts(square, timed([[40, 0], [1250, 0], [1250, 500]]), [{ startM: 0, endM: 1000 }]);
	assert.equal(tooLate, null);
});

test('a slice that starts before the line does is not timed, however near', () => {
	const run = timed(SQUARE);
	assert.deepEqual(routeSliceEfforts(square, run, [{ startM: -10, endM: 1000 }]), [null]);
	assert.notEqual(routeSliceEfforts(square, run, [{ startM: 0, endM: 1000 }])[0], null);
});

test('no timestamps, a slice with no length, or a track too coarse for it is no effort', () => {
	const bare = timed(SQUARE).map(({ lat, lng }) => ({ lat, lng }));
	assert.deepEqual(routeSliceEfforts(square, bare, [{ startM: 0, endM: 1000 }]), [null]);
	assert.deepEqual(routeSliceEfforts(square, timed(SQUARE), [{ startM: 500, endM: 500 }]), [null]);
	assert.deepEqual(routeSliceEfforts(square, timed(SQUARE, { stepM: 50 }), [{ startM: 0, endM: 200 }]), [null]);
	assert.deepEqual(routeSliceEfforts([], timed(SQUARE), [{ startM: 0, endM: 1000 }]), [null]);
	assert.deepEqual(routeSliceEfforts(square, timed(SQUARE), []), []);
});
