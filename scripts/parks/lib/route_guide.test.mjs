// Unit tests for the route guide generator (issue #1344).
// Run: node --test scripts/parks/lib/route_guide.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

import { haversineM } from './course_geometry.mjs';

import {
	CLIMB_MIN_GAIN_M,
	MAX_GETTING_THERE_LENGTH,
	STEP_KINDS,
	TURNAROUND_MIN_M,
	bearingDeg,
	buildRouteGuide,
	climbOnCourse,
	climbs,
	loopLandmark,
	pointInRing,
	rotationOf,
	routeGuideRefusal,
	surfaceClass,
	turnAt,
	wayKind,
} from './route_guide.mjs';

// A square of ~111 m sides at the equator: 1 SW, 2 SE, 3 NE, 4 NW. Walked
// 1-2-3-4-1 it runs east, north, west, south: counterclockwise.
const nodes = {
	1: { lat: 0, lon: 0, ele: 10 },
	2: { lat: 0, lon: 0.001, ele: 10 },
	3: { lat: 0.001, lon: 0.001, ele: 30 },
	4: { lat: 0.001, lon: 0, ele: 10 },
	5: { lat: 0.0005, lon: 0.001, ele: 20 },
};
const alpha = { id: 10, nodes: [1, 2, 5, 3], tags: { highway: 'path', name: 'Alpha Trail', surface: 'gravel' } };
const beta = { id: 11, nodes: [3, 4, 1], tags: { highway: 'path', name: 'Beta Trail', surface: 'asphalt' } };
const square = [1, 2, 5, 3, 4, 1];

/** @param {Partial<import('./route_guide.mjs').GuideInput>} over */
function guide(over = {}) {
	return buildRouteGuide({
		sequence: square,
		nodes,
		ways: [alpha, beta],
		allWays: [alpha, beta],
		lengthM: 444.8,
		checkpointAtM: [222.4],
		lang: 'en',
		...over,
	});
}

test('bearingDeg reads clockwise from north', () => {
	assert.equal(Math.round(bearingDeg({ lat: 0, lng: 0 }, { lat: 0.001, lng: 0 })), 0);
	assert.equal(Math.round(bearingDeg({ lat: 0, lng: 0 }, { lat: 0, lng: 0.001 })), 90);
	assert.equal(Math.round(bearingDeg({ lat: 0, lng: 0 }, { lat: -0.001, lng: 0 })), 180);
	assert.equal(Math.round(bearingDeg({ lat: 0, lng: 0 }, { lat: 0, lng: -0.001 })), 270);
});

test('turnAt tells left, right and straight', () => {
	const pts = (/** @type {number[][]} */ xs) => xs.map(([lat, lng]) => ({ lat, lng }));
	const cum = [0, 111, 222];
	// East then north is a left turn; east then south a right; east then east straight.
	assert.equal(turnAt(pts([[0, 0], [0, 0.001], [0.001, 0.001]]), cum, 1), 'left');
	assert.equal(turnAt(pts([[0, 0], [0, 0.001], [-0.001, 0.001]]), cum, 1), 'right');
	assert.equal(turnAt(pts([[0, 0], [0, 0.001], [0.0001, 0.002]]), cum, 1), 'straight');
	assert.equal(turnAt(pts([[0, 0], [0, 0.001], [0.001, 0.001]]), cum, 0), 'straight', 'no line before the first point');
});

test('surfaceClass maps OSM surface tags and says nothing for an untagged way', () => {
	assert.equal(surfaceClass({ surface: 'asphalt' }), 'paved');
	assert.equal(surfaceClass({ surface: 'compacted' }), 'gravel');
	assert.equal(surfaceClass({ surface: 'ground' }), 'dirt');
	assert.equal(surfaceClass({ surface: 'unpaved' }), 'unpaved');
	assert.equal(surfaceClass({ surface: 'wood' }), 'boardwalk');
	assert.equal(surfaceClass({}), null);
	assert.equal(surfaceClass({ surface: 'grass' }), null);
});

test('wayKind reads a track as a fire road and a service way as a road', () => {
	assert.equal(wayKind({ highway: 'track' }), 'fire_road');
	assert.equal(wayKind({ highway: 'service' }), 'road');
	assert.equal(wayKind({ highway: 'footway' }), 'path');
	assert.equal(wayKind({}), 'path');
	assert.equal(wayKind({ highway: 'pedestrian' }), 'path', 'a car-free drive');
	assert.equal(wayKind({ highway: 'pedestrian', motor_vehicle: 'delivery' }), 'road');
	assert.equal(wayKind({ highway: 'service', motor_vehicle: 'no' }), 'path', 'a car-free park drive');
	assert.equal(wayKind({ highway: 'service', access: 'private' }), 'path', 'a private drive: authorised vehicles only');
	assert.equal(wayKind({ highway: 'service', access: 'private', motor_vehicle: 'destination' }), 'road');
});

test('rotationOf and pointInRing', () => {
	const ccw = square.map((n) => ({ lat: nodes[/** @type {1} */ (n)].lat, lng: nodes[/** @type {1} */ (n)].lon }));
	assert.equal(rotationOf(ccw), 'counterclockwise');
	assert.equal(rotationOf([...ccw].reverse()), 'clockwise');
	assert.equal(pointInRing({ lat: 0.0005, lng: 0.0005 }, ccw), true);
	assert.equal(pointInRing({ lat: 0.002, lng: 0.0005 }, ccw), false);
});

test('loopLandmark names only a named water feature wholly inside the loop', () => {
	const ring = square.map((n) => ({ lat: nodes[/** @type {1} */ (n)].lat, lng: nodes[/** @type {1} */ (n)].lon }));
	const pond = [
		{ lat: 0.0004, lon: 0.0004 },
		{ lat: 0.0004, lon: 0.0006 },
		{ lat: 0.0006, lon: 0.0005 },
	];
	assert.deepEqual(loopLandmark(ring, 'counterclockwise', [{ name: 'Mill Pond', ring: pond }]), {
		keep_on: 'left',
		landmark: 'Mill Pond',
	});
	assert.deepEqual(loopLandmark(ring, 'clockwise', [{ name: 'Mill Pond', ring: pond }]), {
		keep_on: 'right',
		landmark: 'Mill Pond',
	});
	assert.equal(loopLandmark(ring, 'clockwise', [{ ring: pond }]), null, 'an unnamed pond is no landmark');
	const straddling = [...pond, { lat: 0.002, lon: 0.0005 }];
	assert.equal(loopLandmark(ring, 'clockwise', [{ name: 'Big Lake', ring: straddling }]), null);
	assert.equal(loopLandmark(ring, 'clockwise', []), null);
});

test('climbs keeps a rise over the threshold and drops a small one', () => {
	const pts = [{ ele: 10 }, { ele: 20 }, { ele: 30 }, { ele: 28 }, { ele: 33 }, { ele: 10 }, { ele: 16 }, { ele: 10 }];
	const cum = [0, 100, 200, 250, 300, 500, 600, 700];
	// 10 -> 33 is one climb (the 2 m dip is inside the band); 10 -> 16 is too small.
	assert.deepEqual(climbs(pts, cum), [{ from: 0, to: 4, gainM: 23 }]);
	// The same gain spread too thin is a drag, not a climb.
	assert.deepEqual(climbs([{ ele: 0 }, { ele: CLIMB_MIN_GAIN_M }], [0, 10_000]), []);
	assert.deepEqual(climbs([{ ele: null }, { ele: 5 }], [0, 10]), []);
});

