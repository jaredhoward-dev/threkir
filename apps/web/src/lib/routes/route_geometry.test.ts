// Unit tests for the route-geometry helpers. Run with `node --test`
// via tsx, matching the rest of the apps/web suite:
//   npx tsx --test src/lib/routes/route_geometry.test.ts
//
// Mirror of `apps/mobile_android/test/route_geometry_test.dart` —
// keep this file in lockstep with the Dart twin.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	interpolateAlongRoute,
	polylineLengthMetres,
	markerPointAtDistance,
	type RouteWaypoint,
} from './route_geometry';
import { RouteLine } from './route_follow';

const wp = (lat: number, lng: number, elev?: number): RouteWaypoint => ({
	lat,
	lng,
	elevation_m: elev,
});

test('interpolateAlongRoute — null on empty waypoints', () => {
	assert.equal(interpolateAlongRoute([], 0.5), null);
});

test('interpolateAlongRoute — null on single waypoint', () => {
	assert.equal(interpolateAlongRoute([wp(0, 0)], 0.5), null);
});

test('interpolateAlongRoute — all-coincident waypoints snap to start', () => {
	const out = interpolateAlongRoute(
		[wp(1, 1), wp(1, 1), wp(1, 1)],
		0.5,
	);
	assert.ok(out);
	assert.equal(out!.lat, 1);
	assert.equal(out!.lng, 1);
});

test('interpolateAlongRoute — fraction below 0 clamps to start', () => {
	const out = interpolateAlongRoute([wp(0, 0), wp(0, 0.001)], -1.0);
	assert.ok(out);
	assert.ok(Math.abs(out!.lng - 0) < 1e-9);
});

test('interpolateAlongRoute — fraction above 1 clamps to end', () => {
	const out = interpolateAlongRoute([wp(0, 0), wp(0, 0.001)], 2.0);
	assert.ok(out);
	assert.ok(Math.abs(out!.lng - 0.001) < 1e-9);
});

test('interpolateAlongRoute — fraction = 0 returns start exactly', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.005), wp(0, 0.010)],
		0.0,
	);
	assert.equal(out!.lat, 0);
	assert.ok(Math.abs(out!.lng - 0) < 1e-9);
});

test('interpolateAlongRoute — fraction = 1 returns end exactly', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.005), wp(0, 0.010)],
		1.0,
	);
	assert.equal(out!.lat, 0);
	assert.ok(Math.abs(out!.lng - 0.010) < 1e-9);
});

test('interpolateAlongRoute — fraction = 0.5 on even-spaced lands at midpoint', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.005), wp(0, 0.010)],
		0.5,
	);
	assert.ok(Math.abs(out!.lng - 0.005) < 1e-6);
});

test('interpolateAlongRoute — distance-weighted (long segment dominates)', () => {
	// Short (1 unit) + long (9 units). Fraction 0.5 of total
	// distance (5 units) lands INSIDE the long segment — not at
	// the corner. Catches a regression to naive index-weighted.
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.001), wp(0, 0.010)],
		0.5,
	);
	assert.ok(Math.abs(out!.lng - 0.005) < 1e-6);
});

test('interpolateAlongRoute — 4-equal-leg at 0.25 lands at first corner', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.001), wp(0, 0.002), wp(0, 0.003), wp(0, 0.004)],
		0.25,
	);
	assert.ok(Math.abs(out!.lng - 0.001) < 1e-6);
});

test('interpolateAlongRoute — out-and-back uses path distance, not chord', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.001), wp(0, 0)],
		0.5,
	);
	// At the turn-around, NOT at the chord midpoint.
	assert.ok(Math.abs(out!.lng - 0.001) < 1e-6);
});

test('interpolateAlongRoute — elevation lerps linearly', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0, 100), wp(0, 0.001, 200)],
		0.5,
	);
	assert.ok(Math.abs((out!.elevation_m ?? 0) - 150) < 0.01);
});

test('interpolateAlongRoute — lerp tolerates one-sided null', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0.001, 50)],
		0.5,
	);
	assert.equal(out!.elevation_m, 50);
});

test('interpolateAlongRoute — returns null elevation when both sides null', () => {
	const out = interpolateAlongRoute([wp(0, 0), wp(0, 0.001)], 0.5);
	assert.equal(out!.elevation_m, null);
});

test('interpolateAlongRoute — non-finite fraction returns null (no NaN lat/lng)', () => {
	const line = [wp(0, 0), wp(0, 0.010)];
	assert.equal(interpolateAlongRoute(line, NaN), null);
	assert.equal(interpolateAlongRoute(line, Infinity), null);
	assert.equal(interpolateAlongRoute(line, -Infinity), null);
});

test('polylineLengthMetres — empty / single → 0', () => {
	assert.equal(polylineLengthMetres([]), 0);
	assert.equal(polylineLengthMetres([wp(0, 0)]), 0);
});

test('polylineLengthMetres — 100 m segment at equator ≈ 100 m', () => {
	const metresPerDegLngAtEquator = 111320.0;
	const out = polylineLengthMetres([
		wp(0, 0),
		wp(0, 100 / metresPerDegLngAtEquator),
	]);
	assert.ok(Math.abs(out - 100) < 1);
});

test('polylineLengthMetres — multi-segment lengths sum', () => {
	const metresPerDegLngAtEquator = 111320.0;
	const step = 100 / metresPerDegLngAtEquator;
	const out = polylineLengthMetres([wp(0, 0), wp(0, step), wp(0, 2 * step)]);
	assert.ok(Math.abs(out - 200) < 1);
});

