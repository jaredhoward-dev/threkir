// Unit tests for the scout's route search on small synthetic networks.
// Run: node --test scripts/parks/lib/scout_routes.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { pathLengthM, toPoints, traceVia } from './course_geometry.mjs';
import { BACKTRACK_MAX, LONG_LAP_MIN_M, backtrackShare } from './golive_gate.mjs';
import { buildNetwork } from './scout_network.mjs';
import { MAYBE_MAX, bestLap, cell, findCycles, formatReport, lapWays, planDistance, rate } from './scout_routes.mjs';
import { graph } from './scout_test_graphs.mjs';

const near = (/** @type {number} */ a, /** @type {number} */ b, tol = 1) => assert.ok(Math.abs(a - b) < tol, `${a} is not within ${tol} of ${b}`);

test("rate uses the gate's backtrack limit for Build and 30 % for Maybe", () => {
	assert.equal(rate(0), 'Build');
	assert.equal(rate(BACKTRACK_MAX), 'Build');
	assert.equal(rate(BACKTRACK_MAX + 0.001), 'Maybe');
	assert.equal(rate(MAYBE_MAX), 'Maybe');
	assert.equal(rate(MAYBE_MAX + 0.001), 'Drop');
});

test('findCycles finds each loop once, longest first, within the length asked', () => {
	// A figure eight: two 2 km rings sharing their corner node.
	const g = graph();
	const a = g.ring(100, 0, 0, 500);
	g.ring(200, 500, 0, 500);
	g.ways[1].nodes = g.ways[1].nodes.map((id) => (id === 200 ? a[2] : id));
	delete g.nodes['200'];
	const net = buildNetwork(g);
	const all = findCycles(net, 5000).cycles;
	assert.deepEqual(
		all.map((c) => Math.round(c.m)),
		[2000, 2000],
	);
	assert.deepEqual(findCycles(net, 1999).cycles, []);
	assert.equal(findCycles(net, 5000, { budget: 1 }).truncated, true);
});

test('a lap is the longest loop that fits plus a spur, and its share is what the gate measures', () => {
	// A 4.9 km ring with a 50 m spur off one corner: a 5 km lap runs the
	// spur out and back, so 50 m of 5000 is repeated.
	const g = graph();
	const ring = g.ring(1, 0, 0, 1225, 1225 / 5);
	g.node(900, -50, 0);
	g.way([ring[0], 900]);
	const net = buildNetwork(g);
	const { lap } = bestLap(net, 5000);
	assert.ok(lap);
	assert.equal(lap.shape, 'loop');
	near(lap.loopM, 4900);
	near(lap.share, 50 / 5000, 0.001);
	assert.equal(lap.spur?.from, ring[0]);
	// The same lap as a node sequence, scored by the gate's own rule.
	const sequence = [ring[0], 900, ring[0], ...ring.slice(1), ring[0]];
	near(backtrackShare(sequence, g.nodes), lap.share, 0.001);
	assert.deepEqual(lapWays(net, lap).osmWays, [1, 2]);
});

test('a spur turns partway along a trail when the trail runs on past what the lap needs', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, 1000);
	g.node(900, -1000, 0);
	g.way([ring[0], 900]);
	const { lap } = bestLap(buildNetwork(g), 5000);
	assert.ok(lap);
	near(/** @type {number} */ (lap.spur?.m), 500);
	near(lap.share, 0.1, 0.001);
});

test("a spur that runs out of new trail carries on over the loop's own, and counts that twice", () => {
	// A 4 km ring with a 320 m bypass round its first 250 m: whichever loop
	// a 5 km lap takes, the side it leaves out is the only new trail, too short
	// for the 465 to 500 m spur it needs, so the spur runs on over loop trail.
	// Before mixed spurs, the scout found no lap here at all.
	const g = graph();
	const ring = g.ring(1, 0, 0, 1000, 50);
	g.node(900, 125, -100);
	g.way([ring[0], 900, ring[5]]);
	const net = buildNetwork(g);
	const { lap } = bestLap(net, 5000);
	assert.ok(lap);
	assert.equal(lap.shape, 'loop');
	// 4320 m of distinct trail in a 5 km lap: 680 m re-run, give or take
	// the spur turning at the next node.
	near(lap.share, 680 / 5000, 0.02);
	near(backtrackShare(lap.walk, g.nodes), lap.share, 0.001);
	assert.equal(lap.walk[0], lap.walk[lap.walk.length - 1], 'the walk closes');
	assert.deepEqual(traceVia({ ways: g.ways, nodes: g.nodes, via: lap.loopVia }), lap.walk);
	const fiveK = planDistance(net, '5k');
	assert.equal(fiveK.rating, 'Build');
});

test('two loops joined by a stem beat one loop with a long spur', () => {
	const g = graph();
	const a = g.ring(100, 0, 0, 500);
	const b = g.ring(200, 800, 0, 500);
	g.node(300, 650, 0);
	g.way([a[2], 300, b[0]]);
	const net = buildNetwork(g);
	const { lap } = bestLap(net, 4600);
	assert.ok(lap);
	assert.equal(lap.shape, 'two_loops');
	near(lap.loopM, 4000);
	near(lap.share, 300 / 4600, 0.001);
});