test('a two-trail loop reads start, direction, junction, surface, climb, checkpoint, finish in order', () => {
	const g = guide();
	assert.equal(g.version, 1);
	assert.equal(g.lang, 'en');
	assert.deepEqual(
		g.steps.map((s) => s.kind),
		['start', 'direction', 'climb', 'junction', 'surface', 'checkpoint', 'finish'],
	);
	assert.deepEqual(g.steps[0], { kind: 'start', at_m: 0, name: 'Alpha Trail' });
	assert.deepEqual(g.steps[1], { kind: 'direction', at_m: 0, rotation: 'counterclockwise' });
	const junction = g.steps.find((s) => s.kind === 'junction');
	assert.deepEqual(junction, { kind: 'junction', turn: 'left', name: 'Beta Trail', at_m: 222 });
	assert.deepEqual(g.steps.find((s) => s.kind === 'surface'), { kind: 'surface', surface: 'paved', at_m: 222 });
	assert.deepEqual(g.steps.find((s) => s.kind === 'climb'), { kind: 'climb', gain_m: 20, length_m: 110, at_m: 111 });
	assert.deepEqual(g.steps.find((s) => s.kind === 'checkpoint'), { kind: 'checkpoint', at_m: 222, order: 1, of: 1 });
	assert.deepEqual(g.steps.at(-1), { kind: 'finish', at_m: 445 });
	for (const s of g.steps) assert.ok(STEP_KINDS.includes(s.kind));
});

test('the same inputs give the same guide, byte for byte', () => {
	assert.equal(JSON.stringify(guide()), JSON.stringify(guide()));
});

test('a trail that changes only its letter case is one trail', () => {
	const g = guide({ ways: [alpha, { ...beta, tags: { ...beta.tags, name: 'ALPHA trail' } }] });
	assert.equal(g.steps.filter((s) => s.kind === 'junction').length, 0);
});

test('a short unnamed bridge inside one trail is a crossing, not two junctions', () => {
	const bridge = { id: 12, nodes: [2, 5], tags: { highway: 'footway', bridge: 'yes' } };
	const n2 = { ...nodes, 5: { lat: 0.0002, lon: 0.001, ele: 12 } };
	const alphaSplit = { ...alpha, nodes: [1, 2] };
	const alphaRest = { ...alpha, id: 13, nodes: [5, 3] };
	const g = guide({ nodes: n2, ways: [alphaSplit, bridge, alphaRest, beta], allWays: [alphaSplit, bridge, alphaRest, beta] });
	const junctions = g.steps.filter((s) => s.kind === 'junction');
	assert.deepEqual(junctions.map((s) => s.name), ['Beta Trail']);
	assert.deepEqual(
		g.steps.filter((s) => s.kind === 'crossing'),
		[{ kind: 'crossing', crossing: 'bridge', at_m: 111 }],
	);
});

test('a way the land manager lists as a ford is a ford, even where OSM draws a bridge', () => {
	// Sweet Run's Butterfly Alley: OSM tags a bridge, DCR's map shows a wet crossing.
	const bridge = { id: 12, nodes: [2, 5], tags: { highway: 'path', bridge: 'yes', layer: '1' } };
	const n2 = { ...nodes, 5: { lat: 0.0002, lon: 0.001, ele: 12 } };
	const alphaSplit = { ...alpha, nodes: [1, 2] };
	const alphaRest = { ...alpha, id: 13, nodes: [5, 3] };
	const pieces = [alphaSplit, bridge, alphaRest, beta];
	const crossingsOf = (/** @type {number[] | undefined} */ fords) =>
		guide({ nodes: n2, ways: pieces, allWays: pieces, fords }).steps.filter((s) => s.kind === 'crossing');
	assert.deepEqual(crossingsOf(undefined), [{ kind: 'crossing', crossing: 'bridge', at_m: 111 }]);
	assert.deepEqual(crossingsOf([12]), [{ kind: 'crossing', crossing: 'ford', at_m: 111 }]);
	assert.deepEqual(crossingsOf([11]), [{ kind: 'crossing', crossing: 'bridge', at_m: 111 }], 'only the listed way');
	// A listed way OSM marks as neither says the trail crosses water, not where: no step is placed.
	assert.deepEqual(guide({ fords: [11] }), guide());
});

test('a listed ford way is a ford crossing where its walked line crosses a waterway', () => {
	// Shenandoah's Jeremys Run Trail: listed as a ford, untagged in OSM, crossing the run (decisions § 2664).
	const stream = { id: 900, waterway: 'stream', name: 'Jeremys Run', line: [{ lat: 0.0015, lon: 0.0005 }, { lat: 0.0005, lon: 0.0005 }] };
	const crossingsOf = (/** @type {Partial<import('./route_guide.mjs').GuideInput>} */ over) =>
		guide(over).steps.filter((s) => s.kind === 'crossing');
	const atM = Math.round(222.4 + haversineM({ lat: 0.001, lng: 0.001 }, { lat: 0.001, lng: 0.0005 }));
	assert.deepEqual(crossingsOf({ fords: [11], waterways: [stream] }), [{ kind: 'crossing', crossing: 'ford', at_m: atM }]);
	// Not listed: a stream under an unlisted way says nothing (OSM may have a culvert or bridge it does not draw).
	assert.deepEqual(guide({ waterways: [stream] }), guide());
	// Listed, but no waterway crosses its walked line: nothing is placed.
	const elsewhere = { ...stream, line: [{ lat: 0.0005, lon: 0.0005 }, { lat: 0.0004, lon: 0.0006 }] };
	assert.deepEqual(guide({ fords: [11], waterways: [elsewhere] }), guide());
	assert.deepEqual(guide({ fords: [11], waterways: [] }), guide());
});

test('a stream crossed inside a trail_review join gap is no ford, though the join reads as the listed way', () => {
	// Beta split at a near-miss junction: 3-4, a 5.5 m join 4-6, then 6-1.
	const n2 = { ...nodes, 6: { lat: 0.00095, lon: 0, ele: 10 } };
	const beta1 = { ...beta, nodes: [3, 4] };
	const beta2 = { ...beta, id: 14, nodes: [6, 1] };
	const join = { id: -1, nodes: [4, 6], tags: {}, join: /** @type {true} */ (true) };
	const pieces = [alpha, beta1, join, beta2];
	const over = { nodes: n2, sequence: [1, 2, 5, 3, 4, 6, 1], ways: pieces, allWays: [alpha, beta1, beta2], fords: [11, 14] };
	const inGap = { id: 902, waterway: 'stream', line: [{ lat: 0.000975, lon: -0.0005 }, { lat: 0.000975, lon: 0.0005 }] };
	const fordsOf = (/** @type {any} */ w) => guide({ ...over, waterways: [w] }).steps.filter((s) => s.crossing === 'ford');
	assert.deepEqual(fordsOf(inGap), []);
	// The same stream across the listed way itself is a ford.
	const onTrail = { ...inGap, line: [{ lat: 0.0015, lon: 0.0005 }, { lat: 0.0005, lon: 0.0005 }] };
	assert.equal(fordsOf(onTrail).length, 1);
});

