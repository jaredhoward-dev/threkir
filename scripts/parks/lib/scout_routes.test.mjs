// Unit tests for the scout's route search on small synthetic networks.
// Run: node --test scripts/parks/lib/scout_routes.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { JOIN_MAX_M, pathLengthM, toPoints, traceVia } from './course_geometry.mjs';
import { BACKTRACK_MAX, LEAD_IN_MIN_M, LONG_LAP_MIN_M, backtrackShare } from './golive_gate.mjs';
import { buildNetwork } from './scout_network.mjs';
import { LEAD_IN_M, LOT_START_IN_M, LOT_TRAIL_MAX_M, MAYBE_MAX, bestLap, cell, findCycles, formatReport, lapWays, leadInProblem, lotTrailNodes, planDistance, planFromLot, planPreferringLot, rate, startParking } from './scout_routes.mjs';
import { M_PER_DEG, graph } from './scout_test_graphs.mjs';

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
	assert.throws(() => findCycles(net, 5000, { budget: 0 }), /positive whole number/);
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
	// No trail is left off the lap for a lead-in, so plan without one.
	const fiveK = planDistance(net, '5k', { leadInM: 0 });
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
	// Laps of the whole distance (no lead-in), so a 5 km ring is a 5K lap and half a 10K.
	const g = graph();
	g.ring(1, 0, 0, 1250);
	const net = buildNetwork(g);
	const fiveK = planDistance(net, '5k', { leadInM: 0 });
	assert.equal(fiveK.laps, 1);
	assert.equal(fiveK.rating, 'Build');
	near(/** @type {number} */ (fiveK.lap?.share), 0, 0.001);
	const tenK = planDistance(net, '10k', { leadInM: 0 });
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
	// The tail is the spur, so no trail is left for a lead-in: plan without one.
	const fiveK = planDistance(net, '5k', { leadInM: 0 });
	assert.equal(fiveK.rating, 'Maybe');
	near(/** @type {number} */ (fiveK.lap?.share), (5000 - 3000) / 2 / 5000, 0.001);
	const marathon = planDistance(net, 'marathon', { leadInM: 0 });
	assert.equal(marathon.lap, null);
	assert.match('why' in marathon ? marathon.why : '', /no loop fits in up to 3 laps/);
});

