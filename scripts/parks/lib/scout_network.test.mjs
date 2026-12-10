// Unit tests for the scout's network step on small synthetic networks.
// Run: node --test scripts/parks/lib/scout_network.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { JOIN_MAX_M } from './course_geometry.mjs';
import { NPS_PUBLIC_TRAILS_URL, lineKey } from './land_manager_connectors.mjs';
import { LINK_MAX_M, NEAR_MISS_MAX_M, addLandManagerConnectors, buildNetwork, classifyWay, overpassQuery, parseOverpass } from './scout_network.mjs';
import { bestLap } from './scout_routes.mjs';
import { graph } from './scout_test_graphs.mjs';

test('classifyWay keeps trail, keeps sidewalks for links only, and drops what the build refuses', () => {
	assert.deepEqual(classifyWay({ highway: 'path' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'track', foot: 'yes' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'footway', footway: 'sidewalk' }), { use: 'link' });
	assert.deepEqual(classifyWay({ highway: 'footway', footway: 'crossing' }), { use: 'link' });
	assert.equal(classifyWay({ highway: 'path', access: 'private' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'path', foot: 'no' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'path', informal: 'yes' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'path', mtb: 'designated' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'residential' }).use, 'skip');
	// A bare cycleway is the refusal trail_review.foot_confirmed can lift, so it is kept and flagged.
	assert.deepEqual(classifyWay({ highway: 'cycleway' }), { use: 'trail', warning: 'highway=cycleway' });
	assert.deepEqual(classifyWay({ highway: 'path', bicycle: 'designated' }), { use: 'trail', warning: 'bicycle=designated with no foot tag' });
});

test('classifyWay keeps a car-free pedestrian way as trail, with the same foot-access refusals, and skips a plaza drawn as an area', () => {
	// Central Park's drives: highway=pedestrian, motor_vehicle=private (or no), bicycle=designated, no foot tag.
	assert.deepEqual(classifyWay({ highway: 'pedestrian', motor_vehicle: 'private', hgv: 'no', bicycle: 'designated' }), {
		use: 'trail',
		warning: 'bicycle=designated with no foot tag',
	});
	assert.deepEqual(classifyWay({ highway: 'pedestrian', motor_vehicle: 'no' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'pedestrian' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'pedestrian', bicycle: 'designated' }), { use: 'trail', warning: 'bicycle=designated with no foot tag' });
	assert.equal(classifyWay({ highway: 'pedestrian', access: 'private' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'pedestrian', foot: 'no' }).use, 'skip');
	assert.equal(classifyWay({ highway: 'pedestrian', informal: 'yes' }).use, 'skip');
	assert.deepEqual(classifyWay({ highway: 'pedestrian', area: 'yes' }), { use: 'skip', reason: 'highway=pedestrian, area=yes' });
});

test('classifyWay notes a pedestrian way open to motor traffic: it must be a road connector, or refused', () => {
	for (const [tags, tag] of /** @type {[Record<string, string>, string][]} */ ([
		[{ motor_vehicle: 'yes' }, 'motor_vehicle=yes'],
		[{ motor_vehicle: 'destination' }, 'motor_vehicle=destination'],
		[{ motor_vehicle: 'bus' }, 'motor_vehicle=bus'],
		[{ motorcar: 'delivery', motor_vehicle: 'no' }, 'motorcar=delivery'],
		[{ access: 'permissive' }, 'access=permissive'],
		[{ motor_vehicle: 'no', bus: 'yes' }, 'bus=yes'],
	])) {
		const c = classifyWay({ highway: 'pedestrian', ...tags });
		assert.equal(c.use, 'trail');
		assert.equal(c.motor, `highway=pedestrian open to motor traffic (${tag}): a trail_review.road_connectors entry, or refuse it`);
	}
	assert.equal(classifyWay({ highway: 'pedestrian', access: 'yes', motor_vehicle: 'private' }).motor, undefined, 'the most specific key decides');
	assert.equal(classifyWay({ highway: 'footway', motor_vehicle: 'yes' }).motor, undefined, 'only a pedestrian way');
	const net = buildNetwork({
		ways: [
			{ id: 1, nodes: [1, 2, 3], tags: { highway: 'pedestrian', motor_vehicle: 'bus' } },
			{ id: 2, nodes: [3, 4, 1], tags: { highway: 'footway' } },
		],
		nodes: { 1: { lat: 0, lon: 0 }, 2: { lat: 0, lon: 0.001 }, 3: { lat: 0.001, lon: 0.001 }, 4: { lat: 0.001, lon: 0 } },
	});
	assert.deepEqual(net.warnings, [
		{ wayId: 1, reason: 'highway=pedestrian open to motor traffic (motor_vehicle=bus): a trail_review.road_connectors entry, or refuse it', motor: true },
	]);
});

