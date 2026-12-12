// The go-live gate (decisions § 2600, § 2602): whether a built park and each
// of its courses may load into production, decided by machine checks alone.
// Nobody walks a course before it opens. A course that passes every check
// loads; one that fails is held out (never created, and never closed if it is
// already loaded); a park none of whose courses pass, or that fails a
// park-wide check, is `staged` with the failing checks as its reason. Real runs
// check the course after it opens (the attempts sweep, park_courses.md
// § Reports and closures).
//
// Fail-closed throughout: a check whose input is missing from the snapshot
// (a park fetched before `road_crossings`, `rail_crossings` or `course_ends` existed, or a
// course end that moved since `course_ends` was fetched) fails, so missing
// data can only keep a park out, never let one in.
//
// Every limit is a named constant here, justified in decisions § 2600 from
// what the committed parks measure.

import { JOIN_MAX_M, ROAD_CONNECTOR_MAX_M, footAccessRefusal, haversineM, roadConnectorRuns, toPoints, walkedWays } from './course_geometry.mjs';
import { endRoadCounts, publicParking } from './course_ends.mjs';
import { MAX_STAGED_REASON_LENGTH } from './catalogue_release.mjs';
import { crossingNeighbours, roadCrossingAt } from './road_crossings.mjs';
import { railCrossingAt } from './rail_crossings.mjs';
import { TURNAROUND_MIN_M } from './route_guide.mjs';
import { distanceToLineM, endReport } from './road_proximity.mjs';
import { joinKey, joinRoadCrossings } from './join_roads.mjs';
import { connectorRunFailures, connectorShareFailure, realignedRunFailures } from './land_manager_connectors.mjs';

/** Bumped when a check or a limit changes, so a manifest says which gate passed it. */
export const GATE_VERSION = 5;

/** Road classes a course may never cross at grade, with or without a signal (their `_link` ramps too). */
export const MAJOR_ROAD_CLASSES = Object.freeze(['motorway', 'trunk']);
/** Road classes a course may cross at grade only at a traffic signal (`roadCrossingAt`'s `signal`). */
export const SIGNAL_ROAD_CLASSES = Object.freeze(['primary']);
/** The share of a course's length it may run along road connectors, all stretches together. */
export const ROAD_SHARE_MAX = 0.15;
/** The share of one lap (or of a whole loop or point-to-point course) that may re-run ground the same lap already covered. */
export const BACKTRACK_MAX = 0.15;
/** The most laps a lapped race course may take, by distance. */
export const MAX_LAPS = Object.freeze({ '5k': 1, '10k': 2, '15k': 2, half: 3, marathon: 3, '50k': 3, '50mi': 3, '100k': 3 });
/** From the marathon up, each lap must be at least this long. */
export const LONG_LAP_MIN_M = 14000;
/** The race distances `LONG_LAP_MIN_M` applies to. */
export const LONG_DISTANCES = Object.freeze(['marathon', '50k', '50mi', '100k']);
/** The farthest a start (or a point-to-point finish) may be from a public car park, in a straight line. */
export const PARKING_MAX_M = 800;
/** A fetched `course_ends` entry describes a course end only when it was fetched within this distance of it. */
export const END_MATCH_M = 10;
/**
 * The least lead-in a lapped race course runs before the shared start/finish
 * line, and after it at the finish (decisions § 2817). The same bound as
 * `JOIN_MAX_M`, a phone's GPS error: a start nearer the loop than that is on
 * the loop as far as a recorded run can tell. The run lead-in is
 * (distance - laps x lap) / 2, so it moves only by half what a refetch moves
 * the laps; a course this far clear cannot be flipped to the build's "start
 * past the lead-in" refusal by a node moving a few metres.
 */
export const LEAD_IN_MIN_M = 10;
/**
 * A public car park whose centroid (all `course_ends` keeps of it) is this
 * close to a lap, in a straight line, is one the lap passes (`gateCourseNotes`):
 * a lot's edge is often 20-50 m from its centroid.
 */
export const START_PARKING_LAP_M = 100;
/** A start this far from every public car park is not at one (`gateCourseNotes`). */
export const START_PARKING_START_M = 150;

export const GATE_CHECKS = Object.freeze([
	'source_data',
	'foot_access',
	'major_road_crossing',
	'rail_crossing',
	'road_connector',
	'road_share',
	'join_gap',
	'lead_in',
	'backtrack',
	'stub',
	'laps',
	'parking',
	'end_runout',
]);

