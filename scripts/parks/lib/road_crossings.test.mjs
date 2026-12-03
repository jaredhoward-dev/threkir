// Unit tests for where a course crosses a motor road at grade.
// Run: node --test scripts/parks/lib/road_crossings.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { ROAD_FETCH_PATTERN } from './road_proximity.mjs';
import {
	ROAD_SIGNAL_NEAR_M,
	crossableRoad,
	crossingNeighbours,
	parseRoadCrossings,
	roadCrossingAt,
	signalAtNode,
} from './road_crossings.mjs';

// The course runs east along the equator through node 2; a road runs north-south through it.
const here = { lat: 0, lon: 0.0005 };
const prev = { id: 1, lat: 0, lon: 0 };
const next = { id: 3, lat: 0, lon: 0.001 };
const north = { node: 21, lat: 0.0003, lon: 0.0005 };
const south = { node: 22, lat: -0.0003, lon: 0.0005 };

/** @param {Record<string, string>} tags @param {import('./road_crossings.mjs').RoadArm[]} arms @param {number} [id] */
const road = (tags, arms, id = 50) => ({ id, tags, arms });

test('crossableRoad takes motor roads cars use, and named service roads only', () => {
	assert.equal(crossableRoad({ highway: 'residential' }), true);
	assert.equal(crossableRoad({ highway: 'secondary_link', name: 'Ramp' }), true);
	assert.equal(crossableRoad({ highway: 'footway' }), false);
	assert.equal(crossableRoad({ highway: 'cycleway', name: 'Bike Path' }), false);
	assert.equal(crossableRoad({ highway: 'service' }), false);
	assert.equal(crossableRoad({ highway: 'service', name: 'Park Road' }), true);
	assert.equal(crossableRoad({ highway: 'service', service: 'driveway', name: 'Smith Lane' }), false);
	assert.equal(crossableRoad({ highway: 'service', service: 'parking_aisle', name: 'Lot A' }), false);
	assert.equal(crossableRoad({ highway: 'tertiary', bridge: 'yes' }), false);
	assert.equal(crossableRoad({ highway: 'tertiary', bridge: 'no' }), true);
	assert.equal(crossableRoad({ highway: 'primary', tunnel: 'yes' }), false);
	assert.equal(crossableRoad({ highway: 'unclassified', motor_vehicle: 'no' }), false);
	assert.equal(crossableRoad({ highway: 'unclassified', access: 'no' }), false);
	assert.equal(crossableRoad({ highway: 'unclassified', access: 'no', motor_vehicle: 'yes' }), true, 'motor_vehicle outranks access');
	assert.equal(crossableRoad({ highway: 'unclassified', motor_vehicle: 'no', psv: 'yes' }), true, 'buses and taxis open on their own');
	assert.equal(crossableRoad({ highway: 'unclassified', motor_vehicle: 'no', psv: 'no' }), false);
	assert.equal(crossableRoad({ highway: 'service', name: 'Ranger Drive', motor_vehicle: 'private' }), false, 'authorised vehicles only (decisions § 2826)');
	assert.equal(crossableRoad({ highway: 'service', name: 'Ranger Drive', access: 'private', psv: 'yes' }), true);
	// Across a trail_review join an unnamed drive or parking aisle counts too (decisions § 2817).
	assert.equal(crossableRoad({ highway: 'service' }, { overJoin: true }), true);
	assert.equal(crossableRoad({ highway: 'service', service: 'parking_aisle' }, { overJoin: true }), true);
	assert.equal(crossableRoad({ highway: 'service', bridge: 'yes' }, { overJoin: true }), false);
	assert.equal(crossableRoad({ highway: 'service', motor_vehicle: 'no' }, { overJoin: true }), false);
	assert.ok(new RegExp(ROAD_FETCH_PATTERN).test('motorway_link'));
	assert.ok(new RegExp(ROAD_FETCH_PATTERN).test('pedestrian'));
	assert.ok(!new RegExp(ROAD_FETCH_PATTERN).test('footway'));
	assert.ok(!new RegExp(ROAD_FETCH_PATTERN).test('pedestrian_link'));
});

