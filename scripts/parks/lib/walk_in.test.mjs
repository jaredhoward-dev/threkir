// Unit tests for the walk from the trailhead to a lap race's start line (issue #1584).
// Run: node --test scripts/parks/lib/walk_in.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { haversineM, pathLengthM } from './course_geometry.mjs';
import { WALK_IN_CAR_PARK_MAX_M, WALK_IN_MIN_M, walkIn, walkInFeature, walkInRefusal } from './walk_in.mjs';

// A lead-in east along the equator then north: 0.001 degrees is about 111.2 m.
const leadIn = [
	{ lat: 0, lng: 0, ele: 10 },
	{ lat: 0, lng: 0.001, ele: 11 },
	{ lat: 0, lng: 0.002, ele: 12 },
	{ lat: 0.002, lng: 0.002, ele: 14 },
];
const startAt = (/** @type {number} */ m) => ({ lat: Number(((m - 222.39) / 111195).toFixed(6)), lng: 0.002 });
const lot = (/** @type {string} */ id, /** @type {number} */ lat, /** @type {number} */ lng, tags = {}) => ({
	id,
	lat,
	lng,
	m: 0,
	tags: { amenity: 'parking', ...tags },
	inside: [],
});

test('the walk runs from the trailhead along the lead-in and ends exactly on the start line', () => {
	const start = startAt(300);
	const walk = walkIn({ leadIn, startLineM: 300, start });
	assert.ok(walk);
	assert.deepEqual(walk.line, [[0, 0], [0.002, 0], [start.lng, start.lat]], 'the straight stretch simplifies to its ends, and no elevation is kept');
	assert.equal(walk.distance_m, 300);
	assert.ok(Math.abs(pathLengthM(walk.line.map(([lng, lat]) => ({ lat, lng }))) - 300) < 1);
	assert.equal(walk.car_park, null);
	assert.equal(walkInRefusal(walk, start), null);
});

test('a start line at the trailhead has no walk', () => {
	assert.equal(walkIn({ leadIn, startLineM: WALK_IN_MIN_M - 0.1, start: { lat: 0, lng: 0.00018 } }), null);
	assert.ok(walkIn({ leadIn, startLineM: WALK_IN_MIN_M, start: { lat: 0, lng: 0.00018 } }));
	assert.equal(walkIn({ leadIn, startLineM: 0, start: leadIn[0] }), null);
});

test('a start line past the lead-in, or a walk that ends away from the course, fails the build', () => {
	assert.throws(() => walkIn({ leadIn, startLineM: 460, start: leadIn[3] }), /460 m along a lead-in of 445 m/);
	assert.ok(walkIn({ leadIn, startLineM: 445, start: leadIn[3] }));
	assert.throws(() => walkIn({ leadIn, startLineM: 300, start: leadIn[3] }), /ends 145 m from the course's first point/);
});

test('the car park is the nearest public one at the trailhead, and none when every lot is too far or not public', () => {
	const start = startAt(300);
	const near = lot('way/1', 0.0005, -0.0005);
	const nearer = lot('way/2', 0.0002, 0);
	const staff = lot('way/3', 0.0001, 0, { access: 'private' });
	const far = lot('way/4', 0.002, -0.002);
	assert.ok(haversineM(leadIn[0], far) > WALK_IN_CAR_PARK_MAX_M);
	const walk = walkIn({ leadIn, startLineM: 300, start, ends: [{ parking: [near, staff, far] }, { parking: [near, nearer] }] });
	assert.deepEqual(walk?.car_park, { lat: 0.0002, lng: 0 });
	assert.equal(walkIn({ leadIn, startLineM: 300, start, ends: [{ parking: [staff, far] }] })?.car_park, null);
	assert.equal(walkInRefusal(walk, start), null);
});

test('the GeoJSON feature is a walk_in line that names its car park only when it has one', () => {
	const start = startAt(300);
	const bare = walkInFeature(/** @type {import('./walk_in.mjs').WalkIn} */ (walkIn({ leadIn, startLineM: 300, start })));
	assert.deepEqual(bare.properties, { kind: 'walk_in', distance_m: 300 });
	assert.equal(bare.geometry.type, 'LineString');
	const withLot = walkInFeature({ line: bare.geometry.coordinates, distance_m: 300, car_park: { lat: 0.0002, lng: 0 } });
	assert.deepEqual(withLot.properties.car_park, { lat: 0.0002, lng: 0 });
});

test('a walk the load must not write is refused with its reason', () => {
	const start = startAt(300);
	const walk = /** @type {import('./walk_in.mjs').WalkIn} */ (walkIn({ leadIn, startLineM: 300, start }));
	assert.match(String(walkInRefusal(null, start)), /not an object/);
	assert.match(String(walkInRefusal({ ...walk, line: [walk.line[0]] }, start)), /2-500 points/);
	assert.match(String(walkInRefusal({ ...walk, line: [[0, 91], ...walk.line.slice(1)] }, start)), /not a \[lng, lat\] in range/);
	assert.match(String(walkInRefusal({ ...walk, distance_m: 19 }, start)), /whole number from 20 to 3000/);
	assert.match(String(walkInRefusal({ ...walk, distance_m: 300.5 }, start)), /whole number/);
	assert.match(String(walkInRefusal(walk, leadIn[0])), /ends 235\.5 m from the start line/);
	assert.match(String(walkInRefusal({ ...walk, distance_m: 400 }, start)), /measures 300 m against a stated 400 m/);
	assert.match(String(walkInRefusal({ ...walk, car_park: { lat: 0.002, lng: -0.002 } }, start)), /car_park is 315 m from where the walk begins/);
	assert.match(String(walkInRefusal({ ...walk, car_park: { lat: 0, lng: 0, name: 'x' } }, start)), /car_park is not a lat and lng/);
});