test('a stream crossed on the lead-in is a ford on the way out and on the way back, as well as one on the lap', () => {
	// A 55.6 m lead-in from node 6 south of the square, run out and back round one lap.
	const n2 = { ...nodes, 6: { lat: -0.0005, lon: 0, ele: 10 } };
	const lead = { id: 15, nodes: [6, 1], tags: { highway: 'path', name: 'Gamma Trail' } };
	const pieces = [alpha, beta, lead];
	const leadM = haversineM({ lat: -0.0005, lng: 0 }, { lat: 0, lng: 0 });
	const g = guide({
		nodes: n2,
		sequence: [6, 1, 2, 5, 3, 4, 1, 6],
		ways: pieces,
		allWays: pieces,
		lengthM: 444.8 + 2 * leadM,
		checkpointAtM: [],
		laps: { count: 1, firstStartM: leadM, lapM: 444.8 },
		fords: [11, 15],
		waterways: [
			{ id: 903, waterway: 'stream', intermittent: true, line: [{ lat: -0.00025, lon: -0.0005 }, { lat: -0.00025, lon: 0.0005 }] },
			{ id: 904, waterway: 'stream', line: [{ lat: 0.0015, lon: 0.0005 }, { lat: 0.0005, lon: 0.0005 }] },
		],
	});
	const onLap = leadM + 222.4 + haversineM({ lat: 0.001, lng: 0.001 }, { lat: 0.001, lng: 0.0005 });
	assert.deepEqual(
		g.steps.filter((s) => s.crossing === 'ford').map((s) => s.at_m),
		[Math.round(leadM / 2), Math.round(onLap), Math.round(444.8 + 1.5 * leadM)],
	);
});

test('a listed ford OSM already tags is not doubled by a waterway crossing', () => {
	const bridge = { id: 12, nodes: [2, 5], tags: { highway: 'path', bridge: 'yes', layer: '1' } };
	const n2 = { ...nodes, 5: { lat: 0.0002, lon: 0.001, ele: 12 } };
	const pieces = [{ ...alpha, nodes: [1, 2] }, bridge, { ...alpha, id: 13, nodes: [5, 3] }, beta];
	const stream = { id: 901, waterway: 'stream', line: [{ lat: 0.0001, lon: 0.0009 }, { lat: 0.0001, lon: 0.0011 }] };
	assert.deepEqual(
		guide({ nodes: n2, ways: pieces, allWays: pieces, fords: [12], waterways: [stream] }).steps.filter((s) => s.kind === 'crossing'),
		[{ kind: 'crossing', crossing: 'ford', at_m: 111 }],
	);
});

test('a ford is a ford crossing', () => {
	const ford = { ...beta, tags: { highway: 'track', ford: 'yes' } };
	const g = guide({ ways: [alpha, ford], allWays: [alpha, ford] });
	assert.deepEqual(
		g.steps.filter((s) => s.kind === 'crossing').map((s) => s.crossing),
		['ford'],
	);
	assert.deepEqual(g.steps.find((s) => s.kind === 'junction'), { kind: 'junction', turn: 'left', way: 'fire_road', at_m: 222 });
});

test('a turn between two unnamed ways is a junction only where the trail branches', () => {
	const a = { id: 20, nodes: [1, 2, 5, 3], tags: { highway: 'track' } };
	const b = { id: 21, nodes: [3, 4, 1], tags: { highway: 'track' } };
	assert.equal(
		guide({ ways: [a, b], allWays: [a, b] }).steps.filter((s) => s.kind === 'junction').length,
		0,
		'no branch at node 3: an OSM split, not a junction',
	);
	const spur = { id: 22, nodes: [3, 99], tags: { highway: 'path' } };
	const withSpur = guide({ ways: [a, b], allWays: [a, b, spur] });
	assert.deepEqual(withSpur.steps.find((s) => s.kind === 'junction'), {
		kind: 'junction',
		turn: 'left',
		way: 'fire_road',
		at_m: 222,
	});
	assert.deepEqual(withSpur.steps[0], { kind: 'start', at_m: 0, way: 'fire_road' });
});

test('laps 2..N keep only the lap marker, the checkpoints and what differs from lap 1', () => {
	const twice = [1, 2, 5, 3, 4, 1, 2, 5, 3, 4, 1];
	const g = guide({
		sequence: twice,
		lengthM: 889.6,
		checkpointAtM: [889.6 / 3, (889.6 * 2) / 3],
		laps: { count: 2, firstStartM: 0, lapM: 444.8 },
	});
	const kinds = g.steps.map((s) => `${s.kind}@${s.at_m}`);
	assert.deepEqual(kinds, [
		'start@0',
		'direction@0',
		'climb@111',
		'junction@222',
		'surface@222',
		'checkpoint@297',
		'lap@445',
		'junction@445',
		'surface@445',
		'checkpoint@593',
		'finish@890',
	]);
	assert.deepEqual(g.steps.find((s) => s.kind === 'lap'), { kind: 'lap', at_m: 445, lap: 2, of: 2 });
});

test('offsetM and lengthM cut the guide to the published course', () => {
	const g = guide({ offsetM: 150, lengthM: 200, checkpointAtM: [] });
	assert.deepEqual(
		g.steps.map((s) => `${s.kind}@${s.at_m}`),
		['start@0', 'direction@0', 'climb@0', 'junction@72', 'surface@72', 'finish@200'],
	);
	assert.deepEqual(g.steps[0], { kind: 'start', at_m: 0, name: 'Alpha Trail' });
});

test('a climb that begins on the lead-in is given from the start line, measured from there', () => {
	// The climb runs node 2 (111 m, 10 m) to node 3 (222 m, 30 m). From a line
	// at 150 m the runner climbs from about 17 m to 30 m over 72 m.
	const g = guide({ offsetM: 150, lengthM: 200, checkpointAtM: [] });
	assert.deepEqual(g.steps.find((s) => s.kind === 'climb'), { kind: 'climb', gain_m: 13, length_m: 70, at_m: 0 });
	// From 170 m only about 9 m of it is left: under the threshold, so no step.
	const late = guide({ offsetM: 170, lengthM: 200, checkpointAtM: [] });
	assert.equal(late.steps.filter((s) => s.kind === 'climb').length, 0);
	// A line past the top leaves nothing to climb.
	const past = guide({ offsetM: 230, lengthM: 200, checkpointAtM: [] });
	assert.equal(past.steps.filter((s) => s.kind === 'climb').length, 0);
});

test('climbOnCourse keeps a climb on the course as found and cuts one across either line', () => {
	const pts = [{ ele: 0 }, { ele: null }, { ele: 10 }, { ele: 40 }];
	const cum = [0, 50, 100, 400];
	const found = { from: 0, to: 3, gainM: 40 };
	assert.deepEqual(climbOnCourse(pts, cum, found, 0), { atM: 0, gainM: 40, lengthM: 400 });
	assert.deepEqual(climbOnCourse(pts, cum, found, 0, 400), { atM: 0, gainM: 40, lengthM: 400 });
	// The line falls between node 0 and node 2 (node 1 has no elevation): 5 m there.
	assert.deepEqual(climbOnCourse(pts, cum, found, 50), { atM: 50, gainM: 35, lengthM: 350 });
	assert.equal(climbOnCourse(pts, cum, found, 400), null, 'over by the line');
	assert.equal(climbOnCourse(pts, cum, found, 390), null, 'what is left is too small');
	// A finish at 250 m sits halfway up the last leg: 25 m there.
	assert.deepEqual(climbOnCourse(pts, cum, found, 0, 250), { atM: 0, gainM: 25, lengthM: 250 });
	assert.deepEqual(climbOnCourse(pts, cum, found, 50, 250), { atM: 50, gainM: 20, lengthM: 200 });
	assert.equal(climbOnCourse(pts, cum, found, 0, 20), null, 'what is run before the finish is too small');
	assert.equal(climbOnCourse(pts, cum, found, -100, 0), null, 'begins at the finish');
});