test('a pedestrian way joins the trail network at a shared node', () => {
	const net = buildNetwork({
		ways: [
			{ id: 1, nodes: [1, 2, 3], tags: { highway: 'pedestrian' } },
			{ id: 2, nodes: [3, 4, 1], tags: { highway: 'footway' } },
			{ id: 3, nodes: [2, 4], tags: { highway: 'pedestrian', area: 'yes' } },
		],
		nodes: { 1: { lat: 0, lon: 0 }, 2: { lat: 0, lon: 0.001 }, 3: { lat: 0.001, lon: 0.001 }, 4: { lat: 0.001, lon: 0 } },
	});
	assert.deepEqual(net.edges.flatMap((e) => e.wayIds).sort(), [1, 2]);
	assert.deepEqual(net.checks, []);
});

test('classifyWay walks a road closed to motors as trail, and skips one open to them', () => {
	assert.deepEqual(classifyWay({ highway: 'service', motor_vehicle: 'no', surface: 'asphalt' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'residential', vehicle: 'no' }), { use: 'trail' });
	assert.deepEqual(classifyWay({ highway: 'service' }), { use: 'skip', reason: 'highway=service' });
	assert.deepEqual(classifyWay({ highway: 'service', motor_vehicle: 'private' }), { use: 'trail' }, 'authorised vehicles only, as on a car-free park drive');
	assert.equal(classifyWay({ highway: 'service', motor_vehicle: 'private', bus: 'yes' }).use, 'skip', 'a bus open on its own');
	assert.equal(classifyWay({ highway: 'service', motor_vehicle: 'no', psv: 'yes' }).use, 'skip', 'a bus road');
	assert.equal(classifyWay({ highway: 'service', access: 'no' }).use, 'skip', 'access=no without foot=yes is closed on foot too');
	assert.deepEqual(classifyWay({ highway: 'service', access: 'no', foot: 'yes' }), { use: 'trail' });
});

test('a car-free service road joins the trail network; one open to cars does not', () => {
	const nodes = { 1: { lat: 0, lon: 0 }, 2: { lat: 0, lon: 0.001 }, 3: { lat: 0.001, lon: 0.001 }, 4: { lat: 0.001, lon: 0 } };
	const loop = (/** @type {Record<string, string>} */ tags) =>
		buildNetwork({
			ways: [
				{ id: 1, nodes: [1, 2, 3], tags },
				{ id: 2, nodes: [3, 4, 1], tags: { highway: 'footway' } },
			],
			nodes,
		});
	for (const tags of /** @type {Record<string, string>[]} */ ([
		{ highway: 'service', name: 'Percy Warner Loop', motor_vehicle: 'no', surface: 'asphalt' },
		{ highway: 'service', motor_vehicle: 'private' },
	])) {
		assert.deepEqual(loop(tags).edges.flatMap((e) => e.wayIds).sort(), [1, 2], JSON.stringify(tags));
	}
	assert.deepEqual(loop({ highway: 'service', name: 'Lot Road' }).edges.flatMap((e) => e.wayIds), [2]);
});

