// A course's `line_corrections` on synthetic lines with a known offset
// (issue #1588 Slice 3, decisions § 2921).
// Run: node --test scripts/parks/lib/line_corrections.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { lapCourse, pathLengthM, toPoints, traceVia } from './course_geometry.mjs';
import * as rules from './line_corrections.mjs';
import { correctGround, taperM, validateLineCorrections } from './line_corrections.mjs';
import { FLAG_MIN_LENGTH_M, FLAG_OFFSET_M, MIN_RUNNERS } from './survey_report.mjs';

const M_PER_DEG = (Math.PI / 180) * 6371008.8;
const CM = 0.01;

/** Metres north (x east) of the origin, at the equator where a degree is the same length both ways. */
const north = (/** @type {{ lat: number }} */ n) => n.lat * M_PER_DEG;
const east = (/** @type {{ lon: number }} */ n) => n.lon * M_PER_DEG;
const deg = (/** @type {number} */ m) => m / M_PER_DEG;

/**
 * A straight trail east along the equator: nodes 1..count, 100 m apart, one way.
 * @param {number} count
 */
function straight(count = 11) {
	/** @type {Record<string, import('./course_geometry.mjs').SnapshotNode>} */
	const nodes = {};
	for (let i = 0; i < count; i++) nodes[String(i + 1)] = { lat: 0, lon: deg(i * 100), ele: 10 + i };
	const sequence = Array.from({ length: count }, (_, i) => i + 1);
	return { nodes, sequence, ways: [{ id: 30, nodes: [...sequence] }] };
}

/** @param {Record<string, unknown>} [over] */
const entry = (over = {}) => ({ from_m: 300, to_m: 500, shift_m: 5, reason: 'way redrawn from imagery under canopy', surveyed_on: '2026-12-07', runners: 7, ...over });

/**
 * The corrected course: the same end nodes traced again over the corrected ground.
 * @param {ReturnType<typeof straight>} line
 * @param {unknown} corrections
 * @param {Record<string, number>} [options]
 */
function corrected(line, corrections, options = {}) {
	const ground = correctGround({ ...line, corrections, ...options });
	const sequence = traceVia({ ways: ground.ways, nodes: ground.nodes, via: [line.sequence[0], line.sequence[line.sequence.length - 1]] });
	return { ...ground, sequence, points: toPoints(sequence, ground.nodes) };
}

test('the thresholds are the survey report\'s own', () => {
	assert.deepEqual(
		[rules.CORRECTION_MIN_RUNNERS, rules.CORRECTION_MIN_SHIFT_M, rules.CORRECTION_MIN_LENGTH_M],
		[MIN_RUNNERS, FLAG_OFFSET_M, FLAG_MIN_LENGTH_M],
	);
});

test('a positive shift moves a straight stretch to the right of travel, exact between from and to, tapered to nothing outside', () => {
	const line = straight();
	const out = corrected(line, [entry()]);
	// Eastbound, the right is south.
	const at = out.points.map((p) => [Math.round(east({ lon: p.lng }) * 100) / 100, Math.round(p.lat * M_PER_DEG * 100) / 100]);
	assert.deepEqual(at, [
		[0, 0], [100, 0], [200, 0], [275, 0], [300, -5], [400, -5], [500, -5], [525, 0], [600, 0], [700, 0], [800, 0], [900, 0], [1000, 0],
	]);
	assert.equal(taperM(5), 25);
	assert.deepEqual(out.applied, [{ ...entry(), taper_m: 25 }]);
	const grew = pathLengthM(out.points) - 1000;
	assert.ok(Math.abs(grew - 2 * (Math.hypot(25, 5) - 25)) < CM, `the two tapers add ${grew} m`);
});

test('a negative shift moves it to the left, and the inputs are left as they were', () => {
	const line = straight();
	const before = JSON.stringify(line);
	const out = corrected(line, [entry({ shift_m: -4.6 })]);
	const inRange = out.points.filter((p) => east({ lon: p.lng }) > 299 && east({ lon: p.lng }) < 501);
	assert.equal(inRange.length, 3);
	for (const p of inRange) assert.ok(Math.abs(p.lat * M_PER_DEG - 4.6) < CM, 'north of an eastbound line');
	assert.equal(JSON.stringify(line), before);
});