/**
 * @typedef {import('./course_geometry.mjs').SnapshotWay} SnapshotWay
 * @typedef {import('./course_geometry.mjs').SnapshotNode} SnapshotNode
 * @typedef {import('./course_geometry.mjs').TrailReview} TrailReview
 * @typedef {{ lat: number, lng: number }} LatLng
 * @typedef {{ check: string, detail: string }} GateFailure
 * @typedef {{ check: 'start_parking', detail: string }} GateNote
 * @typedef {{
 *   shape: 'loop' | 'out_and_back' | 'point_to_point',
 *   raceDistance: string | null,
 *   laps: number | null,
 *   lapM: number | null,
 *   sequence: number[],
 *   lapSequence: number[] | null,
 *   leadIn?: { sequence: number[], runM: number } | null,
 *   nodes: Record<string, SnapshotNode>,
 *   ways: SnapshotWay[],
 *   line: LatLng[],
 *   review: TrailReview | undefined,
 *   snapshot: { road_crossings?: { nodes?: Record<string, any> }, rail_crossings?: { nodes?: Record<string, any> }, course_ends?: { ends?: import('./course_ends.mjs').CourseEnd[] } },
 * }} GateInput
 */

/**
 * Every distinct start and finish of a park's course lines, in first-seen
 * order. A loop or out-and-back gives one point, a point-to-point two.
 *
 * @param {LatLng[][]} lines
 * @returns {LatLng[]}
 */
export function courseEndPoints(lines) {
	/** @type {LatLng[]} */
	const out = [];
	for (const line of lines) {
		for (const p of [line[0], line[line.length - 1]]) {
			if (!out.some((q) => haversineM(p, q) < 1)) out.push({ lat: p.lat, lng: p.lng });
		}
	}
	return out;
}

/**
 * The share of `sequence`'s length that runs over an edge it already ran,
 * either way: 0 for a simple loop, 0.5 for a pure out-and-back.
 *
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 */
export function backtrackShare(sequence, nodes) {
	const seen = new Set();
	let total = 0;
	let repeated = 0;
	for (let i = 1; i < sequence.length; i++) {
		const a = nodes[String(sequence[i - 1])];
		const b = nodes[String(sequence[i])];
		const m = haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
		const key = sequence[i - 1] < sequence[i] ? `${sequence[i - 1]}-${sequence[i]}` : `${sequence[i]}-${sequence[i - 1]}`;
		if (seen.has(key)) repeated += m;
		else seen.add(key);
		total += m;
	}
	return total === 0 ? 0 : repeated / total;
}

/**
 * A reader of `sequence`'s nodes for the crossing checks: for each inner
 * point whose node `entries` holds and that is at grade (not between two
 * bridge or tunnel edges), calls `visit` with the node and the course's way
 * into and out of it (`crossingNeighbours`, so a join reads as one point).
 *
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 * @param {SnapshotWay[]} ways
 * @param {Record<string, any>} entries
 * @param {(i: number, entry: any, here: { id: number, lat: number, lon: number }, prev: { id: number, lat: number, lon: number }, next: { id: number, lat: number, lon: number }, prevIndex: number, nextIndex: number) => void} visit
 */
function eachAtGrade(sequence, nodes, ways, entries, visit) {
	/** @type {Map<string, SnapshotWay>} */
	const byEdge = new Map();
	for (const way of ways) {
		for (let i = 1; i < way.nodes.length; i++) {
			const [a, b] = [way.nodes[i - 1], way.nodes[i]];
			byEdge.set(a < b ? `${a}-${b}` : `${b}-${a}`, way);
		}
	}
	const edgeWay = (/** @type {number} */ i) => {
		const [a, b] = [sequence[i - 1], sequence[i]];
		return byEdge.get(a < b ? `${a}-${b}` : `${b}-${a}`);
	};
	const graded = (/** @type {SnapshotWay | undefined} */ w) => {
		const t = w?.tags ?? {};
		return (t.bridge !== undefined && t.bridge !== 'no') || (t.tunnel !== undefined && t.tunnel !== 'no');
	};
	const at = (/** @type {number} */ k) => {
		const n = nodes[String(sequence[k])];
		return { id: sequence[k], lat: n.lat, lon: n.lon };
	};
	for (let i = 1; i < sequence.length - 1; i++) {
		const entry = entries[String(sequence[i])];
		if (!entry || (graded(edgeWay(i)) && graded(edgeWay(i + 1)))) continue;
		const { prev, next } = crossingNeighbours(i, sequence.length, (k) => edgeWay(k + 1)?.join === true);
		visit(i, entry, at(i), at(prev), at(next), prev, next);
	}
}

