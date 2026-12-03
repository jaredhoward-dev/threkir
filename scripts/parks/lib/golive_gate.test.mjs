// The go-live gate (decisions § 2600): each machine check over a small
// synthetic course, the release it derives, and the committed catalogue's
// manifests agreeing with it.
// Run: node --test scripts/parks/lib/golive_gate.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';

import {
	BACKTRACK_MAX,
	LEAD_IN_MIN_M,
	MAX_LAPS,
	PARKING_MAX_M,
	atGradeCrossings,
	backtrackShare,
	courseEndPoints,
	gateCourse,
	gateParkJoins,
	releaseFromGate,
} from './golive_gate.mjs';
import { parseRelease } from './catalogue_release.mjs';

// A square loop ~444 m round: nodes 1-2-3-4-1, ~111 m a side, at the equator.
const D = 0.001;
const nodes = {
	1: { lat: 0, lon: 0 },
	2: { lat: 0, lon: D },
	3: { lat: D, lon: D },
	4: { lat: D, lon: 0 },
	5: { lat: -D, lon: 0 },
};
const trail = { highway: 'path', name: 'Loop Trail' };
const ways = [{ id: 10, nodes: [1, 2, 3, 4, 1], tags: trail }];
const loopSeq = [1, 2, 3, 4, 1];
const line = loopSeq.map((id) => ({ lat: nodes[/** @type {1} */ (id)].lat, lng: nodes[/** @type {1} */ (id)].lon }));
const parking = { id: 'way/1', lat: 0, lng: 0.002, m: 222, tags: { amenity: 'parking' } };
const cleanSnapshot = {
	road_crossings: { nodes: {} },
	course_ends: { ends: [{ lat: 0, lng: 0, parking: [parking], roads: [] }] },
};

/** @param {Partial<import('./golive_gate.mjs').GateInput>} over */
function input(over = {}) {
	return /** @type {import('./golive_gate.mjs').GateInput} */ ({
		shape: 'loop',
		raceDistance: null,
		laps: null,
		lapM: null,
		sequence: loopSeq,
		lapSequence: null,
		nodes,
		ways,
		line,
		review: { checked_at: '2026-11-20', source_urls: [], designated: [10], refused: {} },
		snapshot: cleanSnapshot,
		...over,
	});
}

const checks = (/** @type {import('./golive_gate.mjs').GateFailure[]} */ f) => f.map((x) => x.check);

test('a clean loop passes every check', () => {
	assert.deepEqual(gateCourse(input()), []);
});

test('missing snapshot data stages, never passes', () => {
	assert.deepEqual(checks(gateCourse(input({ snapshot: { course_ends: cleanSnapshot.course_ends } }))), ['source_data']);
	assert.deepEqual(checks(gateCourse(input({ snapshot: { road_crossings: { nodes: {} } } }))), ['source_data']);
	const moved = { ...cleanSnapshot, course_ends: { ends: [{ lat: 0.001, lng: 0.001, parking: [parking], roads: [] }] } };
	const f = gateCourse(input({ snapshot: moved }));
	assert.deepEqual(checks(f), ['source_data', 'source_data'], 'start and finish both unmatched');
	assert.match(f[0].detail, /no course_ends entry within 10 m of the start/);
});

test('a way closed on foot fails foot_access; a confirmed cycleway does not', () => {
	const closed = [{ id: 10, nodes: [1, 2, 3, 4, 1], tags: { ...trail, foot: 'no' } }];
	const f = gateCourse(input({ ways: closed }));
	assert.deepEqual(checks(f), ['foot_access']);
	assert.match(f[0].detail, /way 10 is closed to people on foot \(foot=no\)/);
	const cycleway = [{ id: 10, nodes: [1, 2, 3, 4, 1], tags: { highway: 'cycleway' } }];
	assert.deepEqual(checks(gateCourse(input({ ways: cycleway }))), ['foot_access']);
	const review = { checked_at: '2026-11-20', source_urls: [], designated: [10], refused: {}, foot_confirmed: { 10: 'shared use' } };
	assert.deepEqual(gateCourse(input({ ways: cycleway, review })), []);
});