test("a marathon takes the gate's three laps at most, each at least its long-lap floor", () => {
	const g = graph();
	const lapM = (42195 - 2 * LEAD_IN_M) / 3;
	const ring = g.ring(1, 0, 0, lapM / 4, lapM / 4 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const pick = planDistance(buildNetwork(g), 'marathon');
	assert.equal(pick.laps, 3);
	assert.equal(pick.rating, 'Build');
	assert.ok(/** @type {number} */ (pick.lap?.lapM) >= LONG_LAP_MIN_M);
});

test("startParking puts the start where the build's cut does and measures it to the nearest public car park", () => {
	const g = graph();
	const lapM = 5000 - 2 * LEAD_IN_M;
	const ring = g.ring(1, 0, 0, lapM / 4, lapM / 4 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const net = buildNetwork(g);
	const pick = planDistance(net, '5k');
	assert.equal(pick.rating, 'Build');
	const lot = (/** @type {string} */ id, /** @type {number} */ x, /** @type {number} */ y) => ({ id, lat: y / M_PER_DEG, lng: x / M_PER_DEG, tags: { amenity: 'parking' } });
	const near = startParking(net, pick, [lot('way/1', 0, -60), lot('way/2', 0, -1000)]);
	assert.ok(near && near.lot && near.m !== null);
	assert.equal(near.lot.id, 'way/1');
	assert.ok(near.m >= 30 && near.m <= 40, `the start sits about 25 m down the 200 m spur, so about 35 m from a lot 60 m down it, not ${near.m}`);
	assert.equal(near.held, false);
	const far = startParking(net, pick, [lot('way/2', 0, -1000)]);
	assert.ok(far && far.held && far.m !== null && far.m > 900, 'over PARKING_MAX_M, the gate would hold it');
	const none = startParking(net, pick, []);
	assert.deepEqual(none && { lot: none.lot, m: none.m, held: none.held }, { lot: null, m: null, held: true });
	assert.equal(startParking(net, planDistance(net, '5k', { leadInM: 0 }), [lot('way/1', 0, -60)]), null, 'no lead-in, no start to measure');
	const report = formatReport('P', net, [pick], LEAD_IN_M, [lot('way/1', 0, -60)]);
	assert.match(report, /- start 3\d m from public car park way\/1; a race starts at a lot where the trail allows/);
	assert.match(formatReport('P', net, [pick], LEAD_IN_M, []), /no public car park in the scouted area/);
	assert.match(formatReport('P', net, [pick], LEAD_IN_M, null), /start to car park: unknown; the response holds no public car park/);
	assert.match(formatReport('P', net, [pick]), /start to car park: unknown/, 'told nothing, the report says so');
});

test('planFromLot fixes the lead-in to the lot\'s own trail, plans laps through its junction and lands the start by the lot', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, 1150, 1150 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const far = ring[Math.floor(ring.length / 2)];
	g.node(901, 1150 + 100, 1150);
	g.way([far, 901]);
	const net = buildNetwork(g);
	assert.ok(findCycles(net, 5000, { through: ring[0] }).cycles.every((c) => c.nodes.includes(ring[0])), 'through keeps loops through the node');
	assert.deepEqual(findCycles(net, 5000, { through: 900 }).cycles, [], 'a dead end lies on no loop');
	const pick = planFromLot(net, '5k', { lotNode: 900 });
	assert.ok(pick && pick.lap && pick.laps === 1);
	assert.equal(pick.rating, 'Build');
	assert.equal(pick.junction, ring[0]);
	assert.ok(Math.abs(pick.lotSpurM - 200) < 1, `the lead-in is the 200 m trail from the lot, not ${pick.lotSpurM}`);
	assert.equal(pick.lap.start, ring[0]);
	assert.deepEqual(pick.lap.leadIn?.via, [900, ring[0]], 'lead_in_via runs from the lot end to the junction');
	assert.equal(pick.lap.leadIn?.walk[0], ring[0]);
	assert.ok(pick.lap.spur && pick.lap.spur.from === far, 'the lap\'s own spur stays off the lead-in');
	const runM = (5000 - pick.lap.walkM) / 2;
	assert.ok(runM >= LEAD_IN_MIN_M && 200 - runM >= LOT_START_IN_M, `the start sits ${runM} m up the 200 m lead-in: at least ${LOT_START_IN_M} m in from the lot end, past the gate's runout`);
	const sp = startParking(net, pick, [{ id: 'way/1', lat: -200 / M_PER_DEG, lng: 0, tags: { amenity: 'parking' } }]);
	assert.ok(sp && sp.m !== null && sp.m <= 200 - runM + 1, `the start is ${sp?.m} m from the lot, within the lead-in's slack`);
	assert.equal(planFromLot(net, '5k', { lotNode: 12345 }), null, 'a node off the network plans nothing');
	const asked = planFromLot(net, '5k', { lotNode: 900, junction: far });
	assert.ok(asked && asked.junction === far && Math.abs(asked.lotSpurM - (200 + 2 * 1150)) < 1, 'a named junction fixes the lead-in to the trail that reaches it');
	assert.equal(planFromLot(net, '5k', { lotNode: 900, junction: 901 }), null, 'a dead end is no junction');
	const noLoop = graph();
	noLoop.node(1, 0, 0);
	noLoop.node(2, 300, 0);
	noLoop.way([1, 2]);
	assert.equal(planFromLot(buildNetwork(noLoop), '5k', { lotNode: 1 }), null, 'no junction a loop can use');
	const report = formatReport('P', net, [pick], LEAD_IN_M, [{ id: 'way/1', lat: -200 / M_PER_DEG, lng: 0, tags: { amenity: 'parking' } }]);
	assert.match(report, /lead_in_via: \[900,1\]/);
	assert.match(report, /start \d+ m from public car park way\/1/);
});

test('a lot start is planned into every lap count at the same distance in from the lot, and a short lead-in keeps the gate\'s minimum', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, 1150, 1150 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const far = ring[Math.floor(ring.length / 2)];
	const chain = [far];
	for (let i = 1; i <= 15; i++) {
		g.node(900 + i, 1150 + 20 * i, 1150);
		chain.push(900 + i);
	}
	g.way(chain);
	const net = buildNetwork(g);
	const two = planFromLot(net, '10k', { lotNode: 900 });
	assert.ok(two && two.lap && two.laps === 2, `two laps of the 4.6 km ring fit a 10K, not ${two?.laps}: ${two?.lap ? '' : two?.why}`);
	const runM = (10000 - 2 * two.lap.walkM) / 2;
	assert.ok(runM >= LEAD_IN_MIN_M && 200 - runM >= LOT_START_IN_M, `two laps still put the start at least ${LOT_START_IN_M} m in from the lot end, not ${200 - runM}`);
	assert.match(leadInProblem(net, { ...two.lap, walkM: 4000 }, 1, 10000) ?? '', /past its end/, 'a lap too short for its lead-in would put the start past the lot');
	const short = graph();
	const r2 = short.ring(1, 0, 0, 1150, 1150 / 4);
	short.node(900, 0, -30);
	short.way([r2[0], 900]);
	const sNet = buildNetwork(short);
	const pick = planFromLot(sNet, '5k', { lotNode: 900 });
	assert.ok(pick && pick.lap, 'a 30 m lead-in still gives a pick');
	const shortRunM = (5000 - pick.lap.walkM) / 2;
	assert.ok(shortRunM <= 30 - LEAD_IN_MIN_M + 1e-6, `the start is planned no deeper than the lead-in less the gate's ${LEAD_IN_MIN_M} m, not ${shortRunM}`);
	assert.ok(pick.rating === 'Build' ? shortRunM >= LEAD_IN_MIN_M - 1e-6 : /under the gate's 10 m/.test(pick.leadInProblem ?? ''), 'a start under the minimum is rated Drop with the reason, never Build');
});

test('a lot lap never runs its own lead-in: a loop over the lead-in\'s edges is left out of the search', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, 1150, 1150 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	g.way([900, ring[1]]);
	g.node(902, 60, -200);
	g.way([900, 902]);
	const net = buildNetwork(g);
	assert.ok(findCycles(net, 5000, { through: ring[0] }).cycles.some((c) => c.nodes.includes(900)), 'a loop through the junction runs over the lot and its trail');
	const pick = planFromLot(net, '5k', { lotNode: 900, junction: ring[0] });
	assert.ok(pick && pick.lap, 'the ring itself is a lap through the junction');
	const leadIn = new Set(pick.lap.leadIn?.edges);
	assert.ok(leadIn.size > 0 && !pick.lap.edges.some((e) => leadIn.has(e)), 'the loop leaves the lead-in\'s edges alone');
	assert.ok(!pick.lap.spur || !pick.lap.spur.edges.some((e) => leadIn.has(e)), 'so does the spur');
});