test('overpassQuery scopes to a boundary or a radius, and refuses anything else', () => {
	const byBoundary = overpassQuery({ boundary: 'relation/11623997' });
	assert.match(byBoundary, /rel\(11623997\);\nmap_to_area->\.park;/);
	assert.match(byBoundary, /way\(area\.park\)\[highway~"\^\(footway\|path\|track\|cycleway\|bridleway\|pedestrian\)\$"\];/);
	assert.match(
		byBoundary,
		/way\(area\.park\)\[highway~"\^\(motorway\|trunk\|primary\|secondary\|tertiary\|unclassified\|residential\|service\)\$"\]\[~"\^\(motorcar\|motor_vehicle\|vehicle\|access\)\$"~"\^no\$"\];/,
		'roads with a motor-access key set to no, for classifyWay to decide',
	);
	assert.match(byBoundary, /out skel qt;\nnwr\(area\.park\)\[amenity=parking\];\nout center;$/, 'public car parks, after the network, at their centres');
	assert.match(overpassQuery({ boundary: 'way/42' }), /^\[out:json\]\[timeout:120\];\nway\(42\);/);
	assert.match(overpassQuery({ around: { lat: 37.5, lng: -77.5, radiusM: 1500.4 } }), /way\(around:1500,37\.5,-77\.5\)/);
	assert.throws(() => overpassQuery({ boundary: 'node/1' }), /relation\/<id> or way\/<id>/);
	assert.throws(() => overpassQuery({}), /boundary or a point/);
});

test('parseOverpass reads ways and nodes and skips malformed elements', () => {
	const parsed = parseOverpass({
		elements: [
			{ type: 'way', id: 5, nodes: [1, 2], tags: { highway: 'path' } },
			{ type: 'way', id: 6, nodes: [1] },
			{ type: 'node', id: 1, lat: 1, lon: 2 },
			{ type: 'node', id: 2, lat: 'x', lon: 2 },
		],
	});
	assert.deepEqual(parsed, { ways: [{ id: 5, nodes: [1, 2], tags: { highway: 'path' } }], nodes: { 1: { lat: 1, lon: 2 } }, lots: [] });
	assert.throws(() => parseOverpass({}), /no elements/);
});

test('parseOverpass keeps public car parks at their centre, never as ways or nodes of the network', () => {
	const parsed = parseOverpass({
		elements: [
			{ type: 'way', id: 7, nodes: [1, 2, 3, 1], center: { lat: 1.5, lon: 2.5 }, tags: { amenity: 'parking' } },
			{ type: 'way', id: 8, nodes: [4, 5, 6, 4], center: { lat: 1, lon: 1 }, tags: { amenity: 'parking', access: 'private' } },
			{ type: 'node', id: 9, lat: 3, lon: 4, tags: { amenity: 'parking' } },
			{ type: 'way', id: 10, geometry: [{ lat: 0, lon: 0 }, { lat: 0, lon: 2 }, { lat: 2, lon: 2 }, { lat: 2, lon: 0 }], tags: { amenity: 'parking', fee: 'yes' } },
			{ type: 'way', id: 11, nodes: [1, 2], tags: { amenity: 'parking' } },
		],
	});
	assert.deepEqual(parsed.ways, []);
	assert.deepEqual(parsed.nodes, {});
	assert.deepEqual(parsed.lots, [
		{ id: 'way/7', lat: 1.5, lng: 2.5, tags: { amenity: 'parking' } },
		{ id: 'node/9', lat: 3, lng: 4, tags: { amenity: 'parking' } },
		{ id: 'way/10', lat: 1, lng: 1, tags: { amenity: 'parking', fee: 'yes' } },
	], 'a private lot is no lot, and one with neither centre nor geometry has no place');
});

test('a ring with no junction becomes one edge of its full length', () => {
	const g = graph();
	g.ring(1, 0, 0, 1000);
	const net = buildNetwork(g);
	assert.equal(net.edges.length, 1);
	assert.equal(net.edges[0].a, net.edges[0].b);
	assert.ok(Math.abs(net.edges[0].m - 4000) < 1);
	assert.ok(Math.abs(net.trailM - 4000) < 1);
	assert.deepEqual(net.checks, []);
});

