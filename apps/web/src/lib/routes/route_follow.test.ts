// Twin of `packages/core_models/test/route_follow_test.dart`. The fixture is
// also replayed by the Wear OS and Apple Watch suites.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import {
	RouteFollower,
	RouteLine,
	positionAtDistance,
	type LinePoint,
	type RouteProgress,
} from './route_follow';
import {
	SQUARE,
	TIGHT_TURNS,
	buildCases,
	fixtureText,
	reversed,
	toPoint,
	walk,
	type Xy,
} from './route_follow_fixture';

const FIXTURE = new URL('../../../../../fixtures/route_follow_cases.json', import.meta.url);

const pt = (lat: number, lng: number): LinePoint => ({ lat, lng });
const lineOf = (xy: Xy[]) => RouteLine.of(xy.map(toPoint))!;
const near = (actual: number | null, expected: number, tol: number, what: string) =>
	assert.ok(
		actual !== null && Math.abs(actual - expected) <= tol,
		`${what}: ${actual}, not within ${tol} of ${expected}`,
	);

function follow(line: Xy[], fixes: Xy[]): RouteProgress[] {
	const follower = new RouteFollower(lineOf(line));
	return fixes.map((f) => follower.update(toPoint(f))!);
}

test('the committed fixture is what the model answers (pnpm gen:route-follow)', () => {
	assert.ok(readFileSync(FIXTURE, 'utf8') === fixtureText(), 'fixtures/route_follow_cases.json is stale');
});

for (const c of buildCases()) {
	test(`${c.key}: ${c.about}`, () => {
		for (const check of c.checks) {
			const at = `${c.key} after ${check.ranM} m`;
			const tol = check.tolM ?? 12;
			const [joined, alongM, remainingM, , direction, lap, complete, held] = c.answers[check.fix];
			if (check.joined !== undefined) assert.equal(joined === 1, check.joined, `${at}: joined`);
			if (check.alongM !== undefined) near(alongM, check.alongM, tol, `${at}: along`);
			if (check.remainingM !== undefined) near(remainingM, check.remainingM, tol, `${at}: to go`);
			if (check.direction) assert.equal(direction, { forward: 'f', reverse: 'r', unknown: '?' }[check.direction], `${at}: direction`);
			if (check.lap !== undefined) assert.equal(lap, check.lap, `${at}: lap`);
			if (check.complete !== undefined) assert.equal(complete === 1, check.complete, `${at}: complete`);
			if (check.held !== undefined) assert.equal(held === 1, check.held, `${at}: held`);
		}
	});
}

test('a line with nothing to follow is refused', () => {
	assert.equal(RouteLine.of([]), null);
	assert.equal(RouteLine.of([pt(0, 0)]), null);
	assert.equal(RouteLine.of([pt(0, 0), pt(0, 0)]), null);
	assert.equal(RouteLine.of([pt(0, 0), pt(NaN, 0.001)]), null);
});

test('a fix that is not a position changes nothing', () => {
	const follower = new RouteFollower(lineOf(SQUARE));
	const before = follower.update(toPoint([100, 0]));
	assert.equal(follower.update(pt(NaN, 0)), null);
	assert.equal(follower.update(pt(0, Infinity)), null);
	assert.equal(follower.progress, before);
});

test('two points at the same place do not break the line', () => {
	const line = lineOf([[0, 0], [0, 0], [200, 0]]);
	const at = line.nearest(toPoint([100, 10]));
	near(at.alongM, 100, 1, 'along');
	near(at.offM, 10, 0.5, 'off');
});

test('the nearest of two legs over the same ground is the earlier, whatever the jitter', () => {
	const northAndBack = RouteLine.of([pt(45, 0), pt(45.03125, 0), pt(45, 0)])!;
	for (const lng of [0, 1e-7, -1e-7]) {
		near(northAndBack.nearest(pt(45.015625, lng)).alongM, northAndBack.totalM / 4, 1, `lng ${lng}`);
	}
});

test('a line across the antimeridian is followed', () => {
	const line = RouteLine.of([pt(0, 179.98), pt(0, -179.96)])!;
	near(line.nearest(pt(0, -179.99)).alongM, line.totalM / 2, 1, 'along');
	near(line.nearest(pt(0, -179.99)).offM, 0, 0.5, 'off');
});

test('a first fix beside the middle of the route joins it there', () => {
	const [p] = follow([[0, 0], [2000, 0]], [[900, 20]]);
	assert.equal(p.joined, true);
	near(p.alongM, 900, 1, 'along');
	near(p.offRouteM, 20, 0.5, 'off route');
});