test('planDistance keeps the fewest laps that rate Build', () => {
	const g = graph();
	g.ring(1, 0, 0, 1250);
	const net = buildNetwork(g);
	const fiveK = planDistance(net, '5k');
	assert.equal(fiveK.laps, 1);
	assert.equal(fiveK.rating, 'Build');
	near(/** @type {number} */ (fiveK.lap?.share), 0, 0.001);
	const tenK = planDistance(net, '10k');
	assert.equal(tenK.laps, 2);
	assert.equal(tenK.rating, 'Build');
	assert.equal(cell(fiveK), 'one 5.0 km lap, 0% (Build)');
	assert.equal(cell(tenK), '2 × 5.0 km, 0% (Build)');
});

test('planDistance falls back to the lap count with the least backtracking', () => {
	// A 3 km ring with a long tail: a 5K must run 1 km out and back (20 %).
	const g = graph();
	const ring = g.ring(1, 0, 0, 750);
	g.node(900, -3000, 0);
	g.way([ring[0], 900]);
	const net = buildNetwork(g);
	const fiveK = planDistance(net, '5k');
	assert.equal(fiveK.rating, 'Maybe');
	near(/** @type {number} */ (fiveK.lap?.share), 0.2, 0.001);
	const marathon = planDistance(net, 'marathon');
	assert.equal(marathon.lap, null);
	assert.match('why' in marathon ? marathon.why : '', /no loop fits in up to 3 laps/);
});

test("a marathon takes the gate's three laps at most, each at least its long-lap floor", () => {
	const g = graph();
	g.ring(1, 0, 0, 42195 / 3 / 4, 42195 / 3 / 4 / 4);
	const pick = planDistance(buildNetwork(g), 'marathon');
	assert.equal(pick.laps, 3);
	assert.equal(pick.rating, 'Build');
	assert.ok(/** @type {number} */ (pick.lap?.lapM) >= LONG_LAP_MIN_M);
});

test('a network with no loop gives no pick', () => {
	const g = graph();
	g.node(1, 0, 0);
	g.node(2, 5000, 0);
	g.way([1, 2]);
	const pick = planDistance(buildNetwork(g), '5k');
	assert.equal(pick.lap, null);
	assert.equal(cell(pick), '–');
});

test('formatReport prints the table row, the ways of each pick and the checks it uses', () => {
	// Two rings 8 m apart at one corner: the scout joins them and flags it.
	const g = graph();
	g.ring(100, 0, 0, 625, 625 / 2);
	g.node(900, 633, 0);
	g.node(901, 633, 625);
	g.node(902, 633 + 625, 625);
	g.node(903, 633 + 625, 0);
	g.way([900, 903, 902, 901]);
	const net = buildNetwork(g);
	assert.equal(net.checks.length, 2);
	const picks = ['5k', 'marathon'].map((d) => planDistance(net, d));
	const report = formatReport('Test Park', net, picks);
	assert.match(report, /\| Test Park \| one 5\.0 km lap, 12% \(Build\) \| – \| – \| – \|/);
	assert.match(report, /osm_ways: \[1,2\]/);
	assert.match(report, /join-1: nodes \d+-\d+: near-miss junction 8\.0 m wide/);
	assert.match(report, /\*\*marathon\*\*: no loop fits in up to 3 laps/);
});

test('formatReport lists a picked pedestrian way open to motor traffic apart from foot access to confirm', () => {
	const g = graph();
	g.ring(1, 0, 0, 1250, 250, { highway: 'pedestrian', motor_vehicle: 'bus' });
	const net = buildNetwork(g);
	const report = formatReport('Test Park', net, [planDistance(net, '5k')]);
	assert.match(
		report,
		/Pedestrian ways open to motor traffic \(the build refuses each as designated\):\n\n- way 1: highway=pedestrian open to motor traffic \(motor_vehicle=bus\): a trail_review\.road_connectors entry, or refuse it/,
	);
	assert.doesNotMatch(report, /Foot access to confirm/);
});

test("a lap's loop_via pins trace back to its walk with the build's own tracer", () => {
	// One ring with a long tail (a spur turning mid-way), and two rings on a stem.
	const spurNet = graph();
	const ring = spurNet.ring(1, 0, 0, 1000);
	spurNet.node(900, -500, 0);
	spurNet.node(901, -1000, 0);
	spurNet.way([ring[0], 900, 901]);
	const pair = graph();
	const a = pair.ring(100, 0, 0, 500);
	const b = pair.ring(200, 800, 0, 500);
	pair.node(300, 650, 0);
	pair.way([a[2], 300, b[0]]);
	for (const [g, lapM, shape] of /** @type {const} */ ([
		[spurNet, 5000, 'loop'],
		[pair, 4600, 'two_loops'],
	])) {
		const { lap } = bestLap(buildNetwork(g), lapM);
		assert.ok(lap);
		assert.equal(lap.shape, shape);
		assert.equal(lap.walk[0], lap.walk[lap.walk.length - 1], 'the walk closes');
		assert.ok(lap.loopVia.length < lap.walk.length, 'pins are fewer than the walk');
		const traced = traceVia({ ways: g.ways, nodes: g.nodes, via: lap.loopVia });
		assert.deepEqual(traced, lap.walk);
		near(pathLengthM(toPoints(traced, g.nodes)), lap.walkM);
		near(lap.walkM, lapM);
	}
});