test('a boundary node takes the elevation of its place on the edge and a negative id on the way it splits', () => {
	const out = corrected(straight(), [entry({ from_m: 250, to_m: 450 })]);
	const added = out.sequence.filter((id) => id < 0);
	assert.equal(added.length, 4);
	assert.deepEqual(added.map((id) => out.nodes[String(id)].ele), [12.3, 12.5, 14.5, 14.8]);
	assert.deepEqual(out.ways[0].nodes, out.sequence);
});

test('round a bend both legs sit the shift from where they were', () => {
	// East 500 m to node 6, then north 500 m: a left turn, so a right shift is the outside of the bend.
	/** @type {Record<string, import('./course_geometry.mjs').SnapshotNode>} */
	const nodes = {};
	for (let i = 0; i <= 5; i++) nodes[String(i + 1)] = { lat: 0, lon: deg(i * 100) };
	for (let i = 1; i <= 5; i++) nodes[String(i + 6)] = { lat: deg(i * 100), lon: deg(500) };
	const sequence = Array.from({ length: 11 }, (_, i) => i + 1);
	const line = { nodes, sequence, ways: [{ id: 30, nodes: [...sequence] }] };
	const out = corrected(line, [entry({ from_m: 400, to_m: 600, shift_m: 6 })]);
	const g = (/** @type {number} */ id) => out.nodes[String(id)];
	assert.ok(Math.abs(north(g(5)) + 6) < CM && Math.abs(east(g(5)) - 400) < CM, 'the east leg moves south');
	assert.ok(Math.abs(east(g(7)) - 506) < CM && Math.abs(north(g(7)) - 100) < CM, 'the north leg moves east');
	assert.ok(Math.abs(east(g(6)) - 506) < CM && Math.abs(north(g(6)) + 6) < CM, 'the corner moves out along the bisector to meet both');
	const grew = pathLengthM(out.points) - 1000;
	assert.ok(Math.abs(grew - (12 + 2 * (Math.hypot(30, 6) - 30))) < CM, `the outside of the bend is 2 x 6 m longer, plus the tapers: ${grew}`);
});

test('a range touching the start moves the start itself, with no taper before it', () => {
	const out = corrected(straight(), [entry({ from_m: 0, to_m: 200 })]);
	assert.ok(Math.abs(out.points[0].lat * M_PER_DEG + 5) < CM);
	assert.ok(Math.abs(east({ lon: out.points[0].lng })) < CM, 'sideways only');
	const grew = pathLengthM(out.points) - 1000;
	assert.ok(Math.abs(grew - (Math.hypot(25, 5) - 25)) < CM, 'one taper');
});

test('a range touching the end moves the end itself', () => {
	const out = corrected(straight(), [entry({ from_m: 800, to_m: 1000 })]);
	const last = out.points[out.points.length - 1];
	assert.ok(Math.abs(last.lat * M_PER_DEG + 5) < CM && Math.abs(east({ lon: last.lng }) - 1000) < CM);
	assert.ok(Math.abs(out.points[0].lat) < 1e-12);
});

test('a range is read in course metres, past the offset the course line starts at', () => {
	const out = corrected(straight(), [entry({ from_m: 100, to_m: 300 })], { offsetM: 200 });
	const movedAt = out.points.filter((p) => Math.abs(p.lat * M_PER_DEG + 5) < CM).map((p) => Math.round(east({ lon: p.lng })));
	assert.deepEqual(movedAt, [300, 400, 500]);
});

