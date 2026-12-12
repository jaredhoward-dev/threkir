import { test } from 'node:test';
import assert from 'node:assert/strict';
import { boundsWithWalk, courseDirections, parseWalkIn, WALK_DIRECTIONS_LABEL } from './walk_in';

const stored = {
	line: [
		[-77.2844, 37.5892],
		[-77.285, 37.5893],
		[-77.2856, 37.5892],
	],
	distance_m: 270,
	car_park: { lat: 37.5895, lng: -77.2841 },
};

test('parseWalkIn reads the line, the distance and the car park, and sends directions to the car park', () => {
	assert.deepEqual(parseWalkIn(stored), {
		line: stored.line,
		distanceM: 270,
		carPark: { lat: 37.5895, lng: -77.2841 },
		arriveAt: { lat: 37.5895, lng: -77.2841 },
	});
});

test('parseWalkIn sends directions to where the walk begins when no car park is known', () => {
	for (const car_park of [null, undefined]) {
		const walk = parseWalkIn({ ...stored, car_park });
		assert.equal(walk?.carPark, null);
		assert.deepEqual(walk?.arriveAt, { lat: 37.5892, lng: -77.2844 });
	}
});

test('parseWalkIn is null for a course without a walk', () => {
	assert.equal(parseWalkIn(null), null);
	assert.equal(parseWalkIn(undefined), null);
});

test('parseWalkIn is null for anything that is not a walk, so the page shows the course as before', () => {
	const bad: unknown[] = [
		'270 m',
		[stored],
		{ ...stored, line: [stored.line[0]] },
		{ ...stored, line: [[-77.2844, 91], stored.line[1]] },
		{ ...stored, line: [[-77.2844, 37.5892, 12], stored.line[1]] },
		{ ...stored, line: 'x' },
		{ ...stored, distance_m: 0 },
		{ ...stored, distance_m: '270' },
		{ ...stored, car_park: { lat: 37.5895 } },
		{ ...stored, car_park: { lat: 37.5895, lng: 181 } },
		{ ...stored, car_park: 'lot' },
	];
	for (const raw of bad) assert.equal(parseWalkIn(raw), null, JSON.stringify(raw));
});

test('courseDirections ends at the car park, else where the trail begins, else the start, and names which', () => {
	const start = { lat: 37.5892, lng: -77.2856 };
	assert.deepEqual(courseDirections(start, null), { to: start, end: 'start' });
	assert.deepEqual(courseDirections(start, parseWalkIn(stored)), {
		to: { lat: 37.5895, lng: -77.2841 },
		end: 'carPark',
	});
	assert.deepEqual(courseDirections(start, parseWalkIn({ ...stored, car_park: null })), {
		to: { lat: 37.5892, lng: -77.2844 },
		end: 'trail',
	});
	assert.deepEqual(WALK_DIRECTIONS_LABEL, {
		carPark: 'parks.endsGetDirectionsCarPark',
		trail: 'parks.endsGetDirectionsTrail',
	});
});

test('boundsWithWalk grows the course bounds to hold a walk that leaves them, and leaves them alone otherwise', () => {
	const course = { south: 37.59, west: -77.3, north: 37.6, east: -77.2857 };
	assert.deepEqual(boundsWithWalk(course, stored.line as [number, number][]), {
		south: 37.5892,
		west: -77.3,
		north: 37.6,
		east: -77.2844,
	});
	const inside: [number, number][] = [
		[-77.29, 37.595],
		[-77.291, 37.596],
	];
	assert.deepEqual(boundsWithWalk(course, inside), course);
});
