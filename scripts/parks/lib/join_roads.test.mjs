// A join step that a motor road runs across (decisions § 2817): the query,
// the parse and the crossing test.
// Run: node --test scripts/parks/lib/join_roads.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { JOIN_ROAD_SEARCH_PAD_M, joinKey, joinRoadCrossings, joinRoadsQuery, parseJoinRoads } from './join_roads.mjs';
import { ROAD_FETCH_PATTERN } from './road_proximity.mjs';

// Two trail ends ~9.4 m apart east-west, as at Frick Park's lot drive.
const a = { lat: 40.43, lon: -79.9 };
const b = { lat: 40.43, lon: -79.89989 };
const midLon = (a.lon + b.lon) / 2;

/** @param {Record<string, string>} tags @param {Array<[number, number]>} geometry */
const road = (tags, geometry, id = 1) => ({ id, tags, geometry });

test('joinKey is the two node ids, lower first', () => {
	assert.equal(joinKey([9, 3]), '3-9');
	assert.equal(joinKey([3, 9]), '3-9');
});

test('the query asks around each join midpoint, half the gap plus the pad', () => {
	const q = joinRoadsQuery([{ a, b, gapM: 9.4 }], ROAD_FETCH_PATTERN);
	assert.match(q, new RegExp(`way\\(around:${Math.ceil(4.7 + JOIN_ROAD_SEARCH_PAD_M)},40\\.4300000,-79\\.8999450\\)`));
	assert.match(q, /out tags geom;/);
});

test('parse keeps the road tags motorRoadClass reads and the geometry, and refuses a malformed response', () => {
	const roads = parseJoinRoads({
		elements: [
			{ type: 'way', id: 7, tags: { highway: 'service', surface: 'asphalt', access: 'private' }, geometry: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2 }] },
			{ type: 'way', id: 3, tags: { highway: 'residential', name: 'Elm St' }, geometry: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2 }] },
		],
	});
	assert.deepEqual(roads.map((r) => r.id), [3, 7]);
	assert.deepEqual(roads[1].tags, { highway: 'service', access: 'private' });
	assert.deepEqual(roads[1].geometry, [[1, 2], [1.1, 2]]);
	assert.throws(() => parseJoinRoads({}), /no elements list/);
	assert.throws(() => parseJoinRoads({ elements: [{ type: 'way', id: 1, tags: {}, geometry: [{ lat: 1, lon: 2 }] }] }), /no geometry/);
	assert.throws(() => parseJoinRoads({ elements: [{ type: 'way', id: 1, tags: {}, geometry: [{ lat: 91, lon: 2 }, { lat: 1, lon: 2 }] }] }), /malformed point/);
});

test('a drive across the join step crosses it, whatever its class or name', () => {
	const drive = road({ highway: 'service' }, [[40.4299, midLon], [40.4301, midLon]], 624402327);
	assert.deepEqual(joinRoadCrossings(a, b, [drive]), [{ id: 624402327, name: null, highway: 'service'}]);
	const named = road({ highway: 'residential', name: 'Elm St' }, [[40.4299, midLon], [40.4301, midLon]]);
	assert.deepEqual(joinRoadCrossings(a, b, [named]), [{ id: 1, name: 'Elm St', highway: 'residential'}]);
	const openPedestrian = road({ highway: 'pedestrian', motor_vehicle: 'yes' }, [[40.4299, midLon], [40.4301, midLon]]);
	assert.equal(joinRoadCrossings(a, b, [openPedestrian])[0]?.highway, 'pedestrian');
});

test('no crossing: a road beside the step, on a bridge, not a motor road, closed to motors, or through an end node', () => {
	const beside = road({ highway: 'service' }, [[40.4302, a.lon], [40.4302, b.lon]]);
	assert.deepEqual(joinRoadCrossings(a, b, [beside]), []);
	const bridge = road({ highway: 'service', bridge: 'yes' }, [[40.4299, midLon], [40.4301, midLon]]);
	assert.deepEqual(joinRoadCrossings(a, b, [bridge]), []);
	const carFree = road({ highway: 'pedestrian' }, [[40.4299, midLon], [40.4301, midLon]]);
	assert.deepEqual(joinRoadCrossings(a, b, [carFree]), []);
	// Closed to motors, as the crossing read (crossableRoad) treats it.
	for (const closed of /** @type {Record<string, string>[]} */ ([{ access: 'no' }, { motor_vehicle: 'no' }, { motorcar: 'no' }])) {
		const r = road({ highway: 'service', ...closed }, [[40.4299, midLon], [40.4301, midLon]]);
		assert.deepEqual(joinRoadCrossings(a, b, [r]), [], JSON.stringify(closed));
	}
	// The crossing read at that node reads it (roadCrossingAt with overJoin).
	const throughEnd = road({ highway: 'service' }, [[40.4299, a.lon], [a.lat, a.lon], [40.4301, a.lon]]);
	assert.deepEqual(joinRoadCrossings(a, b, [throughEnd]), []);
});