test('crossableRoad takes a pedestrian way open to motors, named or not, and never a car-free one', () => {
	assert.equal(crossableRoad({ highway: 'pedestrian', motor_vehicle: 'destination' }), true);
	assert.equal(crossableRoad({ highway: 'pedestrian', motor_vehicle: 'no', bus: 'yes' }), true, 'a bus street');
	assert.equal(crossableRoad({ highway: 'pedestrian' }), false, "OSM's car-free default");
	assert.equal(crossableRoad({ highway: 'pedestrian', motor_vehicle: 'private' }), false);
	assert.equal(crossableRoad({ highway: 'pedestrian', motor_vehicle: 'yes', area: 'yes' }), false, 'a plaza');
	assert.equal(crossableRoad({ highway: 'pedestrian', motor_vehicle: 'yes', bridge: 'yes' }), false);
});

test('a pedestrian way open to motors is crossed as the lowest road class, never a major one', () => {
	const hit = roadCrossingAt({ tags: {}, roads: [road({ highway: 'pedestrian', motor_vehicle: 'delivery', name: 'Market Street' }, [north, south])] }, here, prev, next);
	assert.deepEqual(hit, { name: 'Market Street', signal: false, highway: 'pedestrian' });
	const both = roadCrossingAt(
		{ tags: {}, roads: [road({ highway: 'pedestrian', access: 'yes' }, [north, south], 50), road({ highway: 'service', name: 'Lot Road' }, [north, south], 51)] },
		here,
		prev,
		next,
	);
	assert.equal(both?.highway, 'service', 'the more major class wins');
	assert.equal(roadCrossingAt({ tags: {}, roads: [road({ highway: 'pedestrian' }, [north, south])] }, here, prev, next), null, 'a car-free drive is no crossing');
});

test('parseRoadCrossings keeps a pedestrian way open to motors with its access tags, and drops a car-free one', () => {
	const body = {
		elements: [
			{ type: 'node', id: 2, lat: 0, lon: 0.0005 },
			{ type: 'node', id: 21, lat: 0.0003, lon: 0.0005 },
			{ type: 'node', id: 22, lat: -0.0003, lon: 0.0005 },
			{ type: 'way', id: 60, nodes: [21, 2, 22], tags: { highway: 'pedestrian', name: 'Bus Mall', motor_vehicle: 'no', bus: 'designated', surface: 'paving_stones' } },
			{ type: 'way', id: 61, nodes: [21, 2, 22], tags: { highway: 'pedestrian', name: 'Park Drive', bicycle: 'designated' } },
			{ type: 'way', id: 62, nodes: [21, 2, 22], tags: { highway: 'residential', name: 'Elm Street', bus: 'yes' } },
		],
	};
	const parsed = parseRoadCrossings(body, [2]);
	assert.deepEqual(parsed['2'].roads.map((r) => [r.id, r.tags]), [
		[60, { bus: 'designated', highway: 'pedestrian', motor_vehicle: 'no', name: 'Bus Mall' }],
		[62, { bus: 'yes', highway: 'residential', name: 'Elm Street' }],
	], 'every motor road keeps the access tags motorRoadClass reads, and drops the rest');
});

test('parseRoadCrossings drops a road closed to motors, private included, and keeps one a motor mode opens', () => {
	const body = {
		elements: [
			{ type: 'node', id: 2, lat: 0, lon: 0.0005 },
			{ type: 'node', id: 21, lat: 0.0003, lon: 0.0005 },
			{ type: 'node', id: 22, lat: -0.0003, lon: 0.0005 },
			{ type: 'way', id: 70, nodes: [21, 2, 22], tags: { highway: 'service', name: 'Percy Warner Loop', motor_vehicle: 'no' } },
			{ type: 'way', id: 71, nodes: [21, 2, 22], tags: { highway: 'service', name: 'Ranger Drive', access: 'private' } },
			{ type: 'way', id: 72, nodes: [21, 2, 22], tags: { highway: 'service', name: 'Bus Lane', motor_vehicle: 'no', psv: 'yes' } },
		],
	};
	const parsed = parseRoadCrossings(body, [2]);
	assert.deepEqual(parsed['2'].roads.map((r) => r.id), [72], 'a private drive is dropped; a bus open on its own keeps a motor_vehicle=no road');
});

test('signalAtNode reads the three ways OSM tags a signal on a crossing', () => {
	assert.equal(signalAtNode({ highway: 'traffic_signals' }), true);
	assert.equal(signalAtNode({ highway: 'crossing', crossing: 'traffic_signals' }), true);
	assert.equal(signalAtNode({ highway: 'crossing', 'crossing:signals': 'yes' }), true);
	assert.equal(signalAtNode({ highway: 'crossing', crossing: 'marked' }), false);
	assert.equal(signalAtNode({ highway: 'crossing', crossing: 'unmarked' }), false);
	assert.equal(signalAtNode({}), false);
});