test('interpolateAlongRoute — southern-hemisphere is symmetric', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(-0.005, 0), wp(-0.010, 0)],
		0.5,
	);
	assert.ok(Math.abs(out!.lat - -0.005) < 1e-6);
	assert.equal(out!.lng, 0);
});

test('interpolateAlongRoute — negative longitude (Americas) is safe', () => {
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, -0.005), wp(0, -0.010)],
		0.5,
	);
	assert.ok(Math.abs(out!.lng - -0.005) < 1e-6);
});

test('interpolateAlongRoute — 2-waypoint polyline at fraction=0.5 → midpoint', () => {
	// Minimum valid input — pin the smallest case the scrubber must
	// support.
	const out = interpolateAlongRoute([wp(0, 0), wp(0, 0.010)], 0.5);
	assert.ok(Math.abs(out!.lng - 0.005) < 1e-6);
});

test('interpolateAlongRoute — skips zero-length segments (no poison from duplicate waypoints)', () => {
	// Defence-in-depth: the route builder\'s 5-m dedupe should
	// guarantee no exact duplicates, but if they leak through the
	// helper must skip and land in the next real segment.
	const out = interpolateAlongRoute(
		[wp(0, 0), wp(0, 0), wp(0, 0.010)],
		0.5,
	);
	assert.ok(Math.abs(out!.lng - 0.005) < 1e-6);
});

test('interpolateAlongRoute — 200-point polyline runs under 50 ms (O(n) guard)', () => {
	const wps: RouteWaypoint[] = [];
	for (let i = 0; i <= 200; i++) wps.push(wp(0, i * 0.0001));
	const start = performance.now();
	const out = interpolateAlongRoute(wps, 0.5);
	const elapsed = performance.now() - start;
	assert.ok(out !== null);
	assert.ok(
		elapsed < 50,
		`Expected <50ms, got ${elapsed.toFixed(1)}ms — quadratic regression?`,
	);
});

const metresPerDegLng = 111320.0;
const alongOf = (point: { lat: number; lng: number }, wps: RouteWaypoint[]) =>
	RouteLine.of(wps)?.nearest(point).alongM ?? null;
const distWp = (lng: number): RouteWaypoint => wp(0, lng / metresPerDegLng);











// ── markerPointAtDistance — the "place a marker at mile 5" input path ──

test('markerPointAtDistance — null on < 2 waypoints', () => {
	assert.equal(markerPointAtDistance([], 100), null);
	assert.equal(markerPointAtDistance([distWp(0)], 100), null);
});

test('markerPointAtDistance — null on a zero-length (all-coincident) line', () => {
	assert.equal(markerPointAtDistance([wp(1, 1), wp(1, 1)], 100), null);
});

test('markerPointAtDistance — null on a non-finite distance', () => {
	const wps = [distWp(0), distWp(200)];
	assert.equal(markerPointAtDistance(wps, NaN), null);
	assert.equal(markerPointAtDistance(wps, Infinity), null);
});

test('markerPointAtDistance — distance 0 returns the start', () => {
	const wps = [distWp(0), distWp(100), distWp(200)];
	const out = markerPointAtDistance(wps, 0);
	assert.ok(out);
	assert.ok(Math.abs(out!.lng - 0) < 1e-9);
});

test('markerPointAtDistance — a mid-route distance lands at that along-distance', () => {
	// Three 100-m legs on the equator → 300 m total. 150 m is the
	// midpoint of the second leg.
	const wps = [distWp(0), distWp(100), distWp(200), distWp(300)];
	const out = markerPointAtDistance(wps, 150);
	assert.ok(out);
	// Round-trip through the inverse: the point should sit ~150 m along.
	const back = alongOf(out!, wps);
	assert.ok(back !== null);
	assert.ok(Math.abs(back! - 150) < 1, `got ${back}`);
});

test('markerPointAtDistance — a distance past the end clamps to the finish', () => {
	const wps = [distWp(0), distWp(100), distWp(200)];
	const total = polylineLengthMetres(wps);
	const out = markerPointAtDistance(wps, total + 10_000);
	assert.ok(out);
	// Same point as the true end waypoint.
	assert.ok(Math.abs(out!.lng - wps[wps.length - 1].lng) < 1e-9);
	// And its along-distance is the full length, not beyond it.
	const back = alongOf(out!, wps);
	assert.ok(back !== null);
	assert.ok(Math.abs(back! - total) < 1, `got ${back} (total ${total})`);
});

test('markerPointAtDistance — a negative distance clamps to the start', () => {
	const wps = [distWp(0), distWp(100), distWp(200)];
	const out = markerPointAtDistance(wps, -500);
	assert.ok(out);
	assert.ok(Math.abs(out!.lng - 0) < 1e-9);
});

test('interpolateAlongRoute — a leg across the antimeridian stays on the leg', () => {
	const wps = [wp(0, 179.99), wp(0, -179.97)];
	const out = interpolateAlongRoute(wps, 0.5);
	assert.ok(out);
	// The midpoint of a 0.04° leg anchored at 179.99 is 180.01, which wraps
	// to -179.99 — not 0.01, half a world away.
	assert.ok(Math.abs(out!.lng - -179.99) < 1e-9, `got ${out!.lng}`);
	assert.equal(out!.lat, 0);
});

test('polylineLengthMetres — a course across the antimeridian spans 0.06°, not 359.94°', () => {
	const wps = [wp(0, 179.98), wp(0, -179.96)];
	assert.ok(Math.abs(polylineLengthMetres(wps) - 6671.7) < 1);
});