/**
 * Every at-grade road crossing along `sequence`, read with the route guide's
 * own rule (`roadCrossingAt`, decisions § 2594): a crossing where both of the
 * course's edges are on a bridge or in a tunnel is not at grade.
 *
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 * @param {SnapshotWay[]} ways
 * @param {Record<string, any>} crossingNodes the snapshot's `road_crossings.nodes`
 * @returns {Array<{ node: number, name: string | null, signal: boolean, highway: string }>}
 */
export function atGradeCrossings(sequence, nodes, ways, crossingNodes) {
	/** @type {Array<{ node: number, name: string | null, signal: boolean, highway: string }>} */
	const out = [];
	eachAtGrade(sequence, nodes, ways, crossingNodes, (i, entry, here, prev, next, p, n) => {
		const hit = roadCrossingAt(entry, here, prev, next, { overJoin: p !== i - 1 || n !== i + 1 });
		if (!hit) return;
		// Both ends of a join on one road are one crossing of it.
		const last = out[out.length - 1];
		if (p === i - 2 && last?.node === sequence[i - 1] && last.name === hit.name) return;
		out.push({ node: sequence[i], ...hit });
	});
	return out;
}

/**
 * Every at-grade railway crossing along `sequence`, read with the route
 * guide's own rule (`railCrossingAt`).
 *
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 * @param {SnapshotWay[]} ways
 * @param {Record<string, any>} railNodes the snapshot's `rail_crossings.nodes`
 * @returns {Array<{ node: number, main: boolean, mapped: boolean, line: number, lines: number[], name: string | null }>}
 */
export function atGradeRailCrossings(sequence, nodes, ways, railNodes) {
	/** @type {Array<{ node: number, main: boolean, mapped: boolean, line: number, lines: number[], name: string | null }>} */
	const out = [];
	eachAtGrade(sequence, nodes, ways, railNodes, (i, entry, here, prev, next, p) => {
		const hit = railCrossingAt(entry, here, prev, next);
		if (!hit) return;
		// Both ends of a join on one line are one crossing of it, mapped only
		// when both ends are, so an unmapped end is never hidden by a mapped one.
		const last = out[out.length - 1];
		if (p === i - 2 && last?.node === sequence[i - 1] && hit.lines.some((id) => last.lines.includes(id))) {
			last.mapped = last.mapped && hit.mapped;
			last.main = last.main || hit.main;
			last.lines = [...new Set([...last.lines, ...hit.lines])].sort((x, y) => x - y);
			return;
		}
		out.push({ node: sequence[i], ...hit });
	});
	return out;
}

/**
 * Every place `sequence` runs out to a node and straight back: a node whose
 * neighbours either side in the sequence are the same node. `index` is the
 * tip's position, `alongM` how far along the sequence it lies, and `lengthM`
 * how far the course retraces its own path from it, each way.
 *
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 * @returns {Array<{ node: number, index: number, alongM: number, lengthM: number }>}
 */
export function deadEndReversals(sequence, nodes) {
	const pt = (/** @type {number} */ k) => {
		const n = nodes[String(sequence[k])];
		return { lat: n.lat, lng: n.lon };
	};
	const cum = [0];
	for (let i = 1; i < sequence.length; i++) cum.push(cum[i - 1] + haversineM(pt(i - 1), pt(i)));
	const out = [];
	for (let i = 1; i < sequence.length - 1; i++) {
		if (sequence[i - 1] !== sequence[i + 1]) continue;
		let k = 1;
		while (i - k - 1 >= 0 && i + k + 1 < sequence.length && sequence[i - k - 1] === sequence[i + k + 1]) k++;
		out.push({ node: sequence[i], index: i, alongM: cum[i], lengthM: cum[i] - cum[i - k] });
	}
	return out;
}

/**
 * The fetched surroundings of a course end, or null when `course_ends` has
 * none within `END_MATCH_M` of it.
 *
 * @param {LatLng} p
 * @param {import('./course_ends.mjs').CourseEnd[]} ends
 */