test('a climb that tops out past the finish is given to the finish line, measured to there', () => {
	// The climb runs node 2 (111 m, 10 m) to node 3 (222 m, 30 m). A finish at
	// 200 m leaves about 16 m over 89 m of it on the course.
	const g = guide({ lengthM: 200, checkpointAtM: [] });
	assert.deepEqual(g.steps.find((s) => s.kind === 'climb'), { kind: 'climb', gain_m: 16, length_m: 90, at_m: 111 });
	// A finish at 150 m leaves about 7 m: under the threshold, so no step.
	const early = guide({ lengthM: 150, checkpointAtM: [] });
	assert.equal(early.steps.filter((s) => s.kind === 'climb').length, 0);
});

test('getting_there is carried trimmed, and refused when too long', () => {
	assert.equal(guide({ gettingThere: '  Park by the lake.  ' }).getting_there, 'Park by the lake.');
	assert.equal('getting_there' in guide({ gettingThere: '   ' }), false);
	assert.throws(() => guide({ gettingThere: 'x'.repeat(MAX_GETTING_THERE_LENGTH + 1) }), /getting_there/);
});

test('every committed manifest carries a guide that starts, finishes and stays in order', () => {
	const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'catalogue');
	const manifests = fs
		.readdirSync(root)
		.flatMap((region) => fs.readdirSync(path.join(root, region)).map((park) => path.join(root, region, park, 'manifest.json')))
		.filter((f) => fs.existsSync(f));
	assert.ok(manifests.length > 0);
	for (const file of manifests) {
		const manifest = JSON.parse(fs.readFileSync(file, 'utf8'));
		for (const course of [...manifest.courses, ...(manifest.race_courses ?? [])]) {
			const steps = course.route_guide?.steps;
			assert.ok(Array.isArray(steps), `${course.slug} has no route guide`);
			assert.equal(steps[0].kind, 'start', course.slug);
			assert.equal(steps.at(-1).kind, 'finish', course.slug);
			assert.ok(Math.abs(steps.at(-1).at_m - course.distance_m) <= 1, course.slug);
			for (let i = 1; i < steps.length; i++) assert.ok(steps[i].at_m >= steps[i - 1].at_m, course.slug);
			assert.ok(course.route_guide_checked_at === null || /^\d{4}-\d{2}-\d{2}$/.test(course.route_guide_checked_at));
		}
	}
});

test('routeGuideRefusal accepts what the CHECK accepts and names what it refuses', () => {
	const ok = guide({ gettingThere: 'Park by the lake.' });
	assert.equal(routeGuideRefusal(ok), null);
	const bad = (/** @type {(g: any) => void} */ edit) => {
		const g = structuredClone(ok);
		edit(g);
		return routeGuideRefusal(g);
	};
	assert.match(String(bad((g) => (g.steps[2].kind = 'waypoint'))), /unknown kind waypoint/);
	assert.match(String(bad((g) => (g.steps[3].turn = 'uturn'))), /turn uturn/);
	assert.match(String(bad((g) => (g.steps[3].way = 'path'))), /a name or a way, not both/);
	assert.match(String(bad((g) => (g.steps[3].at_m = 1))), /in order/);
	assert.match(String(bad((g) => (g.steps[0].at_m = 5))), /in order|at 0/);
	assert.match(String(bad((g) => g.steps.pop())), /finish step/);
	assert.match(String(bad((g) => (g.steps[4].surface = 'lava'))), /surface lava/);
	assert.match(String(bad((g) => (g.steps[1].landmark = 'Lake'))), /keep_on and landmark go together/);
	assert.match(String(bad((g) => (g.lang = 'English'))), /lang/);
	assert.match(String(bad((g) => (g.notes = 'x'))), /unknown field notes/);
	assert.match(String(bad((g) => (g.getting_there = ' '))), /getting_there/);
	assert.match(String(bad((g) => (g.steps[5].of = 0))), /checkpoint order/);
	assert.equal(routeGuideRefusal([]), 'it is not an object');
});

test('every committed guide passes routeGuideRefusal', () => {
	const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'catalogue');
	for (const region of fs.readdirSync(root)) {
		for (const park of fs.readdirSync(path.join(root, region))) {
			const manifest = JSON.parse(fs.readFileSync(path.join(root, region, park, 'manifest.json'), 'utf8'));
			for (const course of [...manifest.courses, ...(manifest.race_courses ?? [])]) {
				assert.equal(routeGuideRefusal(course.route_guide), null, course.slug);
			}
		}
	}
});

test('a checkpoint step sits where the course names it, not at an even spacing', () => {
	const g = guide({ checkpointAtM: [100.4, 300] });
	assert.deepEqual(
		g.steps.filter((s) => s.kind === 'checkpoint'),
		[
			{ kind: 'checkpoint', at_m: 100, order: 1, of: 2 },
			{ kind: 'checkpoint', at_m: 300, order: 2, of: 2 },
		],
	);
});

test('a linear course gets no direction step', () => {
	const kinds = (/** @type {{ steps: { kind: string }[] }} */ g) => g.steps.map((s) => s.kind);
	assert.ok(kinds(guide()).includes('direction'));
	assert.ok(!kinds(guide({ loop: false })).includes('direction'));
	assert.equal(routeGuideRefusal(guide({ loop: false })), null);
});

test('a stretch along a road connector is a road step with its length and name', () => {
	const road = { ...beta, tags: { highway: 'service', name: 'Tour Road' } };
	const g = guide({ ways: [alpha, road], allWays: [alpha, road], roadConnectors: [11] });
	const step = g.steps.find((s) => s.kind === 'road');
	assert.deepEqual(step, { kind: 'road', at_m: 222, length_m: 222, name: 'Tour Road' });
	assert.equal(routeGuideRefusal(g), null);
	const unnamed = { ...beta, tags: { highway: 'service' } };
	const g2 = guide({ ways: [alpha, unnamed], allWays: [alpha, unnamed], roadConnectors: [11] });
	assert.deepEqual(g2.steps.find((s) => s.kind === 'road'), { kind: 'road', at_m: 222, length_m: 222 });
	assert.equal(guide({ ways: [alpha, road], allWays: [alpha, road] }).steps.some((s) => s.kind === 'road'), false);
});

test('routeGuideRefusal holds a road step to a whole length and its known fields', () => {
	const g = structuredClone(guide());
	g.steps.splice(1, 0, { kind: 'road', at_m: 0, length_m: 120 });
	assert.equal(routeGuideRefusal(g), null);
	g.steps[1].length_m = 0;
	assert.match(String(routeGuideRefusal(g)), /road needs a whole length_m/);
	g.steps[1] = { kind: 'road', at_m: 0, length_m: 120, way: 'road' };
	assert.match(String(routeGuideRefusal(g)), /unknown field way/);
});