test('a road with arms either side of the course is crossed, named or not', () => {
	const named = { tags: {}, roads: [road({ highway: 'secondary', name: 'Hunter Mill Road' }, [north, south])] };
	assert.deepEqual(roadCrossingAt(named, here, prev, next), { name: 'Hunter Mill Road', signal: false, highway: 'secondary' });
	const unnamed = { tags: {}, roads: [road({ highway: 'residential' }, [north, south])] };
	assert.deepEqual(roadCrossingAt(unnamed, here, prev, next), { name: null, signal: false, highway: 'residential' });
	assert.equal(roadCrossingAt(undefined, here, prev, next), null);
});

test('one road split into two ways at the crossing is still one road crossed', () => {
	const entry = {
		tags: {},
		roads: [road({ highway: 'tertiary', name: 'Maple Avenue' }, [north], 60), road({ highway: 'tertiary', name: 'Maple Avenue' }, [south], 61)],
	};
	assert.deepEqual(roadCrossingAt(entry, here, prev, next), { name: 'Maple Avenue', signal: false, highway: 'tertiary' });
});

test('a road that ends at the trail, or lies on one side of it, is not crossed', () => {
	assert.equal(roadCrossingAt({ tags: {}, roads: [road({ highway: 'residential', name: 'Dead End' }, [north])] }, here, prev, next), null);
	const sameSide = { node: 23, lat: 0.0003, lon: 0.0007 };
	assert.equal(roadCrossingAt({ tags: {}, roads: [road({ highway: 'residential' }, [north, sameSide])] }, here, prev, next), null);
});

test('a road the course turns onto or follows is not crossed', () => {
	const turnOnto = { tags: {}, roads: [road({ highway: 'service', name: 'Tour Road' }, [north, { node: 3, lat: 0, lon: 0.001 }])] };
	assert.equal(roadCrossingAt(turnOnto, here, prev, next), null);
	// Along Tour Road, the course crosses Oak Street at its junction.
	const along = {
		tags: {},
		roads: [
			road({ highway: 'service', name: 'Tour Road' }, [{ node: 1, lat: 0, lon: 0 }, { node: 3, lat: 0, lon: 0.001 }], 70),
			road({ highway: 'residential', name: 'Oak Street' }, [north, south], 71),
		],
	};
	assert.deepEqual(roadCrossingAt(along, here, prev, next), { name: 'Oak Street', signal: false, highway: 'residential' });
});

test('a bridge, a tunnel, an unnamed service road or a closed road is not crossed', () => {
	for (const tags of /** @type {Record<string, string>[]} */ ([
		{ highway: 'primary', name: 'Route 7', bridge: 'yes' },
		{ highway: 'primary', name: 'Route 7', tunnel: 'yes' },
		{ highway: 'service' },
		{ highway: 'service', service: 'parking_aisle', name: 'Lot' },
		{ highway: 'unclassified', motor_vehicle: 'no' },
	])) {
		assert.equal(roadCrossingAt({ tags: {}, roads: [road(tags, [north, south])] }, here, prev, next), null, JSON.stringify(tags));
	}
});

test('a signal on the crossing node, or within ROAD_SIGNAL_NEAR_M along the road, is a signal', () => {
	const tags = { highway: 'secondary', name: 'Hunter Mill Road' };
	const onNode = { tags: { highway: 'crossing', crossing: 'traffic_signals' }, roads: [road(tags, [north, south])] };
	assert.equal(roadCrossingAt(onNode, here, prev, next)?.signal, true);
	const near = { tags: {}, roads: [road(tags, [{ ...north, signal_m: ROAD_SIGNAL_NEAR_M }, south])] };
	assert.equal(roadCrossingAt(near, here, prev, next)?.signal, true);
	const far = { tags: {}, roads: [road(tags, [{ ...north, signal_m: ROAD_SIGNAL_NEAR_M + 3 }, south])] };
	assert.equal(roadCrossingAt(far, here, prev, next)?.signal, false);
	const marked = { tags: { highway: 'crossing', crossing: 'marked' }, roads: [road(tags, [north, south])] };
	assert.equal(roadCrossingAt(marked, here, prev, next)?.signal, false);
});

test('where two roads meet at the crossing, the named, bigger one is the name', () => {
	const entry = {
		tags: {},
		roads: [
			road({ highway: 'residential' }, [north, south], 80),
			road({ highway: 'residential', name: 'Elm Street' }, [north, south], 81),
			road({ highway: 'secondary', name: 'Church Street' }, [north, south], 82),
		],
	};
	assert.equal(roadCrossingAt(entry, here, prev, next)?.name, 'Church Street');
});