test('a first fix too far off says only how far the route is', () => {
	const [p] = follow([[0, 0], [2000, 0]], [[900, 100]]);
	assert.deepEqual({ ...p, offRouteM: Math.round(p.offRouteM) }, {
		joined: false,
		offRouteM: 100,
		alongM: null,
		remainingM: null,
		direction: 'unknown',
		lap: 1,
		complete: false,
		held: false,
	});
});

test('a point to point run from its far end counts down to its start', () => {
	const line: Xy[] = [[0, 0], [3000, 0]];
	const answers = follow(line, walk(reversed(line)).fixes);
	near(answers[0].remainingM, 3000, 1, 'to go at the far end');
	assert.equal(answers[10].direction, 'reverse');
	near(answers[100].remainingM, 2000, 1, 'to go after 1 km');
	assert.equal(answers.at(-1)!.complete, true);
});

test('standing still under poor GPS does not read as turning round', () => {
	const here = walk([[0, 0], [300, 0]], { stepM: 1, jitterM: 6, seed: 5 });
	const fixes = [
		...walk([[0, 0], [1000, 0]]).fixes,
		...here.fixes.map(([x, y], i): Xy => [1000 + x - here.ran[i], y]),
	];
	const answers = follow([[0, 0], [3000, 0]], fixes);
	for (const p of answers.slice(10)) assert.equal(p.direction, 'forward');
	near(answers.at(-1)!.alongM, 1000, 30, 'along');
});

test('a 400 m track is lapped', () => {
	const track: Xy[] = [];
	for (let i = 0; i <= 72; i++) {
		const a = (i / 72) * 2 * Math.PI;
		track.push([63.66 * Math.cos(a), 63.66 * Math.sin(a)]);
	}
	const four = [...track, ...track.slice(1), ...track.slice(1), ...track.slice(1)];
	const run = walk(four, { stepM: 4, jitterM: 3 });
	const answers = follow(track, run.fixes);
	run.ran.forEach((ranM, i) => {
		const into = ranM % 400;
		if (into < 60 || into > 370) return;
		assert.equal(answers[i].lap, 1 + Math.floor(ranM / 400), `lap at ${ranM} m`);
		near(answers[i].remainingM, 400 - into, 20, `to go at ${ranM} m`);
	});
});

test('replaying the track gives the state the run had', () => {
	const { fixes } = walk(reversed(TIGHT_TURNS), { jitterM: 3 });
	const line = lineOf(TIGHT_TURNS);
	const live = new RouteFollower(line);
	fixes.slice(0, 300).forEach((f) => live.update(toPoint(f)));
	const resumed = new RouteFollower(line);
	resumed.replay(fixes.slice(0, 300).map(toPoint));
	assert.deepEqual(resumed.progress, live.progress);
	assert.equal(resumed.progress!.direction, 'reverse');
});

test('a reset follower has forgotten the run', () => {
	const follower = new RouteFollower(lineOf(SQUARE));
	for (const f of walk([...SQUARE, ...SQUARE.slice(1, 3)]).fixes) follower.update(toPoint(f));
	assert.equal(follower.progress!.lap, 2);
	follower.reset();
	assert.equal(follower.progress, null);
	const p = follower.update(toPoint([0, 0]))!;
	assert.equal(p.lap, 1);
	near(p.remainingM, 5000, 1, 'to go');
});

test('positionAtDistance reads the lap and the leg from the distance run', () => {
	const loop = lineOf(SQUARE);
	near(positionAtDistance(loop, toPoint([0, 5]), 0), 0, 6, 'at the start');
	near(positionAtDistance(loop, toPoint([300, 0]), 5300), 300, 1, 'on the second lap');
	near(positionAtDistance(loop, toPoint([0, 100]), 5080), 4900, 1, 'nearly round, the recorded distance long');
	near(positionAtDistance(loop, toPoint([4, 0]), 4990), 5000, 0.1, 'at the finish');
	const back = lineOf([[0, 0], [1000, 0], [0, 0]]);
	near(positionAtDistance(back, toPoint([900, 0]), 900), 900, 1, 'on the way out');
	near(positionAtDistance(back, toPoint([900, 0]), 1100), 1100, 1, 'on the way home');
	assert.equal(positionAtDistance(back, toPoint([500, 200]), 500), null);
	assert.equal(positionAtDistance(back, pt(NaN, 0), 500), null);
});

test('a fix on a 5000-segment route costs well under a millisecond', () => {
	const long: Xy[] = Array.from({ length: 5001 }, (_, i) => [i * 4, 30 * Math.sin(i / 9)]);
	const follower = new RouteFollower(lineOf(long));
	const fixes = walk(long, { stepM: 5, jitterM: 3 }).fixes.map(toPoint);
	const start = performance.now();
	fixes.forEach((f) => follower.update(f));
	assert.ok((performance.now() - start) / fixes.length < 1);
	near(follower.progress!.alongM, follower.line.totalM, 10, 'along');
});