function endAt(p, ends) {
	let best = null;
	let bestM = Infinity;
	for (const e of ends) {
		const m = haversineM(p, e);
		if (m < bestM) {
			best = e;
			bestM = m;
		}
	}
	return bestM <= END_MATCH_M ? best : null;
}

/**
 * Every failing check for one built course. An empty list means it may go live.
 *
 * @param {GateInput} input
 * @returns {GateFailure[]}
 */
export function gateCourse(input) {
	/** @type {GateFailure[]} */
	const failures = [];
	const fail = (/** @type {string} */ check, /** @type {string} */ detail) => failures.push({ check, detail });
	const { sequence, nodes, ways, review, snapshot } = input;
	const lengthM = lineLengthM(sequence, nodes);

	// Foot access: the build's own refusal rule, read here so a refused way
	// stages the park and says why instead of only stopping the build.
	const footConfirmed = review?.foot_confirmed ?? {};
	const refused = walkedWays(sequence, ways)
		.map((way) => ({ way, reason: footAccessRefusal(way.tags ?? {}) }))
		.filter((r) => r.reason !== null && !(r.reason === 'highway=cycleway' && String(r.way.id) in footConfirmed));
	for (const r of refused) fail('foot_access', `way ${r.way.id} is closed to people on foot (${r.reason})`);

	const crossingNodes = snapshot.road_crossings?.nodes;
	if (!crossingNodes || typeof crossingNodes !== 'object') {
		fail('source_data', 'the snapshot has no road_crossings; run fetch_snapshot.mjs --road-crossings-only');
	} else {
		/** @type {Map<string, { name: string, highway: string, banned: boolean, count: number }>} */
		const major = new Map();
		for (const c of atGradeCrossings(sequence, nodes, ways, crossingNodes)) {
			const banned = MAJOR_ROAD_CLASSES.includes(c.highway);
			if (!banned && !(SIGNAL_ROAD_CLASSES.includes(c.highway) && !c.signal)) continue;
			const name = c.name ?? `an unnamed ${c.highway} road`;
			const k = `${name}|${c.highway}|${banned}`;
			const seen = major.get(k);
			if (seen) seen.count++;
			else major.set(k, { name, highway: c.highway, banned, count: 1 });
		}
		for (const m of major.values()) {
			const times = m.count > 1 ? ` ${m.count} times` : '';
			fail('major_road_crossing', `crosses ${m.name} (${m.highway}) at grade${m.banned ? '' : ' with no traffic signal'}${times}`);
		}
	}

	// A main line crossed where OSM maps no crossing for people (no
	// `railway=crossing` or `level_crossing` on the shared node) is a place
	// nobody chose for runners to cross the tracks; a branch line, or a main
	// line at a mapped crossing, is the route guide's `rail` step alone.
	const railNodes = snapshot.rail_crossings?.nodes;
	if (!railNodes || typeof railNodes !== 'object') {
		fail('source_data', 'the snapshot has no rail_crossings; run fetch_snapshot.mjs --rail-crossings-only');
	} else {
		const unmapped = atGradeRailCrossings(sequence, nodes, ways, railNodes).filter((c) => c.main && !c.mapped);
		for (const c of unmapped) {
			fail('rail_crossing', `crosses ${c.name ? `the ${c.name}` : 'a'} railway line (way ${c.line}) at node ${c.node}, which OSM maps as no pedestrian or level crossing`);
		}
	}

	const runs = roadConnectorRuns(sequence, nodes, ways, Object.keys(review?.road_connectors ?? {}).map(Number));
	for (const r of runs.filter((x) => x.lengthM > ROAD_CONNECTOR_MAX_M)) {
		fail('road_connector', `runs ${Math.round(r.lengthM)} m along ${r.name ?? 'a road'} in one go, over ${ROAD_CONNECTOR_MAX_M} m`);
	}
	const roadM = runs.reduce((sum, r) => sum + r.lengthM, 0);
	if (lengthM > 0 && roadM / lengthM > ROAD_SHARE_MAX) {
		fail('road_share', `${pct(roadM / lengthM)} of the course is road, over ${pct(ROAD_SHARE_MAX)}`);
	}

	// A land-manager connector stands in for trail OSM does not map, so only
	// a short stretch in one go, and a small share of a course, may rest on
	// them (decisions § 2863).
	failures.push(...connectorRunFailures(sequence, nodes, ways));
	// A realigned stretch keeps OSM's trail but walks the land manager's line,
	// so a run of them in one go is held to their own cap (decisions § 2871).
	failures.push(...realignedRunFailures(sequence, nodes, ways));
	const connectorShare = connectorShareFailure(sequence, nodes, ways, lengthM);
	if (connectorShare) failures.push(connectorShare);

	if (input.shape !== 'out_and_back') {
		const lap = input.lapSequence ?? sequence;
		const share = backtrackShare(lap, nodes);
		if (share > BACKTRACK_MAX) {
			fail('backtrack', `${input.lapSequence ? 'each lap' : 'the course'} re-runs ${pct(share)} of itself, over ${pct(BACKTRACK_MAX)}`);
		}
	}

	// A lap that runs out to a node and straight back for less than the route
	// guide's TURNAROUND_MIN_M is a stub the guide never tells a runner to
	// turn at, so one who skips it runs short of the distance (§ 2735, Cades
	// Cove's 31 m padding stub; decisions § 2827). A longer out-and-back gets
	// a turnaround step, and its re-run counts toward `backtrack`.
	for (const r of deadEndReversals(input.lapSequence ?? sequence, nodes)) {
		if (r.lengthM >= TURNAROUND_MIN_M) continue;
		fail('stub', `${input.lapSequence ? 'each lap' : 'the course'} runs out to node ${r.node} and straight back (${r.lengthM.toFixed(1)} m each way, at ${Math.round(r.alongM)} m), under the route guide's ${TURNAROUND_MIN_M} m turnaround, so no step tells a runner to turn there`);
	}

	// Only a lapped loop race has a lead-in: an out-and-back or a
	// point-to-point starts at its own end, which nothing else passes.
	if (input.shape === 'loop' && input.leadIn) {
		const lap = input.lapSequence ?? [];
		const lapEdges = new Set();
		for (let i = 1; i < lap.length; i++) lapEdges.add(edgeKeyOf(lap[i - 1], lap[i]));
		const on = startEdge(input.leadIn.sequence, input.leadIn.runM, nodes);
		// Measured along the lead-in, the run can be long while a lap that
		// bends back past the start still passes within GPS error of it.
		const offM = lap.length > 1 ? distanceToLineM(input.line[0], toPoints(lap, nodes)) : Infinity;
		if (on && lapEdges.has(edgeKeyOf(on[0], on[1]))) {
			fail('lead_in', `the start line sits on the lap's own trail (${on[0]}-${on[1]}), so every lap crosses it; start on a way the lap does not walk`);
		} else if (input.leadIn.runM < LEAD_IN_MIN_M) {
			fail('lead_in', `the start line is ${input.leadIn.runM.toFixed(1)} m up the lead-in, under ${LEAD_IN_MIN_M} m; pick a lap at least ${LEAD_IN_MIN_M} m x 2 / laps shorter`);
		} else if (offM < LEAD_IN_MIN_M) {
			fail('lead_in', `the start line is ${offM.toFixed(1)} m from the lap, under ${LEAD_IN_MIN_M} m, so a recorded run cannot tell it from the lap; start where no part of the lap passes within ${LEAD_IN_MIN_M} m`);
		}
	}

	if (input.raceDistance !== null && input.laps !== null) {
		const max = MAX_LAPS[/** @type {keyof typeof MAX_LAPS} */ (input.raceDistance)];
		if (max === undefined) fail('laps', `no lap limit is set for ${input.raceDistance}`);
		else if (input.laps > max) fail('laps', `${input.laps} laps, over the ${max} a ${input.raceDistance} may take`);
		if (LONG_DISTANCES.includes(input.raceDistance) && (input.lapM ?? 0) < LONG_LAP_MIN_M) {
			fail('laps', `a ${Math.round(input.lapM ?? 0)} m lap, under the ${LONG_LAP_MIN_M} m a ${input.raceDistance} lap must be`);
		}
	}

	const walkedIds = new Set(walkedWays(sequence, ways).map((w) => w.id));
	const ends = snapshot.course_ends?.ends;
	if (!Array.isArray(ends)) {
		fail('source_data', 'the snapshot has no course_ends; build, run fetch_snapshot.mjs --course-ends-only, build again');
	} else {
		const line = input.line;
		/** @type {Array<{ which: 'start' | 'finish', needsParking: boolean }>} */
		const checks = [{ which: 'start', needsParking: true }];
		if (input.shape === 'point_to_point') checks.push({ which: 'finish', needsParking: true });
		else checks.push({ which: 'finish', needsParking: false });
		for (const { which, needsParking } of checks) {
			const p = which === 'start' ? line[0] : line[line.length - 1];
			const end = endAt(p, ends);
			if (!end) {
				fail('source_data', `no course_ends entry within ${END_MATCH_M} m of the ${which}; run fetch_snapshot.mjs --course-ends-only`);
				continue;
			}
			if (needsParking) {
				const nearest = end.parking.filter(publicParking)[0];
				if (!nearest || nearest.m > PARKING_MAX_M) {
					fail('parking', `no public car park within ${PARKING_MAX_M} m of the ${which}${nearest ? ` (nearest ${nearest.m} m)` : ''}`);
				}
			}
			// A road the course itself runs along at this end was designated
			// (or listed as a connector) on review, so running out along it is
			// the course, not traffic: Swift Creek's longer courses start on the
			// boat-ramp lot's access road. Only a road the course does not use
			// can be run out onto.
			const report = endReport(line, which, end.roads.filter((r) => !walkedIds.has(r.id) && endRoadCounts(r)));
			if (report.review && report.atRunout) {
				fail('end_runout', `the ${which} runs out onto ${report.atRunout.road.name ?? `an unnamed ${report.atRunout.road.highway} road`}`);
			}
		}
	}
	return failures;
}