test('ground the line runs back over moves with its first pass', () => {
	const line = straight();
	const sequence = [...line.sequence, ...line.sequence.slice(0, -1).reverse()];
	const ground = correctGround({ ...line, sequence, corrections: [entry()], lengthM: 1000 });
	assert.ok(Math.abs(north(ground.nodes['5']) + 5) < CM);
	assert.throws(
		() => correctGround({ ...line, sequence, corrections: [entry({ from_m: 1500, to_m: 1700 })], lengthM: 1000 }),
		/entry 1: to_m 1700 is past 1000\.0 m, the end of the line's first pass/,
	);
	assert.throws(
		() => correctGround({ ...line, sequence, corrections: [entry({ from_m: 1500, to_m: 1700 })] }),
		/reach ground the line has already passed \(node -?\d+, 1475\.0 m\)/,
	);
});

test('a lapped course names a stretch of its loop once and every lap moves; the junction cannot move', () => {
	// Lead-in 1-2 north 100 m, then a 300 m square loop from node 2, run twice.
	const c = [[0, 0], [0, 100], [300, 100], [300, 400], [0, 400]];
	/** @type {Record<string, import('./course_geometry.mjs').SnapshotNode>} */
	const nodes = Object.fromEntries(c.map(([x, y], i) => [String(i + 1), { lat: deg(y), lon: deg(x) }]));
	const ways = [{ id: 1, nodes: [1, 2] }, { id: 2, nodes: [2, 3, 4, 5, 2] }];
	const sequence = lapCourse({ leadIn: [1, 2], loop: [2, 3, 4, 5, 2], laps: 2 });
	// 150-250 m is the middle of the loop's first (eastbound) side; right of east is south.
	const ok = entry({ from_m: 170, to_m: 230, shift_m: 4 });
	const ground = correctGround({ sequence, nodes, ways, corrections: [ok], lengthM: 1300 });
	const added = ground.ways[1].nodes.filter((id) => id < 0);
	assert.equal(added.length, 4);
	assert.deepEqual(added.map((id) => Math.round(north(ground.nodes[String(id)]) * 100) / 100), [100, 96, 96, 100]);
	assert.throws(
		() => correctGround({ sequence, nodes, ways, corrections: [entry({ from_m: 100, to_m: 200, shift_m: 4 })], lengthM: 1300 }),
		/a correction moves node 2, which the line passes again at 1300\.0 m on another path/,
	);
});