/**
 * A road through node 2 running north-south, so the loop (1 -> 2 -> 3)
 * crosses it at grade.
 *
 * @param {Record<string, string>} tags
 * @param {Record<string, string>} [nodeTags]
 */
function crossingAt2(tags, nodeTags = {}) {
	return {
		...cleanSnapshot,
		road_crossings: {
			nodes: {
				2: {
					tags: nodeTags,
					roads: [{ id: 99, tags, arms: [{ node: 50, lat: -D, lon: D * 1.5 }, { node: 51, lat: D, lon: D * 0.5 }] }],
				},
			},
		},
	};
}

test('a motorway or trunk crossing fails; a primary fails only without a signal; a minor road passes', () => {
	const run = (/** @type {Record<string, string>} */ tags, /** @type {Record<string, string>} */ nodeTags = {}) =>
		gateCourse(input({ snapshot: crossingAt2(tags, nodeTags) }));
	assert.deepEqual(checks(run({ highway: 'trunk', name: 'Route 5' })), ['major_road_crossing']);
	assert.deepEqual(checks(run({ highway: 'motorway_link' })), ['major_road_crossing']);
	assert.deepEqual(checks(run({ highway: 'trunk', name: 'Route 5' }, { highway: 'traffic_signals' })), ['major_road_crossing']);
	const primary = run({ highway: 'primary', name: 'Main Street' });
	assert.deepEqual(checks(primary), ['major_road_crossing']);
	assert.match(primary[0].detail, /crosses Main Street \(primary\) at grade with no traffic signal/);
	assert.deepEqual(run({ highway: 'primary', name: 'Main Street' }, { highway: 'traffic_signals' }), []);
	assert.deepEqual(run({ highway: 'secondary', name: 'Side Road' }), []);
	assert.deepEqual(run({ highway: 'trunk', name: 'Route 5', bridge: 'yes' }), [], 'a road on a bridge is not at grade');
	const busMall = { highway: 'pedestrian', name: 'Bus Mall', motor_vehicle: 'no', bus: 'yes' };
	assert.deepEqual(run(busMall), [], 'a pedestrian way open to motors is never a major road');
	assert.deepEqual(
		atGradeCrossings(loopSeq, nodes, ways, crossingAt2(busMall).road_crossings.nodes),
		[{ node: 2, name: 'Bus Mall', signal: false, highway: 'pedestrian' }],
		'the gate does read it as a crossing, of the pedestrian class',
	);
});

test('a crossing across a trail_review join is caught once, not hidden by the join', () => {
	// Two trail dead ends on two nodes of a trunk road 4 m apart (A west side, B north of it),
	// joined across the road, as Shenandoah's Skyline Drive crossing at Big Meadows.
	const A = 60;
	const B = 61;
	const joined = { ...nodes, [A]: { lat: 0, lon: D * 0.5 }, [B]: { lat: 0.00004, lon: D * 0.5 } };
	const seq = [1, A, B, 2, 3, 4, 1];
	/** @type {import('./course_geometry.mjs').SnapshotWay[]} */
	const joinedWays = [
		{ id: 11, nodes: [1, A], tags: trail },
		{ id: 12, nodes: [B, 2, 3, 4, 1], tags: trail },
		{ id: -1, nodes: [A, B], tags: {}, join: /** @type {true} */ (true) },
	];
	const road = { highway: 'trunk', name: 'Route 5' };
	const snapshot = {
		...cleanSnapshot,
		road_crossings: {
			nodes: {
				[A]: { tags: {}, roads: [{ id: 99, tags: road, arms: [{ node: B, lat: 0.00004, lon: D * 0.5 }, { node: 70, lat: -D, lon: D * 0.5 }] }] },
				[B]: { tags: {}, roads: [{ id: 99, tags: road, arms: [{ node: A, lat: 0, lon: D * 0.5 }, { node: 71, lat: D, lon: D * 0.5 }] }] },
			},
		},
	};
	const got = gateCourse(
		input({
			sequence: seq,
			nodes: joined,
			ways: joinedWays,
			line: seq.map((id) => ({ lat: joined[/** @type {1} */ (id)].lat, lng: joined[/** @type {1} */ (id)].lon })),
			review: { checked_at: '2026-11-29', source_urls: [], designated: [11, 12], refused: {} },
			snapshot,
		}),
	);
	assert.deepEqual(checks(got), ['major_road_crossing']);
	assert.equal(got[0].detail, 'crosses Route 5 (trunk) at grade');
});