/**
 * Notes that hold nothing (issue #1431): advice the build prints beside its
 * warnings. `start_parking`: the lap (the course itself when it has no laps)
 * passes within `START_PARKING_LAP_M` of a public car park `course_ends`
 * lists while the start sits over `START_PARKING_START_M` from every one, so
 * the course could start at a lot and does not. A point-to-point or
 * out-and-back start moves only with its course, so neither is noted. Only lots `course_ends`
 * fetched around the ends are seen, so a lot the lap passes far from them is
 * not; `fetch_snapshot.mjs --course-ends-only` after moving an end finds its
 * own.
 *
 * @param {GateInput} input
 * @returns {GateNote[]}
 */
export function gateCourseNotes(input) {
	const ends = input.snapshot.course_ends?.ends;
	if (input.shape !== 'loop' || !Array.isArray(ends) || input.line.length === 0) return [];
	const start = input.line[0];
	const lots = [...new Map(ends.flatMap((e) => e.parking).filter(publicParking).map((p) => [p.id, p])).values()];
	const fromStart = lots.map((p) => ({ p, startM: haversineM(start, p) }));
	if (fromStart.length === 0 || fromStart.some((x) => x.startM <= START_PARKING_START_M)) return [];
	const lap = toPoints(input.lapSequence ?? input.sequence, input.nodes);
	const nearestM = Math.round(Math.min(...fromStart.map((x) => x.startM)));
	return fromStart
		.map((x) => ({ ...x, lapM: distanceToLineM(x.p, lap) }))
		.filter((x) => x.lapM <= START_PARKING_LAP_M)
		.sort((a, b) => a.lapM - b.lapM)
		.map((x) => ({
			check: /** @type {const} */ ('start_parking'),
			detail: `${input.lapSequence ? 'the lap' : 'the course'} passes ${Math.round(x.lapM)} m from public car park ${x.p.id}, which the start does not use: the start is ${Math.round(x.startM)} m from it${Math.round(x.startM) === nearestM ? ', the nearest public car park' : ` and ${nearestM} m from the nearest public car park`}; start at the lot where the trail allows`,
		}));
}