test('a closed loop cannot move its own start and finish', () => {
	const c = [[0, 0], [300, 0], [300, 300], [0, 300]];
	/** @type {Record<string, import('./course_geometry.mjs').SnapshotNode>} */
	const nodes = Object.fromEntries(c.map(([x, y], i) => [String(i + 1), { lat: deg(y), lon: deg(x) }]));
	const input = { sequence: [1, 2, 3, 4, 1], nodes, ways: [{ id: 1, nodes: [1, 2, 3, 4, 1] }] };
	assert.throws(() => correctGround({ ...input, corrections: [entry({ from_m: 0, to_m: 100 })] }), /a correction moves node 1, which the line passes again at 1200\.0 m/);
	assert.throws(() => correctGround({ ...input, corrections: [entry({ from_m: 1100, to_m: 1200 })] }), /reach ground the line has already passed \(node 1/);
	assert.equal(correctGround({ ...input, corrections: [entry({ from_m: 100, to_m: 200 })] }).applied.length, 1);
});

test('a correction that cannot be applied as written is refused, naming the entry', () => {
	const bad = (/** @type {unknown} */ list, /** @type {RegExp} */ message) => assert.throws(() => validateLineCorrections(list, 1000), message);
	bad(undefined, /must be a list of at least one correction/);
	bad([], /must be a list of at least one correction/);
	bad(['x'], /entry 1 is not an object/);
	for (const field of ['from_m', 'to_m', 'shift_m', 'reason', 'surveyed_on', 'runners']) {
		bad([entry({ [field]: undefined })], new RegExp(`entry 1 has no ${field}`));
	}
	bad([entry({ note: 'x' })], /entry 1 has unknown field\(s\) note/);
	bad([entry({ from_m: -1 })], /from_m must be a distance of 0 or more/);
	bad([entry({ from_m: 500, to_m: 500 })], /from_m 500 is not before to_m 500/);
	bad([entry({ from_m: 600, to_m: 500 })], /from_m 600 is not before to_m 500/);
	bad([entry({ from_m: 900, to_m: 1001 })], /to_m 1001 is past 1000\.0 m/);
	bad([entry({ from_m: 300, to_m: 340 })], /40 m is shorter than the 50 m/);
	bad([entry({ shift_m: 3.9 })], /shift_m 3\.9 is under the 4 m/);
	bad([entry({ shift_m: 0 })], /shift_m 0 is under the 4 m/);
	bad([entry({ shift_m: -15.1 })], /shift_m -15\.1 is over 15 m/);
	bad([entry({ shift_m: '5' })], /shift_m must be a number/);
	bad([entry({ reason: ' ' })], /reason must say why/);
	bad([entry({ surveyed_on: '7 Dec 2026' })], /surveyed_on must be YYYY-MM-DD/);
	bad([entry({ surveyed_on: '2026-13-40' })], /surveyed_on must be YYYY-MM-DD/);
	bad([entry({ runners: 4 })], /runners 4 is under the floor of 5/);
	bad([entry({ runners: 5.5 })], /runners 5\.5 is under the floor of 5/);
	bad([entry(), entry({ from_m: 450, to_m: 600 })], /the ranges 300-500 m and 450-600 m overlap/);
	bad([entry({ from_m: 540, to_m: 600 }), entry()], /the ranges 300-500 m and 540-600 m overlap or sit closer than their tapers \(50 m\)/);
	assert.deepEqual(
		validateLineCorrections([entry({ from_m: 550, to_m: 600 }), entry()], 1000).map((c) => c.from_m),
		[300, 550],
		'in course order, and clear of each other by both tapers',
	);
});

// Away from the equator a degree of longitude is cos(latitude) of a degree of
// latitude, and travel west or south turns "right" round.
const LAT0 = 38;
const COS0 = Math.cos((LAT0 * Math.PI) / 180);

/**
 * A line through `xy` (metres east and north of a point at 38 degrees north), nodes 1..n on one way.
 * @param {number[][]} xy
 */
function at38(xy) {
	/** @type {Record<string, import('./course_geometry.mjs').SnapshotNode>} */
	const nodes = Object.fromEntries(xy.map(([x, y], i) => [String(i + 1), { lat: LAT0 + deg(y), lon: deg(x) / COS0 }]));
	const sequence = xy.map((_, i) => i + 1);
	return { nodes, sequence, ways: [{ id: 30, nodes: [...sequence] }] };
}
/** Metres [east, north] of the 38-degree origin, to the centimetre. */
const xy38 = (/** @type {{ lat: number, lon: number }} */ n) => [Math.round(n.lon * COS0 * M_PER_DEG * 100) / 100, Math.round((n.lat - LAT0) * M_PER_DEG * 100) / 100];

test('at 38 degrees north, heading west, a positive shift is to the north and a negative one to the south', () => {
	const line = at38(Array.from({ length: 11 }, (_, i) => [-i * 100, 0]));
	const right = corrected(line, [entry()]);
	// Westbound, the right is north.
	assert.deepEqual(right.points.map((p) => xy38({ lat: p.lat, lon: p.lng })).slice(3, 8), [[-275, 0], [-300, 5], [-400, 5], [-500, 5], [-525, 0]]);
	const grew = pathLengthM(right.points) - pathLengthM(toPoints(line.sequence, line.nodes));
	assert.ok(Math.abs(grew - 2 * (Math.hypot(25, 5) - 25)) < CM, `the two tapers add ${grew} m`);
	const left = corrected(line, [entry({ shift_m: -5 })]);
	assert.deepEqual(xy38(left.nodes['5']), [-400, -5]);
});

test('at 38 degrees north, heading south, a positive shift is to the west by its full length in metres', () => {
	const line = at38(Array.from({ length: 11 }, (_, i) => [0, -i * 100]));
	const right = corrected(line, [entry({ shift_m: 8 })]);
	// Southbound, the right is west; a longitude scaled without cos(latitude) would land 6.3 m out, not 8.
	assert.deepEqual([xy38(right.nodes['4']), xy38(right.nodes['5']), xy38(right.nodes['6'])], [[-8, -300], [-8, -400], [-8, -500]]);
	const grew = pathLengthM(right.points) - pathLengthM(toPoints(line.sequence, line.nodes));
	assert.ok(Math.abs(grew - 2 * (Math.hypot(40, 8) - 40)) < CM, `the two tapers add ${grew} m`);
	assert.deepEqual(xy38(corrected(line, [entry({ shift_m: -8 })]).nodes['5']), [8, -400]);
});

test('at 38 degrees north, a right bend shifted right is the inside of the bend and the line gets shorter', () => {
	// South 500 m to node 6, then west 500 m: a right turn.
	const line = at38([...Array.from({ length: 6 }, (_, i) => [0, -i * 100]), ...Array.from({ length: 5 }, (_, i) => [-(i + 1) * 100, -500])]);
	const out = corrected(line, [entry({ from_m: 400, to_m: 600, shift_m: 6 })]);
	assert.deepEqual(xy38(out.nodes['5']), [-6, -400], 'the south leg moves west');
	assert.deepEqual(xy38(out.nodes['7']), [-100, -494], 'the west leg moves north');
	assert.deepEqual(xy38(out.nodes['6']), [-6, -494], 'the corner moves in along the bisector');
	const grew = pathLengthM(out.points) - pathLengthM(toPoints(line.sequence, line.nodes));
	assert.ok(Math.abs(grew - (-12 + 2 * (Math.hypot(30, 6) - 30))) < CM, `the inside of the bend is 2 x 6 m shorter, less the tapers: ${grew}`);
	const left = corrected(line, [entry({ from_m: 400, to_m: 600, shift_m: -6 })]);
	assert.deepEqual(xy38(left.nodes['6']), [6, -506], 'and a left shift is the outside');
});

test('a switchback inside a correction is refused; one the taper stops short of is not', () => {
	// East 500 m, then back west-north-west: a turn of about 169 degrees at node 6.
	const line = at38([...Array.from({ length: 6 }, (_, i) => [i * 100, 0]), ...Array.from({ length: 5 }, (_, i) => [500 - (i + 1) * 98, (i + 1) * 20])]);
	assert.throws(
		() => correctGround({ ...line, corrections: [entry({ from_m: 400, to_m: 600 })] }),
		/the range 400-600 m and its 25 m tapers: the line turns 16[89] degrees at node 6, a switchback a sideways shift cannot carry both legs round; end the range and its taper short of it \(500\.0 m\)/,
	);
	assert.equal(correctGround({ ...line, corrections: [entry({ from_m: 100, to_m: 470 })] }).applied.length, 1);
	// 120 degrees is the limit: a turn just inside it is mitred, both legs the full shift away.
	const turn = (/** @type {number} */ d) => at38([[0, 0], [200, 0], [400, 0], [400 + 200 * Math.cos((d * Math.PI) / 180), 200 * Math.sin((d * Math.PI) / 180)], [400 + 400 * Math.cos((d * Math.PI) / 180), 400 * Math.sin((d * Math.PI) / 180)]]);
	const ok = correctGround({ ...turn(119), corrections: [entry({ from_m: 300, to_m: 500 })] });
	const [x, y] = xy38(ok.nodes['3']);
	assert.ok(Math.abs(y + 5) < CM && Math.abs(Math.hypot(x - 400, y) - 5 / Math.cos((119 * Math.PI) / 360)) < CM);
	assert.throws(() => correctGround({ ...turn(121), corrections: [entry({ from_m: 300, to_m: 500 })] }), /the line turns 121 degrees at node 3/);
});

test('a correction cannot move a node of a join, a connector or a realignment', () => {
	const line = straight();
	for (const [flag, what] of /** @type {const} */ ([['join', 'a trail_review join'], ['connector', 'a land-manager connector'], ['realigned', 'a land-manager realignment']])) {
		const ways = [{ id: 30, nodes: [1, 2, 3, 4, 5] }, { id: -1, nodes: [5, 6], [flag]: true }, { id: 31, nodes: [6, 7, 8, 9, 10, 11] }];
		assert.throws(
			() => correctGround({ ...line, ways, corrections: [entry()] }),
			new RegExp(`the range 300-500 m and its 25 m tapers move node 5 \\(400\\.0 m\\), which is on ${what}`),
		);
		assert.equal(correctGround({ ...line, ways, corrections: [entry({ from_m: 600, to_m: 800 })] }).applied.length, 1, 'clear of it by the taper');
	}
});

test('a corrected line stays inside the pads the release re-score finds stored efforts by', () => {
	// A run that went round the old line ran within the matcher's tolerance
	// of it, and every edge of the corrected line sits at most the largest
	// shift from it, so its track is within their sum of the new line. A run
	// that already holds an effort on the course is re-judged whatever the
	// distance (decisions § 2944, asserted below). One that holds none, say
	// one the old line refused for a checkpoint the correction moved, is
	// reached only by the pads: the load's backfill admits it by its extent
	// against the line padded by `segment_backfill_runs`' pad, and the
	// re-score scores the segment only when the run's padded extent finds it.
	// Both pads must cover that sum, or the corrected course would never time
	// such a run.
	const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');
	const backend = path.join(root, 'apps', 'backend', 'supabase');
	const read = (/** @type {string} */ file) => fs.readFileSync(file, 'utf8');
	const number = (/** @type {string} */ text, /** @type {RegExp} */ re, /** @type {string} */ what) => {
		const m = text.match(re);
		assert.ok(m, `${what} not found`);
		return Number(m[1]);
	};
	const migrations = path.join(backend, 'migrations');
	const latest = fs
		.readdirSync(migrations)
		.filter((f) => f.endsWith('.sql'))
		.sort()
		.filter((f) => read(path.join(migrations, f)).includes('function public.segment_backfill_runs('))
		.pop();
	assert.ok(latest, 'no migration defines segment_backfill_runs');
	const backfillPadM = number(read(path.join(migrations, latest)), /pad_box\(private\.waypoints_box\(gs\.waypoints\),\s*(\d+)\)/, 'the backfill pad');
	const fn = path.join(backend, 'functions');
	const candidatePadM = number(read(path.join(fn, 'segment-match', 'lib.ts')), /export const CANDIDATE_PAD_M = (\d+);/, 'CANDIDATE_PAD_M');
	assert.doesNotMatch(read(path.join(fn, 'segment-match', 'lib.ts')), /computeGlobalSegmentEfforts\([^)]*,[^)]*,/, 'the re-score uses the matcher\'s default tolerance');
	const toleranceM = number(
		read(path.join(fn, '_shared', 'segment_matcher.generated.js')),
		/function computeGlobalSegmentEfforts\(track, segments, toleranceM = (\d+)\)/,
		'the matcher tolerance',
	);
	const reach = rules.CORRECTION_MAX_SHIFT_M + toleranceM;
	assert.ok(backfillPadM >= reach, `segment_backfill_runs pads ${backfillPadM} m, under the ${reach} m a corrected line can sit from a timed track`);
	assert.ok(candidatePadM >= reach, `CANDIDATE_PAD_M is ${candidatePadM} m, under the ${reach} m a corrected line can sit from a timed track`);

	// The run holding an effort is not left to the pads (§ 2944): the backfill
	// admits it by its effort, and the re-score adds the segments it holds an
	// effort on to its candidates, so a line moved any distance still has its
	// stored efforts judged and the stale ones removed.
	assert.match(
		read(path.join(migrations, latest)),
		/r\.id in \(select e\.run_id\s+from global_segment_efforts e\s+where e\.global_segment_id = p_segment_id\)/,
		'segment_backfill_runs admits every run holding an effort on the segment',
	);
	assert.match(
		read(path.join(fn, 'segment-match', 'lib.ts')),
		/rpc\('global_segments_held_by_run'[\s\S]*?withHeldSegments\(/,
		'the re-score adds the segments the run holds an effort on to its candidates',
	);
});