test('road connectors: one stretch over 250 m, or over 15 % of the course, fails', () => {
	// The whole loop is a road connector: 444 m of road in one go, 100 % of the course.
	const review = { checked_at: '2026-11-20', source_urls: [], designated: [], refused: {}, road_connectors: { 10: 'tour road' } };
	assert.deepEqual(checks(gateCourse(input({ review }))), ['road_connector', 'road_share']);
	// One 111 m side of road is 25 % of the loop: under the stretch cap, over the share.
	const split = [
		{ id: 10, nodes: [1, 2], tags: { highway: 'service', name: 'Tour Road' } },
		{ id: 11, nodes: [2, 3, 4, 1], tags: trail },
	];
	const one = { checked_at: '2026-11-20', source_urls: [], designated: [11], refused: {}, road_connectors: { 10: 'tour road' } };
	const f = gateCourse(input({ ways: split, review: one }));
	assert.deepEqual(checks(f), ['road_share']);
	assert.match(f[0].detail, /25 % of the course is road, over 15 %/);
});

test('backtrack: the share a lap re-runs, capped at 15 %; an out-and-back is exempt', () => {
	assert.equal(backtrackShare(loopSeq, nodes), 0);
	assert.equal(backtrackShare([1, 2, 1], nodes), 0.5);
	const spur = [1, 5, 1, 2, 3, 4, 1];
	assert.ok(Math.abs(backtrackShare(spur, nodes) - 1 / 6) < 0.01);
	assert.ok(backtrackShare(spur, nodes) > BACKTRACK_MAX);
	const spurWays = [...ways, { id: 11, nodes: [1, 5], tags: trail }];
	const spurLine = spur.map((id) => ({ lat: nodes[/** @type {1} */ (id)].lat, lng: nodes[/** @type {1} */ (id)].lon }));
	assert.deepEqual(checks(gateCourse(input({ ways: spurWays, sequence: spur, line: spurLine }))), ['backtrack']);
	const oab = [1, 2, 1];
	const oabLine = oab.map((id) => ({ lat: nodes[/** @type {1} */ (id)].lat, lng: nodes[/** @type {1} */ (id)].lon }));
	assert.deepEqual(gateCourse(input({ shape: 'out_and_back', sequence: oab, line: oabLine })), []);
});

test('laps: the owner\'s caps per distance, and a 14 km floor from the marathon up', () => {
	const race = (/** @type {string} */ d, /** @type {number} */ laps, /** @type {number} */ lapM) =>
		checks(gateCourse(input({ raceDistance: d, laps, lapM, lapSequence: loopSeq })));
	assert.deepEqual(MAX_LAPS, { '5k': 1, '10k': 2, half: 3, marathon: 3, '50k': 3, '50mi': 3, '100k': 3 });
	assert.deepEqual(race('10k', 2, 4900), []);
	assert.deepEqual(race('10k', 3, 3300), ['laps']);
	assert.deepEqual(race('half', 3, 6900), []);
	assert.deepEqual(race('half', 4, 5200), ['laps']);
	assert.deepEqual(race('marathon', 2, 20900), []);
	assert.deepEqual(race('marathon', 3, 13000), ['laps'], 'a short marathon lap');
	assert.deepEqual(race('marathon', 4, 10500), ['laps', 'laps']);
	assert.deepEqual(race('50k', 2, 24900), []);
	assert.deepEqual(race('5k', 2, 2400), ['laps']);
});

