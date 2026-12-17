// Twin of `packages/core_models/test/route_coverage_test.dart`.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { GLOBAL_SEGMENT_LENGTH_TOLERANCE } from '../segments/segments';
import {
	ROUTE_ATTEMPT_MIN_COVERAGE,
	ROUTE_COVERAGE_VERSION,
	ROUTE_LINK_MAX_LENGTH_RATIO,
	coversRoute,
	routeCoverage,
	routesTheRunFits,
} from './route_coverage';
import { buildCases, buildLinkCases, fixtureText } from './route_coverage_fixture';
import { SQUARE, toPoint, walk } from './route_follow_fixture';

const FIXTURE = new URL('../../../../../fixtures/route_coverage_cases.json', import.meta.url);
const square = SQUARE.map(toPoint);

test('the committed fixture is what the measure answers (pnpm gen:route-coverage)', () => {
	assert.ok(readFileSync(FIXTURE, 'utf8') === fixtureText(), 'fixtures/route_coverage_cases.json is stale');
});

for (const c of buildCases()) {
	test(`${c.key}: ${c.about}`, () => {
		const [, , fraction, reversed, endsReached] = c.answer;
		assert.ok(fraction >= c.min && fraction <= c.max, `${c.key}: ${fraction} outside ${c.min}..${c.max}`);
		assert.equal(reversed === 1, c.reversed, `${c.key}: reversed`);
		assert.equal(c.covers, c.attempt, `${c.key}: attempt`);
		assert.equal(c.covers, endsReached === 1 && fraction >= ROUTE_ATTEMPT_MIN_COVERAGE, `${c.key}: the rule`);
	});
}

for (const c of buildLinkCases()) {
	test(`link ${c.key}: ${c.about}`, () => {
		const expected: Record<string, number[]> = {
			one_fits: [1],
			two_fit: [1, 0],
			none_fits: [],
			contains_the_route: [],
		};
		assert.deepEqual(c.fits, expected[c.key]);
	});
}

test('the thresholds are the ones the catalogue matcher and the suggestion already used', () => {
	assert.equal(ROUTE_ATTEMPT_MIN_COVERAGE, 1 - GLOBAL_SEGMENT_LENGTH_TOLERANCE);
	assert.equal(ROUTE_LINK_MAX_LENGTH_RATIO, 0.2);
	assert.equal(ROUTE_COVERAGE_VERSION, 1);
});

test('nothing to judge is null, and null is no attempt', () => {
	const run = walk(SQUARE).fixes.map(toPoint);
	assert.equal(routeCoverage([], run), null);
	assert.equal(routeCoverage([square[0]], run), null);
	assert.equal(routeCoverage(square, []), null);
	assert.equal(routeCoverage(square, [run[0]]), null);
	assert.equal(coversRoute(null), false);
});

test('the fraction is covered metres over route metres, never above one', () => {
	const c = routeCoverage(square, walk([...SQUARE, ...SQUARE.slice(1)]).fixes.map(toPoint))!;
	assert.equal(c.fraction, c.coveredM / c.routeM);
	assert.ok(c.coveredM <= c.routeM);
	assert.ok(Math.abs(c.routeM - 5000) < 1);
});

test('a run is read on its line: the smoothed position, without off-track fixes', () => {
	const fixes = walk(SQUARE).fixes.map(toPoint);
	const far = toPoint([600, 5000]);
	const raw = fixes.map((p) => ({ lat: far.lat, lng: far.lng, smoothedLat: p.lat, smoothedLng: p.lng }));
	assert.ok(coversRoute(routeCoverage(square, raw)));
	const withStrays = fixes.flatMap((p, i) => (i % 5 === 0 ? [p, { ...far, offTrack: true }] : [p]));
	assert.ok(coversRoute(routeCoverage(square, withStrays)));
	const unreadable = [null, ...fixes, { lat: NaN, lng: 0 }] as unknown as typeof fixes;
	assert.ok(coversRoute(routeCoverage(square, unreadable)));
});

test('a lap that crosses the place a loop starts and ends is covered across it', () => {
	const lapFromHalfWay = walk([[1250, 1250], [0, 1250], [0, 0], [1250, 0], [1250, 1250]]).fixes.map(toPoint);
	const c = routeCoverage(square, lapFromHalfWay)!;
	assert.ok(c.endsReached);
	assert.ok(c.coveredM > 4990, `${c.coveredM}`);
});

test('a run with no length fits no route', () => {
	const run = walk(SQUARE).fixes.map(toPoint);
	assert.deepEqual(routesTheRunFits([{ waypoints: square }], run, 0), []);
	assert.deepEqual(routesTheRunFits([{ waypoints: square }], run, NaN), []);
	assert.equal(routesTheRunFits([{ waypoints: square }], run, 5000).length, 1);
});

test('a long run is read every nth fix and still covers its route', () => {
	const dense = walk(SQUARE, { stepM: 1 }).fixes.map(toPoint);
	const line = walk(SQUARE, { stepM: 2 }).fixes.map(toPoint);
	const c = routeCoverage(line, dense)!;
	assert.ok(c.fraction > 0.97, `${c.fraction}`);
});
