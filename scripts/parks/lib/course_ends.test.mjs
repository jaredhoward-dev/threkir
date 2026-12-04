// The course-ends fetch boundary: the Overpass query and the checked parse
// the go-live gate reads offline.
// Run: node --test scripts/parks/lib/course_ends.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { PARKING_KEPT, courseEndsQuery, enclosingTag, endRoadCounts, insideRings, parseCourseEnds, publicParking } from './course_ends.mjs';
import { ROAD_FETCH_PATTERN } from './road_proximity.mjs';

const end = { lat: 37.5, lng: -77.5 };

test('the query asks for car parks and motor roads around every end', () => {
	const q = courseEndsQuery([end, { lat: 37.6, lng: -77.4 }], ROAD_FETCH_PATTERN);
	assert.match(q, /nwr\(around:1500,37\.5000000,-77\.5000000\)\[amenity=parking\];/);
	assert.match(q, /way\(around:60,37\.6000000,-77\.4000000\)\[highway~"\^\(\(motorway\|/);
	assert.match(q, /out center tags;[\s\S]*out geom tags;/);
	assert.match(q, /\|pedestrian\)\$"\]/, 'pedestrian ways too, for motorRoadClass to sort');
	assert.match(q, /wr\(around:1500,37\.5000000,-77\.5000000\)\[amenity~"\^\(school\|college\|university\|kindergarten\|hospital\|clinic\|prison\|place_of_worship\)\$"\]\[!highway\]\[amenity!=parking\];/);
	assert.match(q, /wr\(around:1500,37\.6000000,-77\.4000000\)\[tourism~"\^\(zoo\|theme_park\)\$"\]\[!highway\]\[amenity!=parking\];/);
	assert.match(q, /\[landuse~"\^\(military\|industrial\|residential\|retail\)\$"\]\[!highway\]\[amenity!=parking\];/);
	assert.match(q, /\[access~"\^\(private\|no\|customers\|delivery\|employees\)\$"\]\[!highway\]\[!barrier\]\[amenity!=parking\];/);
	const grounds = q.split('\n').filter((l) => l.startsWith('  wr('));
	assert.equal(grounds.length, 2 * 4);
	for (const l of grounds) assert.match(l, /\[amenity!=parking\];$/, `a car park tagged as grounds too must not come back without its centre: ${l}`);
	assert.match(q, /out center tags;[\s\S]*out geom;[\s\S]*out geom tags;/, 'grounds with their members (`out geom`, not `out geom tags`, which drops them)');
});

/** A closed square way, `d` degrees a side, centred on `c`. */
const square = (/** @type {{ lat: number, lon: number }} */ c, /** @type {number} */ d) => [
	{ lat: c.lat - d, lon: c.lon - d },
	{ lat: c.lat - d, lon: c.lon + d },
	{ lat: c.lat + d, lon: c.lon + d },
	{ lat: c.lat + d, lon: c.lon - d },
	{ lat: c.lat - d, lon: c.lon - d },
];

test('a car park inside grounds that serve their own (a zoo, a school) records them and is not public unless tagged open', () => {
	const zoo = { lat: 37.504, lon: -77.5 };
	const body = {
		elements: [
			{ type: 'way', id: 1, center: { lat: 37.504, lon: -77.5 }, tags: { amenity: 'parking' } },
			{ type: 'way', id: 2, center: { lat: 37.5042, lon: -77.5 }, tags: { amenity: 'parking', access: 'yes', name: 'Zoo North Lot' } },
			{ type: 'node', id: 3, lat: 37.51, lon: -77.5, tags: { amenity: 'parking' } },
			{ type: 'relation', id: 10, tags: { tourism: 'zoo', name: 'City Zoo', type: 'multipolygon' }, members: [{ type: 'way', ref: 100, role: 'outer', geometry: square(zoo, 0.001) }] },
			{ type: 'way', id: 11, tags: { amenity: 'school', name: 'Hill School' }, geometry: square({ lat: 37.53, lon: -77.5 }, 0.001) },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(
		e.parking.map((p) => [p.id, p.inside, publicParking(p)]),
		[
			['way/1', [{ id: 'relation/10', tag: 'tourism=zoo', name: 'City Zoo' }], false],
			['way/2', [{ id: 'relation/10', tag: 'tourism=zoo', name: 'City Zoo' }], true],
			['node/3', [], true],
		],
		'the untagged staff lot is refused, the access=yes visitor lot and the lot outside both grounds are public',
	);
});

test('grounds that hold the course end too are its setting, not an enclave', () => {
	const body = {
		elements: [
			{ type: 'way', id: 1, center: { lat: 37.502, lon: -77.5 }, tags: { amenity: 'parking' } },
			{ type: 'way', id: 20, tags: { landuse: 'residential' }, geometry: square({ lat: 37.501, lon: -77.5 }, 0.003) },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(e.parking[0].inside, []);
	assert.equal(publicParking(e.parking[0]), true);
});

test('only closed ways and multipolygons are grounds; a multipolygon hole is outside', () => {
	const outer = square({ lat: 37.505, lon: -77.5 }, 0.003);
	const hole = square({ lat: 37.505, lon: -77.5 }, 0.001);
	const body = {
		elements: [
			{ type: 'node', id: 1, lat: 37.505, lon: -77.5, tags: { amenity: 'parking' } },
			{ type: 'node', id: 2, lat: 37.5075, lon: -77.5, tags: { amenity: 'parking' } },
			{ type: 'relation', id: 30, tags: { landuse: 'industrial', type: 'multipolygon' }, members: [
				{ type: 'way', ref: 1, role: 'outer', geometry: outer.slice(0, 3) },
				{ type: 'way', ref: 2, role: 'outer', geometry: outer.slice(2) },
				{ type: 'way', ref: 3, role: 'inner', geometry: hole },
			] },
			{ type: 'way', id: 31, tags: { landuse: 'military' }, geometry: outer.slice(0, 4) },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(e.parking.map((p) => [p.id, (p.inside ?? []).map((a) => a.id)]), [['node/1', []], ['node/2', ['relation/30']]], 'node 1 sits in the hole; the open way 31 is no area');
	assert.equal(insideRings({ lat: 37.505, lng: -77.5 }, [outer.map((g) => ({ lat: g.lat, lng: g.lon }))]), true);
});

test('what makes an element grounds: a refusing access first, never a road, a barrier or a car park', () => {
	assert.equal(enclosingTag({ amenity: 'university' }), 'amenity=university');
	assert.equal(enclosingTag({ landuse: 'retail', access: 'customers' }), 'access=customers');
	assert.equal(enclosingTag({ leisure: 'golf_course', access: 'private' }), 'access=private');
	assert.equal(enclosingTag({ highway: 'service', access: 'private' }), null, 'a private road stays a road');
	assert.equal(enclosingTag({ barrier: 'fence', access: 'private' }), null);
	assert.equal(enclosingTag({ landuse: 'residential', barrier: 'fence' }), 'landuse=residential', 'a fenced landuse drawn as one way');
	assert.equal(enclosingTag({ amenity: 'parking', access: 'private' }), null);
	assert.equal(enclosingTag({ leisure: 'park', access: 'yes' }), null);
	assert.equal(enclosingTag({ landuse: 'grass' }), null);
	assert.equal(enclosingTag({ landuse: 'commercial' }), null, 'where a city\'s paid public garages stand');
});

test('a car park fetched before the grounds were is judged by its access alone', () => {
	const old = { id: 'way/1', lat: 0, lng: 0, m: 10, tags: { amenity: 'parking' } };
	assert.equal(publicParking(old), true);
	assert.equal(publicParking({ ...old, tags: { amenity: 'parking', access: 'private' } }), false);
	const inside = [{ id: 'way/9', tag: 'amenity=school', name: null }];
	assert.equal(publicParking({ ...old, inside }), false);
	assert.equal(publicParking({ ...old, inside, tags: { amenity: 'parking', access: 'permissive' } }), true);
	assert.equal(publicParking({ ...old, inside, tags: { amenity: 'parking', access: 'permit' } }), false, 'a permit lot inside a school is the school\'s');
	assert.equal(publicParking({ ...old, inside, tags: { amenity: 'parking', fee: 'yes' } }), true, 'a pay lot is run for whoever pays');
	assert.equal(publicParking({ ...old, inside, tags: { amenity: 'parking', fee: 'yes', access: 'private' } }), false);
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
	assert.deepEqual(e.roads, [
		{ id: 20, name: 'Mall Drive', highway: 'pedestrian', access: { motor_vehicle: 'destination' }, line: geometry.map((g) => ({ lat: g.lat, lng: g.lon })) },
	]);
	assert.throws(() => parseCourseEnds({ elements: [{ type: 'way', id: 23, tags: { highway: 'footway' }, geometry }] }, [end]), /not a motor road/);
});

test('a road closed to motors is no end road, private included; each kept road keeps the access tags endRoadCounts reads', () => {
	const geometry = [{ lat: 37.5002, lon: -77.501 }, { lat: 37.5002, lon: -77.499 }];
	const body = {
		elements: [
			{ type: 'way', id: 30, tags: { highway: 'service', name: 'Percy Warner Loop', motor_vehicle: 'no', surface: 'asphalt' }, geometry },
			{ type: 'way', id: 31, tags: { highway: 'service', service: 'driveway', access: 'private' }, geometry },
			{ type: 'way', id: 32, tags: { highway: 'residential', access: 'no', motor_vehicle: 'yes' }, geometry },
			{ type: 'way', id: 33, tags: { highway: 'tertiary', name: 'Old Hickory Boulevard' }, geometry },
		],
	};
	const [e] = parseCourseEnds(body, [end]);
	assert.deepEqual(
		e.roads.map((r) => [r.id, r.access]),
		[[32, { access: 'no', motor_vehicle: 'yes' }], [33, undefined]],
		'the car-free loop and the private driveway are dropped; the most specific key decides, so motor_vehicle=yes keeps way 32',
	);
	assert.deepEqual(e.roads.map(endRoadCounts), [true, true]);
});

test('endRoadCounts decides a stored road by its access tags, and counts one fetched without them', () => {
	const line = [{ lat: 0, lng: 0 }, { lat: 0, lng: 0.001 }];
	assert.equal(endRoadCounts({ id: 1, name: null, highway: 'service', access: { motor_vehicle: 'no' }, line }), false);
	assert.equal(endRoadCounts({ id: 1, name: null, highway: 'service', access: { motor_vehicle: 'private' }, line }), false, 'authorised vehicles only');
	assert.equal(endRoadCounts({ id: 1, name: null, highway: 'service', line }), true, 'no access tags: counted, as before');
	assert.equal(endRoadCounts({ id: 1, name: null, highway: 'pedestrian', line }), true, 'a pedestrian road kept before its tags were');
	assert.equal(endRoadCounts({ id: 1, name: null, highway: 'pedestrian', access: { motor_vehicle: 'no' }, line }), false);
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