test('parking: a start needs a public car park within 800 m; a point-to-point finish too', () => {
	const far = { ...parking, m: PARKING_MAX_M + 1 };
	const snap = (/** @type {any[]} */ p) => ({ ...cleanSnapshot, course_ends: { ends: [{ lat: 0, lng: 0, parking: p, roads: [] }] } });
	assert.deepEqual(checks(gateCourse(input({ snapshot: snap([far]) }))), ['parking']);
	assert.deepEqual(checks(gateCourse(input({ snapshot: snap([]) }))), ['parking']);
	const priv = { ...parking, tags: { amenity: 'parking', access: 'private' } };
	assert.deepEqual(checks(gateCourse(input({ snapshot: snap([priv]) }))), ['parking'], 'a private lot is no lot');
	assert.deepEqual(gateCourse(input({ snapshot: snap([priv, parking]) })), []);
	const staff = { ...parking, inside: [{ id: 'relation/9', tag: 'tourism=zoo', name: 'Zoo' }] };
	assert.deepEqual(checks(gateCourse(input({ snapshot: snap([staff]) }))), ['parking'], 'a lot inside a zoo is the zoo\'s');
	assert.deepEqual(gateCourse(input({ snapshot: snap([staff, { ...parking, m: 700, inside: [] }]) })), []);

	const p2p = [1, 2, 3];
	const p2pLine = p2p.map((id) => ({ lat: nodes[/** @type {1} */ (id)].lat, lng: nodes[/** @type {1} */ (id)].lon }));
	const ends = [
		{ lat: 0, lng: 0, parking: [parking], roads: [] },
		{ lat: D, lng: D, parking: [], roads: [] },
	];
	const f = gateCourse(input({ shape: 'point_to_point', sequence: p2p, line: p2pLine, snapshot: { ...cleanSnapshot, course_ends: { ends } } }));
	assert.deepEqual(checks(f), ['parking']);
	assert.match(f[0].detail, /of the finish/);
});

test('end runout: a start whose waiting area reaches a roadway fails', () => {
	// A road running east-west 10 m south of the start, behind it as the loop sets off east.
	const behind = { id: 7, name: 'Park Road', highway: 'residential', line: [{ lat: 0, lng: -0.001 }, { lat: 0, lng: -0.0001 }] };
	const snap = { ...cleanSnapshot, course_ends: { ends: [{ lat: 0, lng: 0, parking: [parking], roads: [behind] }] } };
	const f = gateCourse(input({ snapshot: snap }));
	assert.ok(checks(f).includes('end_runout'));
	assert.match(f.find((x) => x.check === 'end_runout')?.detail ?? '', /runs out onto Park Road/);
});

test('end runout: a start whose waiting area reaches a pedestrian way open to motors fails', () => {
	const behind = { id: 8, name: null, highway: 'pedestrian', line: [{ lat: 0, lng: -0.001 }, { lat: 0, lng: -0.0001 }] };
	const snap = { ...cleanSnapshot, course_ends: { ends: [{ lat: 0, lng: 0, parking: [parking], roads: [behind] }] } };
	const f = gateCourse(input({ snapshot: snap }));
	assert.match(f.find((x) => x.check === 'end_runout')?.detail ?? '', /runs out onto an unnamed pedestrian road/);
});

test('a join wider than 10 m fails the park', () => {
	const fetched = { joins: ['1-2'], roads: [] };
	assert.deepEqual(gateParkJoins([{ nodes: [1, 2], gapM: 2.9 }], nodes, fetched), []);
	assert.deepEqual(gateParkJoins([{ nodes: [1, 2], gapM: 15 }], nodes, fetched).map((f) => f.detail), ['join 1-2 spans 15.0 m, over 10 m']);
});