// A straight trail east along the equator, ~22 m between nodes, crossing roads that run north-south.
const line = Object.fromEntries(
	[1, 2, 3, 4, 5, 6, 7, 8].map((id) => [id, { lat: 0, lon: (id - 1) * 0.0002, ele: 10 }]),
);
const trail = { id: 30, nodes: [1, 2, 3, 4, 5, 6, 7, 8], tags: { highway: 'path', name: 'Rail Trail' } };
/** @param {number} at node id @param {Record<string, string>} tags @param {Record<string, string>} [nodeTags] @param {number} [way] */
const roadThrough = (at, tags, nodeTags = {}, way = 900 + at) => ({
	[at]: {
		tags: nodeTags,
		roads: [
			{
				id: way,
				tags,
				arms: [
					{ node: 1000 + at, lat: 0.0003, lon: (at - 1) * 0.0002 },
					{ node: 2000 + at, lat: -0.0003, lon: (at - 1) * 0.0002 },
				],
			},
		],
	},
});
/** @param {Partial<import('./route_guide.mjs').GuideInput>} over */
const linear = (over = {}) =>
	buildRouteGuide({
		sequence: [1, 2, 3, 4, 5, 6, 7, 8],
		nodes: line,
		ways: [trail],
		allWays: [trail],
		lengthM: 155.7,
		checkpointAtM: [],
		loop: false,
		lang: 'en',
		...over,
	});
/** @param {{ steps: Array<Record<string, unknown>> }} g */
const roadCrossingSteps = (g) => g.steps.filter((s) => s.kind === 'crossing' && s.crossing === 'road');

test('a road crossed at grade is a road crossing with its name and signal', () => {
	const g = linear({
		roadCrossings: {
			...roadThrough(3, { highway: 'secondary', name: 'Hunter Mill Road' }, { highway: 'crossing', crossing: 'traffic_signals' }),
			...roadThrough(6, { highway: 'residential' }, { highway: 'crossing', crossing: 'marked' }),
		},
	});
	assert.deepEqual(roadCrossingSteps(g), [
		{ kind: 'crossing', crossing: 'road', name: 'Hunter Mill Road', signal: true, at_m: 44 },
		{ kind: 'crossing', crossing: 'road', at_m: 111 },
	]);
	assert.equal(routeGuideRefusal(g), null);
});

test('a pedestrian way open to motors crossed at grade is a road crossing; a car-free one is not', () => {
	const g = linear({ roadCrossings: { ...roadThrough(3, { highway: 'pedestrian', name: 'Market Street', motor_vehicle: 'destination' }, {}) } });
	assert.deepEqual(roadCrossingSteps(g), [{ kind: 'crossing', crossing: 'road', name: 'Market Street', at_m: 44 }]);
	const free = linear({ roadCrossings: { ...roadThrough(3, { highway: 'pedestrian', name: 'Park Drive' }, {}) } });
	assert.deepEqual(roadCrossingSteps(free), []);
});

test('a course with no road crossing data, or crossing no road, reads as it did before', () => {
	const before = linear();
	assert.deepEqual(roadCrossingSteps(before), []);
	assert.deepEqual(linear({ roadCrossings: {} }), before);
	// A road that only reaches the trail from one side is not crossed.
	const deadEnd = roadThrough(3, { highway: 'residential', name: 'Dead End Lane' });
	deadEnd[3].roads[0].arms.pop();
	assert.deepEqual(linear({ roadCrossings: deadEnd }), before);
});

test('a road on a bridge or in a tunnel, or a course on its own bridge, is not at grade', () => {
	const before = linear();
	assert.deepEqual(linear({ roadCrossings: roadThrough(3, { highway: 'primary', name: 'Route 7', bridge: 'yes' }) }), before);
	assert.deepEqual(linear({ roadCrossings: roadThrough(3, { highway: 'primary', name: 'Route 7', tunnel: 'yes' }) }), before);
	const overpass = { id: 31, nodes: [2, 3, 4], tags: { highway: 'footway', bridge: 'yes' } };
	const pieces = [{ ...trail, nodes: [1, 2] }, overpass, { ...trail, id: 32, nodes: [4, 5, 6, 7, 8] }];
	const g = linear({ ways: pieces, allWays: pieces, roadCrossings: roadThrough(3, { highway: 'primary', name: 'Route 7' }) });
	assert.deepEqual(roadCrossingSteps(g), []);
	assert.deepEqual(g.steps.filter((s) => s.kind === 'crossing').map((s) => s.crossing), ['bridge']);
	// At the end of a bridge, where the course comes back down to the road, it is at grade.
	const atEnd = linear({ ways: pieces, allWays: pieces, roadCrossings: roadThrough(4, { highway: 'primary', name: 'Route 7' }) });
	assert.deepEqual(roadCrossingSteps(atEnd).map((s) => s.name), ['Route 7']);
	// A "bridge" the land manager lists as a ford is wet, so the road it meets is crossed at grade.
	const wet = linear({ ways: pieces, allWays: pieces, fords: [31], roadCrossings: roadThrough(3, { highway: 'primary', name: 'Route 7' }) });
	assert.deepEqual(wet.steps.filter((s) => s.kind === 'crossing').map((s) => s.crossing), ['ford', 'road']);
});

test('the two carriageways of one road are one crossing; another road beside it is its own', () => {
	const dual = linear({
		roadCrossings: {
			...roadThrough(3, { highway: 'primary', name: 'Leesburg Pike' }, {}, 901),
			...roadThrough(4, { highway: 'primary', name: 'Leesburg Pike' }, { crossing: 'traffic_signals' }, 902),
		},
	});
	assert.deepEqual(roadCrossingSteps(dual), [{ kind: 'crossing', crossing: 'road', name: 'Leesburg Pike', signal: true, at_m: 44 }]);
	const two = linear({
		roadCrossings: {
			...roadThrough(3, { highway: 'primary', name: 'Leesburg Pike' }),
			...roadThrough(4, { highway: 'residential', name: 'Oak Street' }),
		},
	});
	assert.deepEqual(roadCrossingSteps(two).map((s) => s.name), ['Leesburg Pike', 'Oak Street']);
	// An unnamed turn lane beside a named road, either side of it, is part of that crossing.
	for (const [first, second] of /** @type {Record<string, string>[][]} */ ([
		[{ highway: 'tertiary_link' }, { highway: 'tertiary', name: 'Roxbury Road' }],
		[{ highway: 'tertiary', name: 'Roxbury Road' }, { highway: 'tertiary_link' }],
	])) {
		const lane = linear({ roadCrossings: { ...roadThrough(3, first), ...roadThrough(4, second, { crossing: 'traffic_signals' }) } });
		assert.deepEqual(roadCrossingSteps(lane), [{ kind: 'crossing', crossing: 'road', name: 'Roxbury Road', signal: true, at_m: 44 }]);
	}
	// Past ROAD_CROSSING_MERGE_M apart, one name is two crossings (an out-and-back crossing twice is two steps).
	const apart = linear({
		roadCrossings: {
			...roadThrough(2, { highway: 'residential', name: 'Oak Street' }),
			...roadThrough(5, { highway: 'residential', name: 'Oak Street' }),
		},
	});
	assert.equal(roadCrossingSteps(apart).length, 2);
});

