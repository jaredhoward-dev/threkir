// The course-ends fetch boundary: the Overpass query and the checked parse
// the go-live gate reads offline.
// Run: node --test scripts/parks/lib/course_ends.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { PARKING_KEPT, courseEndsQuery, parseCourseEnds, publicParking } from './course_ends.mjs';
import { ROAD_FETCH_PATTERN } from './road_proximity.mjs';

const end = { lat: 37.5, lng: -77.5 };

test('the query asks for car parks and motor roads around every end', () => {
	const q = courseEndsQuery([end, { lat: 37.6, lng: -77.4 }], ROAD_FETCH_PATTERN);
	assert.match(q, /nwr\(around:1500,37\.5000000,-77\.5000000\)\[amenity=parking\];/);
	assert.match(q, /way\(around:60,37\.6000000,-77\.4000000\)\[highway~"\^\(\(motorway\|/);
	assert.match(q, /out center tags;[\s\S]*out geom tags;/);
	assert.match(q, /\|pedestrian\)\$"\]/, 'pedestrian ways too, for motorRoadClass to sort');
});

test('a pedestrian way open to motors is an end road; a car-free one or a plaza is skipped, not refused', () => {
	const geometry = [{ lat: 37.5002, lon: -77.501 }, { lat: 37.5002, lon: -77.499 }];
	const body = {
		elements: [
			{ type: 'way', id: 20, tags: { highway: 'pedestrian', name: 'Mall Drive', motor_vehicle: 'destination' }, geometry },
			{ type: 'way', id: 21, tags: { highway: 'pedestrian', name: 'Park Drive', motor_vehicle: 'private' }, geometry },
			{ type: 'way', id: 22, tags: { highway: 'pedestrian', area: 'yes', motor_vehicle: 'yes' }, geometry },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(e.roads, [{ id: 20, name: 'Mall Drive', highway: 'pedestrian', line: geometry.map((g) => ({ lat: g.lat, lng: g.lon })) }]);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'way', id: 23, tags: { highway: 'footway' }, geometry }] }, [end]), /not a motor road/);
});

test('car parks are kept nearest first with their distance; roads within 60 m with their line', () => {
	const body = {
		elements: [
			{ type: 'way', id: 3, center: { lat: 37.505, lon: -77.5 }, tags: { amenity: 'parking', fee: 'yes', surface: 'gravel' } },
			{ type: 'node', id: 4, lat: 37.501, lon: -77.5, tags: { amenity: 'parking', access: 'private' } },
			{ type: 'node', id: 4, lat: 37.501, lon: -77.5, tags: { amenity: 'parking', access: 'private' } },
			{ type: 'node', id: 5, lat: 37.52, lon: -77.5, tags: { amenity: 'parking', access: 'permit' } },
			{ type: 'way', id: 7, tags: { highway: 'residential', name: 'Park Road', maxspeed: '25 mph' }, geometry: [{ lat: 37.5003, lon: -77.501 }, { lat: 37.5003, lon: -77.499 }] },
			{ type: 'way', id: 8, tags: { highway: 'service' }, geometry: [{ lat: 37.6, lon: -77.4 }, { lat: 37.6001, lon: -77.4 }] },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(e.parking.map((p) => [p.id, p.m]), [['node/4', 111], ['way/3', 556]], 'node 5, 2.2 km off, is past the search radius');
	assert.deepEqual(e.parking[1].tags, { amenity: 'parking', fee: 'yes' }, 'only the tags the gate reads');
	assert.deepEqual(e.roads.map((r) => [r.id, r.name, r.highway, r.line.length]), [[7, 'Park Road', 'residential', 2]]);
	assert.equal(publicParking(e.parking[0]), false);
	assert.equal(publicParking(e.parking[1]), true);
	assert.equal(publicParking({ id: 'n', lat: 0, lng: 0, m: 0, tags: { amenity: 'parking', access: 'permit' } }), true, 'a state park day-use pass');
});

test(`at most ${PARKING_KEPT} car parks are kept per end`, () => {
	const elements = Array.from({ length: 6 }, (_, i) => ({ type: 'node', id: i + 1, lat: 37.5 + (i + 1) * 0.001, lon: -77.5, tags: { amenity: 'parking' } }));
	assert.equal(parseCourseEnds({ elements }, [end])[0].parking.length, PARKING_KEPT);
});

test('a public car park behind closer refused ones is kept', () => {
	const refused = Array.from({ length: 4 }, (_, i) => ({ type: 'node', id: i + 1, lat: 37.5 + (i + 1) * 0.0005, lon: -77.5, tags: { amenity: 'parking', access: 'customers' } }));
	const open = { type: 'node', id: 9, lat: 37.505, lon: -77.5, tags: { amenity: 'parking' } };
	const [e] = parseCourseEnds({ elements: [...refused, open] }, [end]);
	assert.deepEqual(e.parking.map((p) => p.id), ['node/1', 'node/2', 'node/3', 'node/9'], 'the three nearest, then the nearest the public may use');
	assert.equal(e.parking.filter(publicParking).length, 1);
});

test('a malformed response stops the fetch', () => {
	assert.throws(() => parseCourseEnds({}, [end]), /no elements array/);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'node', id: -1, tags: { amenity: 'parking' } }] }, [end]), /positive integer/);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'node', id: 1, lat: 99, lon: 0, tags: { amenity: 'parking' } }] }, [end]), /valid coordinate/);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'way', id: 1, tags: { highway: 'footway' }, geometry: [] }] }, [end]), /not a motor road/);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'way', id: 1, tags: { highway: 'service' } }] }, [end]), /no geometry/);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'area', id: 1 }] }, [end]), /unexpected Overpass element type/);
});