test('a join a motor road runs across fails the park, named or not; one with no join_roads fetched stages on source_data', () => {
	// Nodes 1 and 2 are ~111 m apart on the equator; a drive runs north-south across the middle.
	const drive = { id: 624402327, tags: { highway: 'service' }, geometry: /** @type {Array<[number, number]>} */ ([[-0.0001, D / 2], [0.0001, D / 2]]) };
	const f = gateParkJoins([{ nodes: [1, 2], gapM: 8 }], nodes, { joins: ['1-2'], roads: [drive] });
	assert.deepEqual(f, [{ check: 'join_gap', detail: 'join 1-2 crosses an unnamed service road (way 624402327) between its nodes; map the trail\'s crossing in OSM instead' }]);
	const bridge = { ...drive, tags: { highway: 'service', bridge: 'yes' } };
	assert.deepEqual(gateParkJoins([{ nodes: [1, 2], gapM: 8 }], nodes, { joins: ['1-2'], roads: [bridge] }), [], 'a bridge passes over it');
	const footway = { ...drive, tags: { highway: 'footway' } };
	assert.deepEqual(gateParkJoins([{ nodes: [1, 2], gapM: 8 }], nodes, { joins: ['1-2'], roads: [footway] }), [], 'not a motor road');
	assert.deepEqual(checks(gateParkJoins([{ nodes: [1, 2], gapM: 8 }], nodes, undefined)), ['source_data']);
	assert.deepEqual(checks(gateParkJoins([{ nodes: [1, 2], gapM: 8 }], nodes, { joins: ['2-3'], roads: [] })), ['source_data'], 'fetched for another join');
	assert.deepEqual(gateParkJoins([], nodes, undefined), [], 'a park with no joins needs no join_roads');
});