test('planPreferringLot takes a Build lot start over the free pick and names both, and keeps the free pick when no lot rates Build', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, 1150, 1150 / 4);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const far = ring[Math.floor(ring.length / 2)];
	const chain = [far];
	for (let i = 1; i <= 15; i++) {
		g.node(900 + i, 1150 + 20 * i, 1150);
		chain.push(900 + i);
	}
	g.way(chain);
	const net = buildNetwork(g);
	const lot = (/** @type {string} */ id, /** @type {number} */ x, /** @type {number} */ y) => ({ id, lat: y / M_PER_DEG, lng: x / M_PER_DEG, tags: { amenity: 'parking' } });
	const lots = [lot('way/far', 5000, 5000), lot('way/1', 0, -230), lot('way/2', 1150 + 340, 1150)];
	assert.deepEqual(lotTrailNodes(net, lots).map((t) => [t.lot.id, t.node]), [['way/1', 900], ['way/2', 915]], `lots with a trail within ${LOT_TRAIL_MAX_M} m, nearest first; a lot with none is left out`);
	const searched = [];
	const pick = planPreferringLot(net, '5k', lots, { onSearch: (e) => { if (!e.done) searched.push(e.laps); } });
	assert.equal(pick.lotStart.chosen, 'lot');
	assert.equal(pick.lotStart.lot, 'way/1');
	assert.equal(pick.rating, 'Build');
	assert.ok(pick.lap && pick.lap.leadIn && pick.lap.leadIn.via[0] === 900, 'the pick is the lot plan from the nearest lot');
	assert.equal(pick.lotStart.tried.length, 1, 'the first Build lot ends the search');
	assert.ok(pick.lotStart.free.rating !== null && typeof pick.lotStart.free.startM === 'number', 'the free pick is reported beside the lot start with its start-to-lot distance');
	assert.ok(searched.length >= 2, 'the free search and the lot search both ran');
	const report = formatReport('P', net, [pick], LEAD_IN_M, lots);
	assert.match(report, /- start at lot way\/1 \(Build\) over the free search's one \d\.\d km lap \((Build|Maybe|Drop), start \d+ m from a lot\); --no-lot skips the preference\./);
	const none = planPreferringLot(net, '5k', [lot('way/far', 5000, 5000)]);
	assert.equal(none.lotStart.chosen, 'free');
	assert.deepEqual(none.lotStart.tried, []);
	assert.equal(none.rating, none.lotStart.free.rating, 'the free pick is returned as it was');
	assert.match(formatReport('P', net, [none], LEAD_IN_M, lots), /free search kept, one \d\.\d km lap \((Build|Maybe|Drop), start \d+ m from a lot\): no lot start rates Build \(no public car park has a trail of its own into the network\)/);
	const deadEnd = graph();
	deadEnd.node(1, 0, 0);
	deadEnd.node(2, 300, 0);
	deadEnd.node(3, 600, 0);
	deadEnd.way([1, 2, 3]);
	const r = deadEnd.ring(10, 2000, 0, 1150, 1150 / 4);
	deadEnd.node(4, 2000, -200);
	deadEnd.way([r[0], 4]);
	const dNet = buildNetwork(deadEnd);
	const kept = planPreferringLot(dNet, '5k', [lot('way/dead', 0, -20)], { tries: 1 });
	assert.equal(kept.lotStart.chosen, 'free');
	assert.deepEqual(kept.lotStart.tried.map((t) => [t.lot, t.rating]), [['way/dead', null]], 'a lot on a trail that reaches no loop is tried and reported');
	assert.match(formatReport('P', dNet, [kept], LEAD_IN_M, [lot('way/dead', 0, -20)]), /way\/dead: no pick, node 1 reaches no junction a loop can use/);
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
	const picks = ['5k', 'marathon'].map((d) => planDistance(net, d, { leadInM: 0 }));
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
	const report = formatReport('Test Park', net, [planDistance(net, '5k', { leadInM: 0 })]);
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

test('a pick leaves room for a real lead-in on trail its lap does not walk, and starts its lap where the lead-in meets it', () => {
	// A ring of 5 km less the lead-in, with a 200 m tail off its third node.
	const lapM = 5000 - 2 * LEAD_IN_M;
	const g = graph();
	const ring = g.ring(1, 0, 0, lapM / 4, lapM / 4 / 5);
	g.node(900, (lapM / 4) * 0.4, -200);
	g.way([ring[2], 900]);
	const net = buildNetwork(g);
	const pick = planDistance(net, '5k');
	assert.equal(pick.rating, 'Build');
	const lap = /** @type {import('./scout_routes.mjs').Lap} */ (pick.lap);
	near(lap.lapM, lapM, 0.01);
	assert.ok(lap.leadIn);
	assert.equal(lap.leadIn.from, ring[2]);
	assert.deepEqual(lap.leadIn.via, [900, ring[2]]);
	near(lap.leadIn.m, 200);
	assert.ok(lap.leadIn.m >= 2 * LEAD_IN_M);
	// The lap now runs from the lead-in's foot, and its pins still trace it.
	assert.equal(lap.start, ring[2]);
	assert.equal(lap.walk[0], ring[2]);
	assert.equal(lap.walk[lap.walk.length - 1], ring[2]);
	assert.deepEqual(traceVia({ ways: g.ways, nodes: g.nodes, via: lap.loopVia }), lap.walk);
	assert.deepEqual(lapWays(net, lap).osmWays, [1, 2]);
	const report = formatReport('Test Park', net, [pick]);
	assert.match(report, new RegExp(`lead_in_via: \\[900,${ring[2]}\\] \\(200 m; the build's cut puts the start about ${LEAD_IN_M} m up it\\)`));
});

test('a pick with no trail off its lap for a lead-in rates Drop and says so', () => {
	const g = graph();
	g.ring(1, 0, 0, (5000 - 2 * LEAD_IN_M) / 4, (5000 - 2 * LEAD_IN_M) / 20);
	const net = buildNetwork(g);
	const pick = planDistance(net, '5k');
	assert.equal(pick.rating, 'Drop', 'the build cuts the start onto the loop, which the gate holds');
	assert.equal(pick.lap?.leadIn, null);
	assert.match('leadInProblem' in pick ? String(pick.leadInProblem) : '', /no lead-in/);
	assert.equal(cell(pick), 'one 5.0 km lap, 0% (Drop: no start clear of the lap)');
	const report = formatReport('Test Park', net, [pick]);
	assert.match(report, /no trail off the lap reaches 50 m for a lead-in/);
	assert.match(report, /Drop: no lead-in: no trail off the lap reaches far enough; the build would refuse it or the gate hold it \(lead_in\)/);
	// A lap the whole distance long is too long for the lead-in's share.
	const whole = graph();
	whole.ring(1, 0, 0, 1250);
	assert.equal(planDistance(buildNetwork(whole), '5k').lap, null);
});

test('a lead-in that runs beside its lap leaves the start within the gate\'s 10 m of it: Drop', () => {
	// The only trail off the ring leaves its corner along the south side, 5 m off it.
	const lapM = 5000 - 2 * LEAD_IN_M;
	const g = graph();
	const ring = g.ring(1, 0, 0, lapM / 4, lapM / 20);
	g.node(900, 200, -5);
	g.way([ring[0], 900]);
	const pick = planDistance(buildNetwork(g), '5k');
	assert.equal(pick.rating, 'Drop');
	assert.ok(pick.lap?.leadIn, 'a lead-in long enough was found');
	assert.match('leadInProblem' in pick ? String(pick.leadInProblem) : '', /the start would sit \d\.\d m from the lap, under the gate's 10 m/);
});

test('leadInProblem reads the start where the build cuts it: (distance - laps x lap) / 2 up the lead-in', () => {
	const lapM = 5000 - 2 * LEAD_IN_M;
	const g = graph();
	const ring = g.ring(1, 0, 0, lapM / 4, lapM / 20);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const net = buildNetwork(g);
	const lap = /** @type {import('./scout_routes.mjs').Lap} */ (planDistance(net, '5k').lap);
	assert.equal(leadInProblem(net, lap, 1, 5000), null);
	assert.match(String(leadInProblem(net, lap, 1, lap.walkM + 2 * 9)), /9\.0 m up the lead-in, under the gate's 10 m/);
	assert.match(String(leadInProblem(net, lap, 1, lap.walkM + 2 * 250)), /250\.0 m up a 200\.0 m lead-in, past its end/);
});

test('formatReport says where the build cuts the start for the lead-in it was planned with', () => {
	const g = graph();
	const ring = g.ring(1, 0, 0, (5000 - 2 * 40) / 4, (5000 - 2 * 40) / 20);
	g.node(900, 0, -200);
	g.way([ring[0], 900]);
	const net = buildNetwork(g);
	const pick = planDistance(net, '5k', { leadInM: 40 });
	assert.equal(pick.rating, 'Build');
	assert.match(formatReport('Test Park', net, [pick], 40), /\(200 m; the build's cut puts the start about 40 m up it\)/);
});

test("a lap that needs a join wider than the gate's rates Drop, and only a wider search finds it", () => {
	// A ring broken by a 12 m gap at its first corner.
	const side = (5000 - 2 * LEAD_IN_M) / 4;
	const g = graph();
	const ring = g.ring(1, 0, 0, side, side / 5);
	g.node(999, 0, 12);
	g.ways[0].nodes = [...ring, 999];
	assert.equal(planDistance(buildNetwork(g), '5k').lap, null, 'the default search joins nothing over the gate limit');
	const net = buildNetwork({ ...g, nearMissMaxM: 15 });
	const pick = planDistance(net, '5k');
	assert.equal(pick.rating, 'Drop');
	assert.ok('wideJoins' in pick);
	assert.deepEqual(pick.wideJoins, ['join-1']);
	near(/** @type {number} */ (pick.lap?.share), 0, 0.001);
	assert.match(cell(pick), new RegExp(`^one \\d\\.\\d km lap, 0% \\(Drop: join over ${JOIN_MAX_M} m\\)$`));
	assert.match(formatReport('Test Park', net, [pick]), new RegExp(`needs join-1, over the gate's ${JOIN_MAX_M} m join: unusable until the path is mapped in OSM`));
});

test('a lap that needs a wide join gives way to another lap count that needs none', () => {
	// A 10K: a one-lap 9.95 km ring needs a 12 m join; a two-lap 4.975 km ring beside it needs none.
	const g = graph();
	const big = g.ring(1, 0, 0, (10000 - 2 * LEAD_IN_M) / 4, (10000 - 2 * LEAD_IN_M) / 20);
	g.node(999, 0, 12);
	g.ways[0].nodes = [...big, 999];
	const small = g.ring(500, 5000, 0, (10000 - 2 * LEAD_IN_M) / 2 / 4, (10000 - 2 * LEAD_IN_M) / 2 / 20);
	g.node(900, 5000, -200);
	g.way([small[0], 900]);
	const net = buildNetwork({ ...g, nearMissMaxM: 15 });
	assert.ok(bestLap(net, 10000 - 2 * LEAD_IN_M).lap?.edges.some((eid) => net.edges[eid].checks.includes('join-1')), 'the one-lap search takes the joined ring');
	const pick = planDistance(net, '10k');
	assert.equal(pick.laps, 2);
	assert.equal(pick.rating, 'Build');
	assert.ok(!('wideJoins' in pick) || pick.wideJoins === undefined);
});

test('planDistance reports each lap search, its time and whether the step budget ran out, and passes the budget on', () => {
	// A ring with a chord across it, so the search has more than one way to go.
	const g = graph();
	const ring = g.ring(1, 0, 0, (10000 - 2 * LEAD_IN_M) / 2 / 4, (10000 - 2 * LEAD_IN_M) / 2 / 20);
	g.way([ring[0], ring[10]]);
	const net = buildNetwork(g);
	/** @type {any[]} */
	const events = [];
	/** @type {any[]} */
	const progress = [];
	const cache = new Map();
	planDistance(net, '10k', { cache, onSearch: (e) => events.push(e), onProgress: (p) => progress.push(p) });
	assert.deepEqual(
		events.map(({ laps, done, truncated }) => ({ laps, done, truncated })),
		[
			{ laps: 1, done: false, truncated: undefined },
			{ laps: 1, done: true, truncated: false },
			{ laps: 2, done: false, truncated: undefined },
			{ laps: 2, done: true, truncated: false },
		],
	);
	assert.ok(events.every((e) => e.distance === '10k' && e.lapM > 0));
	assert.ok(events.filter((e) => e.done).every((e) => typeof e.ms === 'number' && e.ms >= 0));
	assert.ok(progress.length > 0 && progress.every((p) => p.done <= p.of && p.steps > 0));
	// A cached lap length is not searched again.
	events.length = 0;
	planDistance(net, '10k', { cache, onSearch: (e) => events.push(e) });
	assert.equal(events.length, 0);
	// A budget of one step runs out, and says so.
	const tight = planDistance(net, '10k', { budget: 1, onSearch: (e) => events.push(e) });
	assert.equal(tight.truncated, true);
	assert.ok(events.some((e) => e.done && e.truncated));
});