test('routeGuideRefusal holds a road crossing to its fields and keeps bridges and fords bare', () => {
	const g = structuredClone(linear());
	g.steps.splice(1, 0, { kind: 'crossing', at_m: 0, crossing: 'road', name: 'Park Road', signal: true });
	assert.equal(routeGuideRefusal(g), null);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'road' };
	assert.equal(routeGuideRefusal(g), null);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'road', signal: false };
	assert.match(String(routeGuideRefusal(g)), /signal is true or left out/);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'bridge', name: 'Mill Bridge' };
	assert.match(String(routeGuideRefusal(g)), /only a road crossing carries a name or a signal/);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'ford', signal: true };
	assert.match(String(routeGuideRefusal(g)), /only a road crossing carries a name or a signal/);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'road', name: ' ' };
	assert.match(String(routeGuideRefusal(g)), /name must be/);
	g.steps[1] = { kind: 'crossing', at_m: 0, crossing: 'road', way: 'road' };
	assert.match(String(routeGuideRefusal(g)), /unknown field way/);
});

test('a road crossed across a trail_review join is one crossing, read from before the join to past it', () => {
	// The gate test's shape: two dead ends of Alpha Trail on two nodes of a trunk road 4 m
	// apart (A on the south side, B north of it), joined across the road.
	const A = 60;
	const B = 61;
	const joined = { ...nodes, [A]: { lat: 0, lon: 0.0005, ele: 10 }, [B]: { lat: 0.00004, lon: 0.0005, ele: 10 } };
	const joinWay = { id: -1, nodes: [A, B], tags: {}, join: /** @type {true} */ (true) };
	/** @type {import('./course_geometry.mjs').SnapshotWay[]} */
	const pieces = [{ ...alpha, id: 14, nodes: [1, A] }, { ...alpha, id: 15, nodes: [B, 2, 5, 3] }, joinWay, beta];
	const road = { highway: 'trunk', name: 'Route 5' };
	const roadCrossings = {
		[A]: { tags: {}, roads: [{ id: 99, tags: road, arms: [{ node: B, lat: 0.00004, lon: 0.0005 }, { node: 70, lat: -0.001, lon: 0.0005 }] }] },
		[B]: { tags: {}, roads: [{ id: 99, tags: road, arms: [{ node: A, lat: 0, lon: 0.0005 }, { node: 71, lat: 0.001, lon: 0.0005 }] }] },
	};
	const joinedGuide = (/** @type {typeof pieces} */ ways) =>
		guide({ sequence: [1, A, B, 2, 5, 3, 4, 1], nodes: joined, ways, allWays: ways, lengthM: 448.8, roadCrossings });
	const g = joinedGuide(pieces);
	assert.deepEqual(roadCrossingSteps(g), [{ kind: 'crossing', crossing: 'road', name: 'Route 5', at_m: 56 }]);
	assert.deepEqual(g.steps.filter((s) => s.kind === 'junction').map((s) => s.name), ['Beta Trail'], 'the join is no step');
	assert.equal(routeGuideRefusal(g), null);
	// Read edge by edge, without the join, the step from A to B runs along the road and the crossing vanishes.
	const plain = pieces.map((w) => (w === joinWay ? { id: w.id, nodes: w.nodes, tags: { highway: 'path', name: 'Alpha Trail' } } : w));
	assert.deepEqual(roadCrossingSteps(joinedGuide(plain)), []);
	// An unnamed lot drive crossed across a join is announced too (decisions § 2817): the runner
	// leaves the trail there, where OSM maps no path (Frick Park's Lower Frick lot drive).
	const drive = { highway: 'service' };
	const driveCrossings = Object.fromEntries(
		Object.entries(roadCrossings).map(([k, v]) => [k, { ...v, roads: v.roads.map((r) => ({ ...r, tags: drive })) }]),
	);
	const overDrive = guide({ sequence: [1, A, B, 2, 5, 3, 4, 1], nodes: joined, ways: pieces, allWays: pieces, lengthM: 448.8, roadCrossings: driveCrossings });
	assert.deepEqual(roadCrossingSteps(overDrive), [{ kind: 'crossing', crossing: 'road', at_m: 56 }]);
	// The same drive crossed on mapped trail stays unannounced, as every unnamed service road is.
	const plainDrive = guide({ sequence: [1, A, B, 2, 5, 3, 4, 1], nodes: joined, ways: plain, allWays: plain, lengthM: 448.8, roadCrossings: driveCrossings });
	assert.deepEqual(roadCrossingSteps(plainDrive), []);
});

const turnarounds = (/** @type {{ steps: Array<Record<string, unknown>> }} */ g) => g.steps.filter((s) => s.kind === 'turnaround');

test('a pure out-and-back turns where the walked sequence doubles back, naming a trail that meets it there', () => {
	const outAndBack = [1, 2, 3, 4, 5, 6, 7, 8, 7, 6, 5, 4, 3, 2, 1];
	const g = linear({ sequence: outAndBack, lengthM: 311.4 });
	assert.deepEqual(turnarounds(g), [{ kind: 'turnaround', at_m: 156 }]);
	assert.equal(routeGuideRefusal(g), null);
	// A named trail meeting the course at the turn is its landmark; the trail run on is not.
	const cross = { id: 31, nodes: [8, 9], tags: { highway: 'path', name: 'Cross Trail' } };
	const named = linear({
		sequence: outAndBack,
		lengthM: 311.4,
		nodes: { ...line, 9: { lat: 0.0002, lon: 0.0014, ele: 10 } },
		allWays: [trail, cross],
	});
	assert.deepEqual(turnarounds(named), [{ kind: 'turnaround', at_m: 156, landmark: 'Cross Trail' }]);
	assert.equal(routeGuideRefusal(named), null);
});

test('a lap with a spur turns once a lap at the spur end, written for lap 1 only', () => {
	// Node 6 sits ~111 m east of node 2, on a named spur off the square.
	const spurNodes = { ...nodes, 6: { lat: 0, lon: 0.002, ele: 10 } };
	const spur = { id: 12, nodes: [2, 6], tags: { highway: 'path', name: 'Spur Trail' } };
	const lap = [1, 2, 6, 2, 5, 3, 4, 1];
	const once = guide({ sequence: lap, nodes: spurNodes, ways: [alpha, beta, spur], allWays: [alpha, beta, spur], lengthM: 667.2, checkpointAtM: [] });
	assert.deepEqual(turnarounds(once), [{ kind: 'turnaround', at_m: 222 }]);
	assert.equal(routeGuideRefusal(once), null);
	const twice = guide({
		sequence: [...lap, ...lap.slice(1)],
		nodes: spurNodes,
		ways: [alpha, beta, spur],
		allWays: [alpha, beta, spur],
		lengthM: 1334.4,
		checkpointAtM: [],
		laps: { count: 2, firstStartM: 0, lapM: 667.2 },
	});
	assert.deepEqual(turnarounds(twice), [{ kind: 'turnaround', at_m: 222 }]);
});