/**
 * Failures that belong to the park rather than one course: every
 * `trail_review.joins` entry must be within `JOIN_MAX_M`, and no motor road
 * may run across its step between its nodes (`joinRoadCrossings`, decisions
 * § 2817). Fail-closed: a park with
 * joins whose snapshot has no `join_roads` fetched for each of them stages
 * on `source_data`.
 *
 * @param {Array<{ nodes: number[], gapM: number }>} joins from `joinWays`
 * @param {Record<string, SnapshotNode>} [nodes]
 * @param {{ joins?: string[], roads?: import('./join_roads.mjs').JoinRoad[] } | undefined} [joinRoads] the snapshot's `join_roads`
 * @returns {GateFailure[]}
 */
export function gateParkJoins(joins, nodes = {}, joinRoads = undefined) {
	/** @type {GateFailure[]} */
	const out = joins
		.filter((j) => j.gapM > JOIN_MAX_M)
		.map((j) => ({ check: 'join_gap', detail: `join ${j.nodes.join('-')} spans ${j.gapM.toFixed(1)} m, over ${JOIN_MAX_M} m` }));
	if (joins.length === 0) return out;
	const fetched = new Set(Array.isArray(joinRoads?.joins) ? joinRoads.joins : []);
	const roads = Array.isArray(joinRoads?.roads) ? joinRoads.roads : null;
	for (const j of joins) {
		if (roads === null || !fetched.has(joinKey(j.nodes))) {
			out.push({ check: 'source_data', detail: `no join_roads fetched for join ${j.nodes.join('-')}; run fetch_snapshot.mjs --join-roads-only` });
			continue;
		}
		const [a, b] = j.nodes.map((id) => nodes[String(id)]);
		for (const r of joinRoadCrossings(a, b, roads)) {
			out.push({
				check: 'join_gap',
				detail: `join ${j.nodes.join('-')} crosses ${r.name ?? `an unnamed ${r.highway} road`} (way ${r.id}) between its nodes; map the trail's crossing in OSM instead`,
			});
		}
	}
	return out;
}