test('lead_in: a start on the lap\'s own trail, or under LEAD_IN_MIN_M up the lead-in, fails', () => {
	// Lead-in 5 -> 1, lap 1-2-3-4-1.
	const race = { raceDistance: '5k', laps: 1, lapM: 444, lapSequence: loopSeq };
	assert.deepEqual(checks(gateCourse(input({ ...race, leadIn: { sequence: [5, 1], runM: 50 } }))), []);
	const short = gateCourse(input({ ...race, leadIn: { sequence: [5, 1], runM: LEAD_IN_MIN_M - 0.1 } }));
	assert.deepEqual(checks(short), ['lead_in']);
	assert.match(short[0].detail, /start line is 9\.9 m up the lead-in, under 10 m/);
	assert.deepEqual(checks(gateCourse(input({ ...race, leadIn: { sequence: [5, 1], runM: LEAD_IN_MIN_M } }))), [], 'the bound itself passes');
	// Frick Park's first pick: the lead-in was the loop's own closing edge.
	const onLap = gateCourse(input({ ...race, leadIn: { sequence: [4, 1], runM: 50 } }));
	assert.deepEqual(checks(onLap), ['lead_in']);
	assert.match(onLap[0].detail, /start line sits on the lap's own trail \(4-1\)/);
	// A lead-in whose far end the lap also walks (a lollipop lap re-running
	// part of the stem) is fine while the start line itself is off the lap:
	// lead-in 2 -> 1 -> 5, whose 2-1 edge the lap walks: 50 m up the 111 m
	// 5-1 edge passes, 150 m up lands on 2-1 and fails.
	assert.deepEqual(checks(gateCourse(input({ ...race, leadIn: { sequence: [2, 1, 5], runM: 50 } }))), []);
	assert.deepEqual(checks(gateCourse(input({ ...race, leadIn: { sequence: [2, 1, 5], runM: 150 } }))), ['lead_in']);
	assert.deepEqual(checks(gateCourse(input({ leadIn: null }))), [], 'a trail course has no lead-in');
});

test('the release: live when all pass, live with held courses when some fail, staged when none pass or the park fails', () => {
	assert.deepEqual(releaseFromGate([], [{ slug: 'a', failures: [] }]), { status: 'live' });
	const partial = releaseFromGate([], [
		{ slug: 'a', failures: [] },
		{ slug: 'b', failures: [{ check: 'parking', detail: 'x' }, { check: 'parking', detail: 'y' }, { check: 'laps', detail: 'z' }] },
	]);
	assert.deepEqual(partial, {
		status: 'live',
		held: [{ course: 'b', reason: 'Go-live gate failed: parking, laps. Details in the manifest gate_failures.' }],
	});
	assert.deepEqual(parseRelease(partial, 'p'), partial);
	const none = releaseFromGate([], [
		{ slug: 'a', failures: [{ check: 'source_data', detail: 'x' }] },
		{ slug: 'b', failures: [{ check: 'parking', detail: 'y' }] },
	]);
	assert.deepEqual(none, { status: 'staged', reason: 'Go-live gate failed: a: source_data; b: parking. Details in the manifest gate_failures.' });
	const parkWide = releaseFromGate([{ check: 'join_gap', detail: 'j' }], [{ slug: 'a', failures: [] }]);
	assert.equal(parkWide.status, 'staged', 'a park-wide failure holds every course');
	const many = releaseFromGate(
		[{ check: 'join_gap', detail: 'j' }],
		Array.from({ length: 40 }, (_, i) => ({ slug: `a-very-long-course-slug-${i}`, failures: [{ check: 'major_road_crossing', detail: 'x' }] })),
	);
	assert.equal(parseRelease(many, 'p').status, 'staged', 'within the 500 characters a release reason may take');
	assert.match(many.status === 'staged' ? many.reason : '', /^Go-live gate failed: park: join_gap; .*; and \d+ more\. Details/);
});

test('course ends are each distinct start and finish', () => {
	const a = { lat: 0, lng: 0 };
	const b = { lat: 0, lng: 0.01 };
	assert.deepEqual(courseEndPoints([[a, b, a], [a, b], [b, a]]), [a, b]);
});

test('every committed manifest\'s release is what its gate results derive', () => {
	const root = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'catalogue');
	for (const region of fs.readdirSync(root)) {
		for (const park of fs.readdirSync(path.join(root, region))) {
			const manifest = JSON.parse(fs.readFileSync(path.join(root, region, park, 'manifest.json'), 'utf8'));
			const courses = [...manifest.courses, ...(manifest.race_courses ?? [])].map((c) => ({ slug: c.slug, failures: c.gate_failures }));
			assert.ok(courses.every((c) => Array.isArray(c.failures)), `${park}: every course carries gate_failures`);
			assert.deepEqual(manifest.release, releaseFromGate(manifest.gate.park_failures, courses), park);
		}
	}
});

test('end runout: a road the course itself runs along at its end is not run out onto', () => {
	// The loop's first side (1 -> 2) is a service road the course walks, and its start sits on it.
	const onRoad = [
		{ id: 10, nodes: [1, 2], tags: { highway: 'service' } },
		{ id: 11, nodes: [2, 3, 4, 1], tags: trail },
	];
	const road = { id: 10, name: null, highway: 'service', line: [{ lat: 0, lng: -0.001 }, { lat: 0, lng: 0.001 }] };
	const snap = { ...cleanSnapshot, course_ends: { ends: [{ lat: 0, lng: 0, parking: [parking], roads: [road] }] } };
	const review = { checked_at: '2026-11-20', source_urls: [], designated: [10, 11], refused: {} };
	assert.ok(!checks(gateCourse(input({ ways: onRoad, review, snapshot: snap }))).includes('end_runout'));
	const other = { ...road, id: 77 };
	const snapOther = { ...cleanSnapshot, course_ends: { ends: [{ lat: 0, lng: 0, parking: [parking], roads: [other] }] } };
	assert.ok(checks(gateCourse(input({ ways: onRoad, review, snapshot: snapOther }))).includes('end_runout'));
});