test('a loop, and a few metres of trace in and out of a junction, have no turnaround', () => {
	assert.deepEqual(turnarounds(guide()), []);
	const twice = [1, 2, 5, 3, 4, 1, 2, 5, 3, 4, 1];
	assert.deepEqual(turnarounds(guide({ sequence: twice, lengthM: 889.6, laps: { count: 2, firstStartM: 0, lapM: 444.8 } })), []);
	// A 5 m stub off node 5 walked in and out is under TURNAROUND_MIN_M.
	const stubNodes = { ...nodes, 7: { lat: 0.0005, lon: 0.001045, ele: 20 } };
	const stub = { id: 13, nodes: [5, 7], tags: { highway: 'path' } };
	assert.ok(5 < TURNAROUND_MIN_M);
	const g = guide({ sequence: [1, 2, 5, 7, 5, 3, 4, 1], nodes: stubNodes, ways: [alpha, beta, stub], allWays: [alpha, beta, stub], lengthM: 454.8 });
	assert.deepEqual(turnarounds(g), []);
});

test('routeGuideRefusal holds a turnaround to an optional landmark', () => {
	const g = structuredClone(guide());
	g.steps.splice(1, 0, { kind: 'turnaround', at_m: 0 });
	assert.equal(routeGuideRefusal(g), null);
	g.steps[1].landmark = 'Cross Trail';
	assert.equal(routeGuideRefusal(g), null);
	g.steps[1].landmark = ' ';
	assert.match(String(routeGuideRefusal(g)), /landmark must be/);
	g.steps[1] = { kind: 'turnaround', at_m: 0, name: 'Alpha Trail' };
	assert.match(String(routeGuideRefusal(g)), /unknown field name/);
});

test('a turn measured on the published course: a lead-in trimmed off the start does not make one', () => {
	// The trace walks 4-3-2-1 (~67 m) and turns at node 1; with the first 57 m
	// trimmed off, the course turns 10 m after the start: a lead-in, not a turn.
	const sequence = [4, 3, 2, 1, 2, 3, 4, 5, 6, 7, 8];
	assert.deepEqual(turnarounds(linear({ sequence, offsetM: 57, lengthM: 150 })), []);
	// With nothing trimmed, the same trace turns 67 m along.
	assert.deepEqual(turnarounds(linear({ sequence, lengthM: 200 })), [{ kind: 'turnaround', at_m: 67 }]);
});

test('a turn just before the finish is a run-out, not a turnaround', () => {
	// Out to node 8 (~156 m), then 22 m or 44 m back to the finish.
	assert.deepEqual(turnarounds(linear({ sequence: [1, 2, 3, 4, 5, 6, 7, 8, 7], lengthM: 177.9 })), []);
	assert.deepEqual(turnarounds(linear({ sequence: [1, 2, 3, 4, 5, 6, 7, 8, 7, 6], lengthM: 200.1 })), []);
	// 67 m back is a turn the runner has to make.
	assert.deepEqual(turnarounds(linear({ sequence: [1, 2, 3, 4, 5, 6, 7, 8, 7, 6, 5], lengthM: 222.4 })), [
		{ kind: 'turnaround', at_m: 156 },
	]);
});

test('stubs walked in and out, and two reversals close together, are no turnaround', () => {
	// 5-4-5 and 4-5-4: each reversal retraces one 22 m edge.
	assert.deepEqual(turnarounds(linear({ sequence: [1, 2, 3, 4, 5, 4, 5, 6, 7, 8], lengthM: 200.1 })), []);
	// A 44 m stub off node 4 and back.
	assert.deepEqual(turnarounds(linear({ sequence: [1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1].slice(0, 7), lengthM: 111.2 })), []);
});

test('the landmark is never a way the runner is on', () => {
	const outAndBack = [1, 2, 3, 4, 5, 6, 7, 8, 7, 6, 5, 4, 3, 2, 1];
	const same = { id: 32, nodes: [8, 9], tags: { highway: 'path', name: 'rail trail' } };
	const g = linear({
		sequence: outAndBack,
		lengthM: 311.4,
		nodes: { ...line, 9: { lat: 0.0002, lon: 0.0014, ele: 10 } },
		allWays: [trail, same],
	});
	assert.deepEqual(turnarounds(g), [{ kind: 'turnaround', at_m: 156 }]);
});

test('a lapped lollipop going back out its start stub turns at the lap step, not a turnaround', () => {
	// A stub from node 6 (~78 m south of node 1) to the square, lapped twice.
	const lolliNodes = /** @type {Record<number, { lat: number, lon: number, ele: number }>} */ ({ ...nodes, 6: { lat: -0.0007, lon: 0, ele: 10 } });
	const stub = { id: 14, nodes: [6, 1], tags: { highway: 'path', name: 'Stub Trail' } };
	const lap = [6, 1, 2, 5, 3, 4, 1, 6];
	const sequence = [...lap, ...lap.slice(1)];
	let lapM = 0;
	for (let i = 1; i < lap.length; i++) {
		const a = lolliNodes[lap[i - 1]];
		const b = lolliNodes[lap[i]];
		lapM += haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
	}
	const input = {
		sequence,
		nodes: lolliNodes,
		ways: [alpha, beta, stub],
		allWays: [alpha, beta, stub],
		lengthM: 2 * lapM,
		checkpointAtM: [],
		lang: 'en',
	};
	assert.deepEqual(turnarounds(buildRouteGuide({ ...input, laps: { count: 2, firstStartM: 0, lapM } })), []);
	// Without the lap the same reversal is a turnaround, so the lap is what removes it.
	assert.equal(turnarounds(buildRouteGuide(input)).length, 1);
});

test('the lap-boundary rule starts at lap 2: a turn at lap 1 start keeps its turnaround', () => {
	// A lead-in out a stub from node 1 to node 6 (~78 m south), turning at 6,
	// where lap 1 starts; each lap goes 6-1-square-1-6. The reversal at lap 1's
	// start is a turn the runner makes (Poor Farm's half at 173 m, Caledon's at
	// 372 m), not a lap step, so it stays; the one at lap 2's start (back out
	// the stub at the end of lap 1) is the lap step's and is not a turnaround.
	const lolliNodes = /** @type {Record<number, { lat: number, lon: number, ele: number }>} */ ({ ...nodes, 6: { lat: -0.0007, lon: 0, ele: 10 } });
	const stub = { id: 14, nodes: [6, 1], tags: { highway: 'path', name: 'Stub Trail' } };
	const legM = (/** @type {number[]} */ seq) => {
		let m = 0;
		for (let i = 1; i < seq.length; i++) {
			const a = lolliNodes[seq[i - 1]];
			const b = lolliNodes[seq[i]];
			m += haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
		}
		return m;
	};
	const leadIn = [1, 6];
	const lap = [6, 1, 2, 5, 3, 4, 1, 6];
	const firstStartM = legM(leadIn);
	const lapM = legM(lap);
	assert.ok(firstStartM >= TURNAROUND_MIN_M);
	const g = buildRouteGuide({
		sequence: [...leadIn, ...lap.slice(1), ...lap.slice(1)],
		nodes: lolliNodes,
		ways: [alpha, beta, stub],
		allWays: [alpha, beta, stub],
		lengthM: firstStartM + 2 * lapM,
		checkpointAtM: [],
		laps: { count: 2, firstStartM, lapM },
		lang: 'en',
	});
	assert.deepEqual(turnarounds(g), [{ kind: 'turnaround', at_m: Math.round(firstStartM) }]);
	assert.ok(g.steps.some((s) => s.kind === 'lap' && Math.abs(Number(s.at_m) - (firstStartM + lapM)) <= 1));
	assert.equal(routeGuideRefusal(g), null);
});