// Overpass: a north-south road (way 500) through course node 2, with a signal 11 m north of it.
/** @param {unknown[]} [extra] */
const overpass = (extra = []) => ({
	elements: [
		{ type: 'node', id: 2, lat: 0, lon: 0.0005, tags: { highway: 'crossing', crossing: 'marked', name: 'dropped' } },
		{ type: 'node', id: 21, lat: 0.0001, lon: 0.0005, tags: { highway: 'traffic_signals' } },
		{ type: 'node', id: 22, lat: -0.0003, lon: 0.0005 },
		{ type: 'node', id: 23, lat: -0.0006, lon: 0.0005 },
		{ type: 'way', id: 500, nodes: [21, 2, 22, 23], tags: { highway: 'secondary', name: 'Hunter Mill Road', lanes: '2', maxspeed: '35 mph' } },
		{ type: 'way', id: 501, nodes: [22, 23], tags: { highway: 'footway' } },
		...extra,
	],
});

test('parseRoadCrossings keeps each course node a road passes through, its arms and the signal distance', () => {
	assert.deepEqual(parseRoadCrossings(overpass(), [1, 2, 3]), {
		2: {
			tags: { crossing: 'marked', highway: 'crossing' },
			roads: [
				{
					id: 500,
					tags: { highway: 'secondary', name: 'Hunter Mill Road' },
					arms: [
						{ node: 21, lat: 0.0001, lon: 0.0005, signal_m: 11 },
						{ node: 22, lat: -0.0003, lon: 0.0005 },
					],
				},
			],
		},
	});
	assert.deepEqual(parseRoadCrossings(overpass(), [1, 3]), {});
});

test('parseRoadCrossings walks a closed road both ways round', () => {
	const ring = {
		elements: [
			{ type: 'node', id: 2, lat: 0, lon: 0 },
			{ type: 'node', id: 31, lat: 0.001, lon: 0 },
			{ type: 'node', id: 32, lat: 0.001, lon: 0.001 },
			{ type: 'way', id: 600, nodes: [2, 31, 32, 2], tags: { highway: 'residential', junction: 'roundabout' } },
		],
	};
	const arms = parseRoadCrossings(ring, [2])['2'].roads[0].arms.map((a) => a.node);
	assert.deepEqual(arms, [32, 31]);
});

test('parseRoadCrossings refuses a response that is not Overpass data', () => {
	assert.throws(() => parseRoadCrossings({}, [2]), /no elements array/);
	assert.throws(() => parseRoadCrossings({ elements: [{ type: 'node', id: -1, lat: 0, lon: 0 }] }, [2]), /positive integer/);
	assert.throws(() => parseRoadCrossings({ elements: [{ type: 'node', id: 1, lat: 91, lon: 0 }] }, [2]), /valid coordinate/);
	assert.throws(() => parseRoadCrossings({ elements: [{ type: 'relation', id: 1 }] }, [2]), /unexpected/);
	assert.throws(
		() => parseRoadCrossings({ elements: [{ type: 'way', id: 9, nodes: [2, 99], tags: { highway: 'residential' } }] }, [2]),
		/omits node/,
	);
	assert.throws(
		() => parseRoadCrossings(overpass([{ type: 'way', id: 9, nodes: [2, 22], tags: { highway: 'x'.repeat(300) } }]), [2]),
		/string pair/,
	);
});

test('crossingNeighbours reads a join as one point, so a crossing across it is seen', () => {
	const joinAt = (/** @type {number} */ j) => (/** @type {number} */ k) => k === j;
	const none = () => false;
	assert.deepEqual(crossingNeighbours(2, 6, none), { prev: 1, next: 3 });
	// Step 2 -> 3 is a join: point 2 reads out past it, point 3 reads in from before it.
	assert.deepEqual(crossingNeighbours(2, 6, joinAt(2)), { prev: 1, next: 4 });
	assert.deepEqual(crossingNeighbours(3, 6, joinAt(2)), { prev: 1, next: 4 });
	// A join at either end of the sequence has nothing beyond it to read.
	assert.deepEqual(crossingNeighbours(1, 3, joinAt(0)), { prev: 0, next: 2 });
	assert.deepEqual(crossingNeighbours(1, 3, joinAt(1)), { prev: 0, next: 2 });
});