test('a T junction splits the network at its junction node', () => {
	const g = graph();
	g.node(1, 0, 0);
	g.node(2, 100, 0);
	g.node(3, 200, 0);
	g.node(4, 100, 100);
	g.way([1, 2, 3]);
	g.way([2, 4]);
	const net = buildNetwork(g);
	assert.equal(net.edges.length, 3);
	assert.deepEqual([...net.adj.keys()].sort((a, b) => a - b), [1, 2, 3, 4]);
	assert.equal(net.adj.get(2)?.length, 3);
});

test("near-miss dead ends are joined up to the gate's join limit by default, and flagged when a wider search joins one over it", () => {
	assert.equal(NEAR_MISS_MAX_M, JOIN_MAX_M);
	for (const [gap, nearMissMaxM, joined, overGate] of /** @type {[number, number | undefined, boolean, boolean][]} */ ([
		[8, undefined, true, false],
		[JOIN_MAX_M, undefined, true, false],
		[12, undefined, false, false],
		[12, 15, true, true],
		[18, 15, false, false],
	])) {
		const g = graph();
		g.node(1, 0, 0);
		g.node(2, 100, 0);
		g.node(3, 100 + Number(gap), 0);
		g.node(4, 200, 0);
		g.way([1, 2]);
		g.way([3, 4]);
		const net = buildNetwork({ ...g, ...(nearMissMaxM === undefined ? {} : { nearMissMaxM }) });
		assert.equal(net.checks.length, joined ? 1 : 0, `gap ${gap}, search ${nearMissMaxM}`);
		if (joined) {
			const [c] = net.checks;
			assert.equal(c.kind, 'join');
			assert.deepEqual([...c.nodes].sort(), [2, 3]);
			assert.ok(Math.abs(c.m - Number(gap)) < 0.01);
			assert.equal(c.note.includes(`over the gate's ${JOIN_MAX_M} m join`), overGate);
		}
	}
});

test("a dead end is never joined to its own trail's nearby nodes", () => {
	const g = graph();
	g.node(1, 0, 0);
	g.node(2, 5, 0);
	g.node(3, 10, 0);
	g.node(4, 15, 0);
	g.way([1, 2, 3, 4]);
	assert.deepEqual(buildNetwork(g).checks, []);
});

test('a sidewalk joins two trail pieces only when it is short and the trail has no near way round', () => {
	const build = (/** @type {number} */ sidewalkM, /** @type {boolean} */ trailAround) => {
		const g = graph();
		g.ring(100, 0, 0, 500);
		g.ring(200, 500 + sidewalkM, 0, 500);
		// The sidewalk runs from ring one's south-east corner (node 102) to ring two's south-west one (node 200).
		g.way([102, 200], { highway: 'footway', footway: 'sidewalk' });
		if (trailAround) {
			g.node(3, 500 + sidewalkM / 2, 30);
			g.way([102, 3, 200]);
		}
		return buildNetwork(g);
	};
	const linked = build(200, false);
	assert.equal(linked.checks.length, 1);
	assert.equal(linked.checks[0].kind, 'link');
	assert.deepEqual(linked.checks[0].wayIds, [3]);
	assert.ok(Math.abs(linked.checks[0].m - 200) < 1);
	assert.ok(linked.edges.some((e) => e.checks.includes('link-1')));
	assert.deepEqual(build(LINK_MAX_M + 50, false).checks, [], 'too long');
	assert.deepEqual(build(200, true).checks, [], 'the trail already joins them');
});

test('excluded ways are left out', () => {
	const g = graph();
	g.ring(1, 0, 0, 1000);
	const net = buildNetwork({ ...g, excludeWayIds: [1] });
	assert.equal(net.edges.length, 0);
	assert.equal(net.trailM, 0);
});