/** A railway through `at` on the `linear` fixture, north to south, with the crossing node's own tags. */
const railThrough = (/** @type {number} */ at, /** @type {Record<string, string>} */ tags, /** @type {Record<string, string>} */ nodeTags = { railway: 'crossing' }) => ({
	[at]: {
		tags: nodeTags,
		lines: [
			{
				id: 700 + at,
				tags,
				arms: [
					{ node: 3000 + at, lat: 0.0003, lon: (at - 1) * 0.0002 },
					{ node: 4000 + at, lat: -0.0003, lon: (at - 1) * 0.0002 },
				],
			},
		],
	},
});
/** @param {{ steps: Array<Record<string, unknown>> }} g */
const railSteps = (g) => g.steps.filter((s) => s.kind === 'rail');

test('a railway crossed at grade is a rail step; two tracks close together are one', () => {
	const g = linear({
		railCrossings: { ...railThrough(3, { railway: 'rail', usage: 'main' }), ...railThrough(4, { railway: 'rail', usage: 'main' }), ...railThrough(7, { railway: 'light_rail' }, {}) },
	});
	assert.deepEqual(railSteps(g), [
		{ kind: 'rail', at_m: 44 },
		{ kind: 'rail', at_m: 133 },
	]);
	assert.equal(routeGuideRefusal(g), null);
	// Beside a road crossing at the same node, the road comes first.
	const both = linear({ railCrossings: railThrough(3, { railway: 'rail' }), roadCrossings: roadThrough(3, { highway: 'residential', name: 'Depot Road' }) });
	assert.deepEqual(both.steps.filter((s) => s.at_m === 44).map((s) => s.kind), ['crossing', 'rail']);
});

test('no rail data, a railway on a bridge, or a course on its own bridge gives no rail step', () => {
	const before = linear();
	assert.deepEqual(linear({ railCrossings: {} }), before);
	assert.deepEqual(linear({ railCrossings: railThrough(3, { railway: 'rail', bridge: 'yes' }) }), before);
	const overpass = { id: 31, nodes: [2, 3, 4], tags: { highway: 'footway', bridge: 'yes' } };
	const pieces = [{ ...trail, nodes: [1, 2] }, overpass, { ...trail, id: 32, nodes: [4, 5, 6, 7, 8] }];
	const g = linear({ ways: pieces, allWays: pieces, railCrossings: railThrough(3, { railway: 'rail' }) });
	assert.deepEqual(railSteps(g), []);
});

test('routeGuideRefusal takes a bare rail step and refuses one with a field', () => {
	const guide = (/** @type {Record<string, unknown>} */ step) => ({
		version: 1,
		lang: 'en',
		steps: [{ kind: 'start', at_m: 0, way: 'path' }, step, { kind: 'finish', at_m: 100 }],
	});
	assert.equal(routeGuideRefusal(guide({ kind: 'rail', at_m: 40 })), null);
	assert.match(String(routeGuideRefusal(guide({ kind: 'rail', at_m: 40, name: 'Main Line' }))), /unknown field name/);
	assert.match(String(routeGuideRefusal(guide({ kind: 'crossing', at_m: 40, crossing: 'rail' }))), /crossing rail is not one of/);
});

test('an out-and-back that turns just past the tracks crosses them twice; parallel tracks in one pass are one step', () => {
	// Node 9 is 11 m past node 4; the course runs out to it and back.
	const spurNodes = { ...line, 9: { lat: 0, lon: 3 * 0.0002 + 0.0001, ele: 10 } };
	const spur = { id: 31, nodes: [4, 9], tags: { highway: 'path', name: 'Rail Trail' } };
	const outAndBack = (/** @type {Record<string, any>} */ railCrossings) =>
		buildRouteGuide({
			sequence: [1, 2, 3, 4, 9, 4, 3, 2, 1],
			nodes: spurNodes,
			ways: [trail, spur],
			allWays: [trail, spur],
			lengthM: 155,
			checkpointAtM: [],
			loop: false,
			lang: 'en',
			railCrossings,
		});
	// One line at node 4, crossed out (66 m) and back (89 m), 22 m apart: two steps.
	const once = outAndBack(railThrough(4, { railway: 'rail', usage: 'main' }));
	assert.deepEqual(railSteps(once), [
		{ kind: 'rail', at_m: 67 },
		{ kind: 'rail', at_m: 89 },
	]);
	assert.equal(routeGuideRefusal(once), null);
	// Two tracks (ways 703 and 704) at nodes 3 and 4: one step each way.
	const twin = outAndBack({ ...railThrough(3, { railway: 'rail' }), ...railThrough(4, { railway: 'rail' }) });
	assert.deepEqual(railSteps(twin), [
		{ kind: 'rail', at_m: 44 },
		{ kind: 'rail', at_m: 89 },
	]);
});

test('a railway crossed across a trail_review join is one rail step, not one at each end', () => {
	// Two trail dead ends 4 m apart (A west of the line, B north of it), joined across the tracks.
	const A = 60;
	const B = 61;
	const pts = {
		1: { lat: 0, lon: 0, ele: 10 },
		2: { lat: 0, lon: 0.0002, ele: 10 },
		[A]: { lat: 0, lon: 0.0004, ele: 10 },
		[B]: { lat: 0.00004, lon: 0.0004, ele: 10 },
		5: { lat: 0, lon: 0.0006, ele: 10 },
		6: { lat: 0, lon: 0.0008, ele: 10 },
	};
	/** @type {import('./course_geometry.mjs').SnapshotWay[]} */
	const pieces = [
		{ id: 41, nodes: [1, 2, A], tags: { highway: 'path', name: 'Rail Trail' } },
		{ id: -1, nodes: [A, B], tags: {}, join: /** @type {true} */ (true) },
		{ id: 42, nodes: [B, 5, 6], tags: { highway: 'path', name: 'Rail Trail' } },
	];
	const main = { railway: 'rail', usage: 'main' };
	const g = buildRouteGuide({
		sequence: [1, 2, A, B, 5, 6],
		nodes: pts,
		ways: pieces,
		allWays: pieces,
		lengthM: 89,
		checkpointAtM: [],
		loop: false,
		lang: 'en',
		railCrossings: {
			[A]: { tags: {}, lines: [{ id: 77, tags: main, arms: [{ node: B, lat: 0.00004, lon: 0.0004 }, { node: 70, lat: -0.0003, lon: 0.0004 }] }] },
			[B]: { tags: {}, lines: [{ id: 77, tags: main, arms: [{ node: A, lat: 0, lon: 0.0004 }, { node: 71, lat: 0.0003, lon: 0.0004 }] }] },
		},
	});
	assert.deepEqual(railSteps(g), [{ kind: 'rail', at_m: 44 }]);
});

test('a land-manager connector reads as the trail the layer names: a junction onto it, no road step', () => {
	const connector = { id: -100000, nodes: [3, 4, 1], tags: { highway: 'path', name: 'Garnet Hill Loop Trail' }, connector: /** @type {true} */ (true) };
	const g = guide({ ways: [alpha, connector], allWays: [alpha, connector] });
	assert.deepEqual(g.steps.find((s) => s.kind === 'junction'), { kind: 'junction', turn: 'left', name: 'Garnet Hill Loop Trail', at_m: 222 });
	assert.equal(g.steps.some((s) => s.kind === 'road'), false);
	assert.equal(routeGuideRefusal(g), null);
});