/**
 * The lead-in edge the start line sits on, `runM` back from where the lead-in
 * meets the loop, or null when the lead-in is shorter than that.
 *
 * @param {number[]} leadIn from the start area to the loop
 * @param {number} runM
 * @param {Record<string, SnapshotNode>} nodes
 * @returns {[number, number] | null}
 */
function startEdge(leadIn, runM, nodes) {
	let m = 0;
	for (let i = leadIn.length - 1; i > 0; i--) {
		const [a, b] = [nodes[String(leadIn[i])], nodes[String(leadIn[i - 1])]];
		m += haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
		if (m >= runM) return [leadIn[i - 1], leadIn[i]];
	}
	return null;
}

/** @param {number} a @param {number} b */
function edgeKeyOf(a, b) {
	return a < b ? `${a}-${b}` : `${b}-${a}`;
}

/**
 * The park's release from its gate results (decisions § 2602): `live` when
 * every course passes; `live` with `held` courses when some pass, so the sync
 * loads the passing ones and holds the rest out; `staged` when none pass or a
 * park-wide check fails. A reason lists each failing check once, within the
 * release's 500 characters.
 *
 * @param {GateFailure[]} parkFailures
 * @param {Array<{ slug: string, failures: GateFailure[] }>} courses
 * @returns {import('./catalogue_release.mjs').Release}
 */
export function releaseFromGate(parkFailures, courses) {
	const failing = courses.filter((c) => c.failures.length > 0);
	if (parkFailures.length === 0 && failing.length === 0) return { status: 'live' };
	const checksOf = (/** @type {GateFailure[]} */ f) => [...new Set(f.map((x) => x.check))].join(', ');
	if (parkFailures.length === 0 && failing.length < courses.length) {
		return {
			status: 'live',
			held: failing.map((c) => ({
				course: c.slug,
				reason: fit(`Go-live gate failed: ${checksOf(c.failures)}`, [], '. Details in the manifest gate_failures.'),
			})),
		};
	}
	const parts = [
		...(parkFailures.length > 0 ? [`park: ${checksOf(parkFailures)}`] : []),
		...failing.map((c) => `${c.slug}: ${checksOf(c.failures)}`),
	];
	return { status: 'staged', reason: fit('Go-live gate failed: ', parts, '. Details in the manifest gate_failures.') };
}

/**
 * `head` and as many `parts` as fit, then "and N more", then `tail`, within
 * a release reason's 500 characters.
 *
 * @param {string} head
 * @param {string[]} parts
 * @param {string} tail
 */
function fit(head, parts, tail) {
	let kept = parts.length;
	const text = () => `${head}${parts.slice(0, kept).join('; ')}${kept < parts.length ? `; and ${parts.length - kept} more` : ''}${tail}`;
	while (kept > 1 && text().length > MAX_STAGED_REASON_LENGTH) kept--;
	return text().slice(0, MAX_STAGED_REASON_LENGTH);
}

/**
 * @param {number[]} sequence
 * @param {Record<string, SnapshotNode>} nodes
 */
function lineLengthM(sequence, nodes) {
	const pts = toPoints(sequence, nodes);
	let m = 0;
	for (let i = 1; i < pts.length; i++) m += haversineM(pts[i - 1], pts[i]);
	return m;
}

/** @param {number} x */
function pct(x) {
	return `${Math.round(x * 1000) / 10} %`;
}