test('two ways over the same nodes are one piece of ground, so an out-and-back never reads as a loop', () => {
	const g = graph();
	g.node(1, 0, 0);
	g.node(2, 1000, 0);
	g.node(3, 2000, 0);
	g.way([1, 2, 3]);
	g.way([1, 2, 3]);
	const net = buildNetwork(g);
	assert.equal(net.edges.length, 1);
	assert.notEqual(net.edges[0].a, net.edges[0].b);
	assert.ok(Math.abs(net.trailM - 2000) < 1);
	assert.equal(bestLap(net, 5000).lap, null);
});

test("a park's land-manager connector joins the scout network as trail across the gap", () => {
	const D = 1 / 111320;
	// Two trail pieces 60 m apart; the land manager draws the trail across.
	const nodes = /** @type {Record<string, { lat: number, lon: number }>} */ ({
		1: { lat: 0, lon: -100 * D },
		2: { lat: 0, lon: 0 },
		3: { lat: 0, lon: 60 * D },
		4: { lat: 0, lon: 160 * D },
	});
	const ways = [
		{ id: 10, nodes: [1, 2], tags: { highway: 'path' } },
		{ id: 11, nodes: [3, 4], tags: { highway: 'path' } },
	];
	const ref = lineKey(NPS_PUBLIC_TRAILS_URL, 42);
	const line = { layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42, name: 'Ryan Ranch Trail', queried_at: '2026-12-04', coordinates: /** @type {Array<[number, number]>} */ ([[0, 0], [30 * D, 10 * D], [60 * D, 0]]) };
	const review = { land_manager_connectors: [{ nodes: [2, 3], layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42, reason: 'NPS draws it' }] };
	const before = buildNetwork({ ways: [...ways], nodes: { ...nodes } });
	assert.equal(before.edges.length, 2, 'two pieces, no join over 10 m');
	let reads = 0;
	const built = addLandManagerConnectors(ways, nodes, review, () => {
		reads++;
		return { [ref]: line };
	});
	assert.equal(reads, 1);
	assert.ok(built);
	assert.equal(built.ways.length, 1);
	assert.deepEqual(built.unsourced, []);
	const added = ways.find((w) => w.id === built.ways[0].id);
	assert.deepEqual(added, { id: built.ways[0].id, nodes: built.ways[0].nodes, tags: { highway: 'path', name: 'Ryan Ranch Trail' } });
	for (const id of added?.nodes ?? []) assert.ok(String(id) in nodes, `node ${id} added`);
	const after = buildNetwork({ ways, nodes });
	assert.equal(after.edges.length, 1, 'one edge from 1 to 4 across the connector');
	assert.ok(after.trailM > before.trailM + 60);
});

test('a connector is left out of the scout network when an end is outside the area or its line was not fetched', () => {
	const nodes = /** @type {Record<string, { lat: number, lon: number }>} */ ({ 2: { lat: 0, lon: 0 }, 3: { lat: 0, lon: 0.0005 } });
	const conn = { nodes: [2, 3], layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42, reason: 'NPS draws it' };
	/** @type {Array<{ id: number, nodes: number[], tags?: Record<string, string> }>} */
	const ways = [];
	let reads = 0;
	const read = () => {
		reads++;
		return undefined;
	};
	assert.equal(addLandManagerConnectors(ways, nodes, undefined, read), null);
	assert.equal(addLandManagerConnectors(ways, nodes, { land_manager_connectors: [{ ...conn, nodes: [2, 99] }] }, read), null);
	assert.equal(reads, 0, 'the snapshot is not read when no connector is in the area');
	const built = addLandManagerConnectors(ways, nodes, { land_manager_connectors: [conn] }, read);
	assert.equal(built?.ways.length, 0);
	assert.match(built?.unsourced[0].why ?? '', /has no fetched line/);
	assert.deepEqual(ways, []);
	assert.deepEqual(Object.keys(nodes), ['2', '3']);
});
