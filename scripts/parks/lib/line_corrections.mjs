// A course's `line_corrections` (issue #1588 Slice 3, decisions § 2921): move
// a stretch of the joined course line sideways where a line survey shows the
// OpenStreetMap trace sits off the ground and the way cannot be fixed in
// time. The correction moves the GROUND (the course's own copy of the node
// table), never the built points, so the builder traces, cuts, measures and
// gates the corrected line with the rules it uses for any other course.
//
// `shift_m` takes the survey's sign (`course_line_survey.ts`, and the offset
// `survey_report.mjs` prints): negative moves the line to the left of the
// direction of travel, positive to the right, so the survey's median offset
// for a stretch is the shift that puts the line under the runners.
//
// `from_m` and `to_m` are metres along the course line as built WITHOUT any
// correction, which is the line the survey measured. Between them the shift
// is exact; outside them it runs out to nothing over a taper, so the line has
// no jump. Ground the course passes more than once (a lap, a lead-in or an
// out-and-back run back) is named once, on its first pass, as the survey
// folds it, and every pass moves with it.
//
// No I/O. Run: node --test scripts/parks/lib/line_corrections.test.mjs

import { haversineM, splitEdge, toPoints } from './course_geometry.mjs';

/** @typedef {import('./course_geometry.mjs').SnapshotNode} SnapshotNode */
/** @typedef {import('./course_geometry.mjs').SnapshotWay} SnapshotWay */

/**
 * @typedef {{
 *   from_m: number, to_m: number, shift_m: number,
 *   reason: string, surveyed_on: string, runners: number,
 * }} LineCorrection
 */

/** Mirrors `MIN_RUNNERS` in `survey_report.mjs`: the issue's five-runner floor. */
export const CORRECTION_MIN_RUNNERS = 5;
/** Mirrors `FLAG_OFFSET_M`: the report flags nothing smaller, so nothing smaller is corrected. */
export const CORRECTION_MIN_SHIFT_M = 4;
/** Mirrors `FLAG_MIN_LENGTH_M`: the report flags no shorter stretch. */
export const CORRECTION_MIN_LENGTH_M = 50;
/**
 * Mirrors `MAX_ACCURACY_M` in `course_line_survey.ts`: the survey trusts no
 * fix reported worse than this, so it cannot place the ground further than
 * this from the line. A trail drawn more than 15 m off is a different trail,
 * which is an OSM fix or a land-manager realignment, not a sideways shift.
 */
export const CORRECTION_MAX_SHIFT_M = 15;
/** The taper is this many times the shift, so the line bends by at most atan(1/5), about 11 degrees. */
export const TAPER_PER_SHIFT = 5;
/** No taper is shorter than one survey station. */
export const TAPER_MIN_M = 10;
/** An existing vertex this close to a boundary is the boundary; no sliver edge is cut. */
const SNAP_M = 0.01;
/**
 * A mitred corner moves its vertex 1 / cos(turn / 2) times the shift. Past
 * this many times (a turn of more than 120 degrees: a switchback) the vertex
 * would be thrown far out along the bisector, and stopping it short would
 * leave both legs under the shift, so such a turn is refused instead.
 */
export const MITER_LIMIT = 2;

const EARTH_RADIUS_M = 6371008.8;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const FIELDS = ['from_m', 'to_m', 'shift_m', 'reason', 'surveyed_on', 'runners'];

/** @param {number} shiftM */
export function taperM(shiftM) {
	return Math.max(TAPER_MIN_M, TAPER_PER_SHIFT * Math.abs(shiftM));
}

/**
 * The corrections of one course in course order, or a thrown error naming
 * the first entry that cannot be applied as written.
 *
 * @param {unknown} corrections the spec's `line_corrections`
 * @param {number} lengthM how far along the uncorrected line a range may reach
 * @returns {LineCorrection[]}
 */
export function validateLineCorrections(corrections, lengthM) {
	if (!Array.isArray(corrections) || corrections.length === 0) {
		throw new Error('must be a list of at least one correction; remove the key from a course with none');
	}
	/** @type {LineCorrection[]} */
	const out = [];
	corrections.forEach((entry, i) => {
		const at = `entry ${i + 1}`;
		if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) throw new Error(`${at} is not an object`);
		const c = /** @type {Record<string, unknown>} */ (entry);
		for (const field of FIELDS) if (c[field] === undefined || c[field] === null) throw new Error(`${at} has no ${field}`);
		const unknown = Object.keys(c).filter((k) => !FIELDS.includes(k));
		if (unknown.length > 0) throw new Error(`${at} has unknown field(s) ${unknown.join(', ')}`);
		const { from_m: fromM, to_m: toM, shift_m: shiftM, reason, surveyed_on: surveyedOn, runners } = c;
		if (typeof fromM !== 'number' || !Number.isFinite(fromM) || fromM < 0) throw new Error(`${at}: from_m must be a distance of 0 or more`);
		if (typeof toM !== 'number' || !Number.isFinite(toM)) throw new Error(`${at}: to_m must be a distance`);
		if (fromM >= toM) throw new Error(`${at}: from_m ${fromM} is not before to_m ${toM}`);
		if (toM > lengthM + SNAP_M) {
			throw new Error(`${at}: to_m ${toM} is past ${lengthM.toFixed(1)} m, the end of the line's first pass over its ground`);
		}
		if (toM - fromM < CORRECTION_MIN_LENGTH_M) {
			throw new Error(`${at}: ${toM - fromM} m is shorter than the ${CORRECTION_MIN_LENGTH_M} m the survey report flags`);
		}
		if (typeof shiftM !== 'number' || !Number.isFinite(shiftM)) throw new Error(`${at}: shift_m must be a number`);
		if (Math.abs(shiftM) < CORRECTION_MIN_SHIFT_M) {
			throw new Error(`${at}: shift_m ${shiftM} is under the ${CORRECTION_MIN_SHIFT_M} m the survey report flags`);
		}
		if (Math.abs(shiftM) > CORRECTION_MAX_SHIFT_M) {
			throw new Error(`${at}: shift_m ${shiftM} is over ${CORRECTION_MAX_SHIFT_M} m; a line that far off is fixed in OpenStreetMap or realigned, not shifted`);
		}
		if (typeof reason !== 'string' || reason.trim().length === 0) throw new Error(`${at}: reason must say why OpenStreetMap was not fixed instead`);
		if (typeof surveyedOn !== 'string' || !DATE.test(surveyedOn) || Number.isNaN(Date.parse(`${surveyedOn}T00:00:00Z`))) {
			throw new Error(`${at}: surveyed_on must be YYYY-MM-DD, got ${String(surveyedOn)}`);
		}
		if (typeof runners !== 'number' || !Number.isInteger(runners) || runners < CORRECTION_MIN_RUNNERS) {
			throw new Error(`${at}: runners ${String(runners)} is under the floor of ${CORRECTION_MIN_RUNNERS} distinct runners`);
		}
		out.push({ from_m: fromM, to_m: Math.min(toM, lengthM), shift_m: shiftM, reason: reason.trim(), surveyed_on: surveyedOn, runners });
	});
	out.sort((a, b) => a.from_m - b.from_m);
	for (let i = 1; i < out.length; i++) {
		const prev = out[i - 1];
		const next = out[i];
		const clear = taperM(prev.shift_m) + taperM(next.shift_m);
		if (next.from_m - prev.to_m < clear) {
			throw new Error(
				`the ranges ${prev.from_m}-${prev.to_m} m and ${next.from_m}-${next.to_m} m overlap or sit closer than their tapers (${clear} m); make them one correction or move them apart`,
			);
		}
	}
	return out;
}

/**
 * The share of a correction's shift a point `m` metres along the line takes.
 *
 * @param {LineCorrection} c
 * @param {number} m
 */
function weightAt(c, m) {
	const taper = taperM(c.shift_m);
	if (m < c.from_m) return Math.max(0, 1 - (c.from_m - m) / taper);
	if (m > c.to_m) return Math.max(0, 1 - (m - c.to_m) / taper);
	return 1;
}

/** @param {number} a @param {number} b */
function edgeKey(a, b) {
	return a < b ? `${a}:${b}` : `${b}:${a}`;
}

/**
 * The ground a course is built on, with its corrections applied: a copy of
 * the node table with every corrected vertex moved sideways, and the ways
 * with a synthetic node (a negative id) where a range or a taper begins or
 * ends between two vertices. The inputs are not changed. The caller traces
 * the course again over what this returns.
 *
 * @param {{
 *   sequence: number[], nodes: Record<string, SnapshotNode>, ways: SnapshotWay[],
 *   corrections: unknown, offsetM?: number, lengthM?: number,
 * }} input `sequence` is the uncorrected course's node path, `offsetM` how
 *   far along it the course line starts (a lapped course's trim, a linear
 *   course's cut), `lengthM` how far along the course line the first pass
 *   over its ground runs (the whole line by default)
 * @returns {{ nodes: Record<string, SnapshotNode>, ways: SnapshotWay[], applied: Array<LineCorrection & { taper_m: number }> }}
 */
export function correctGround({ sequence, nodes, ways, corrections, offsetM = 0, lengthM }) {
	const points = toPoints(sequence, nodes);
	let total = 0;
	for (let i = 1; i < points.length; i++) total += haversineM(points[i - 1], points[i]);
	const list = validateLineCorrections(corrections, lengthM ?? total - offsetM);

	/** @type {Record<string, SnapshotNode>} */
	const outNodes = { ...nodes };
	let outWays = ways;
	let nextId = Math.min(0, ...Object.keys(nodes).map(Number)) - 1;
	const seq = [...sequence];
	const node = (/** @type {number} */ id) => outNodes[String(id)];
	const step = (/** @type {number} */ i) => {
		const a = node(seq[i - 1]);
		const b = node(seq[i]);
		return haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
	};

	/** @param {number} m metres along `seq`, which every node inserted so far lies on */
	const cutAt = (m) => {
		let walked = 0;
		for (let i = 1; i < seq.length; i++) {
			const len = step(i);
			if (Math.abs(m - walked) <= SNAP_M) return;
			if (Math.abs(m - walked - len) <= SNAP_M) return;
			if (walked + len > m) {
				const a = node(seq[i - 1]);
				const b = node(seq[i]);
				const t = (m - walked) / len;
				const id = nextId--;
				outNodes[String(id)] = {
					lat: a.lat + t * (b.lat - a.lat),
					lon: a.lon + t * (b.lon - a.lon),
					ele: a.ele != null && b.ele != null ? Math.round((a.ele + t * (b.ele - a.ele)) * 10) / 10 : (a.ele ?? null),
				};
				const [p, q] = [seq[i - 1], seq[i]];
				outWays = splitEdge(outWays, p, q, id);
				for (let k = seq.length - 1; k >= 1; k--) {
					if ((seq[k - 1] === p && seq[k] === q) || (seq[k - 1] === q && seq[k] === p)) seq.splice(k, 0, id);
				}
				return;
			}
			walked += len;
		}
	};
	for (const c of list) {
		const taper = taperM(c.shift_m);
		for (const m of [c.from_m - taper, c.from_m, c.to_m, c.to_m + taper]) {
			const at = offsetM + m;
			if (at > SNAP_M && at < total - SNAP_M) cutAt(at);
		}
	}

	const along = [0];
	for (let i = 1; i < seq.length; i++) along.push(along[i - 1] + step(i));
	/** @type {Map<number, number>} */
	const firstAt = new Map();
	seq.forEach((id, i) => {
		if (!firstAt.has(id)) firstAt.set(id, i);
	});

	/** @type {Map<number, { lat: number, lon: number }>} */
	const moved = new Map();
	/** @type {Set<string>} */
	const corrected = new Set();
	/** @type {Array<[number, number]>} */
	const spans = [];
	for (const c of list) {
		const taper = taperM(c.shift_m);
		const lo = offsetM + c.from_m - taper - SNAP_M;
		const hi = offsetM + c.to_m + taper + SNAP_M;
		let i0 = 0;
		while (along[i0] < lo) i0++;
		let i1 = i0;
		while (i1 + 1 < seq.length && along[i1 + 1] <= hi) i1++;
		spans.push([i0, i1]);
		for (let i = i0; i <= i1; i++) {
			if (firstAt.get(seq[i]) !== i) {
				throw new Error(
					`the range ${c.from_m}-${c.to_m} m and its ${taper} m tapers reach ground the line has already passed (node ${seq[i]}, ${(along[i] - offsetM).toFixed(1)} m); name the stretch on its first pass, clear of where the line meets itself`,
				);
			}
			if (i > i0) corrected.add(edgeKey(seq[i - 1], seq[i]));
			const w = weightAt(c, along[i] - offsetM);
			if (w <= 0) continue;
			const held = outWays.find((way) => (way.join || way.connector || way.realigned) && way.nodes.includes(seq[i]));
			if (held) {
				const what = held.join ? 'a trail_review join' : held.connector ? 'a land-manager connector' : 'a land-manager realignment';
				throw new Error(
					`the range ${c.from_m}-${c.to_m} m and its ${taper} m tapers move node ${seq[i]} (${(along[i] - offsetM).toFixed(1)} m), which is on ${what}; its place comes from that entry and the park's gate checks it there, so end the range and its taper short of it`,
				);
			}
			try {
				moved.set(seq[i], shifted(seq, i, node, c.shift_m * w));
			} catch (err) {
				throw new Error(`the range ${c.from_m}-${c.to_m} m and its ${taper} m tapers: ${/** @type {Error} */ (err).message} (${(along[i] - offsetM).toFixed(1)} m)`);
			}
		}
	}
	for (let i = 0; i < seq.length; i++) {
		if (!moved.has(seq[i]) || spans.some(([i0, i1]) => i >= i0 && i <= i1)) continue;
		const before = i === 0 || corrected.has(edgeKey(seq[i - 1], seq[i]));
		const after = i === seq.length - 1 || corrected.has(edgeKey(seq[i], seq[i + 1]));
		if (!before || !after) {
			throw new Error(
				`a correction moves node ${seq[i]}, which the line passes again at ${(along[i] - offsetM).toFixed(1)} m on another path (a junction, a crossing, a loop's start and finish); end the range and its taper short of it`,
			);
		}
	}
	for (const [id, at] of moved) outNodes[String(id)] = { ...node(id), lat: at.lat, lon: at.lon };
	return { nodes: outNodes, ways: outWays, applied: list.map((c) => ({ ...c, taper_m: taperM(c.shift_m) })) };
}

/**
 * Vertex `i` of `seq` moved `shiftM` metres to the right of the direction of
 * travel (left when negative). At a bend it moves along the bisector, far
 * enough that both edges sit `shiftM` from where they were (a mitre); a turn
 * past `MITER_LIMIT` throws.
 *
 * @param {number[]} seq
 * @param {number} i
 * @param {(id: number) => SnapshotNode} node the UNMOVED positions
 * @param {number} shiftM
 */
function shifted(seq, i, node, shiftM) {
	const here = node(seq[i]);
	const mPerLat = (Math.PI / 180) * EARTH_RADIUS_M;
	const mPerLon = mPerLat * Math.cos((here.lat * Math.PI) / 180);
	/** @param {number} j @param {number} k */
	const unit = (j, k) => {
		if (j < 0 || k >= seq.length) return null;
		const a = node(seq[j]);
		const b = node(seq[k]);
		const dx = (b.lon - a.lon) * mPerLon;
		const dy = (b.lat - a.lat) * mPerLat;
		const len = Math.hypot(dx, dy);
		return len > 0 ? { x: dx / len, y: dy / len } : null;
	};
	const into = unit(i - 1, i);
	const out = unit(i, i + 1);
	const u1 = into ?? out;
	const u2 = out ?? into;
	if (!u1 || !u2) throw new Error(`node ${seq[i]} has no direction of travel to shift across`);
	// The right-hand normal of (x east, y north) is (y, -x).
	const n1 = { x: u1.y, y: -u1.x };
	const bx = n1.x + u2.y;
	const by = n1.y - u2.x;
	const blen = Math.hypot(bx, by);
	const cos = blen > 1e-9 ? (bx * n1.x + by * n1.y) / blen : 0;
	if (cos < 1 / MITER_LIMIT - 1e-9) {
		const turn = Math.round((2 * Math.acos(Math.min(Math.max(cos, 0), 1)) * 180) / Math.PI);
		throw new Error(`the line turns ${turn} degrees at node ${seq[i]}, a switchback a sideways shift cannot carry both legs round; end the range and its taper short of it`);
	}
	const ex = bx / blen / cos;
	const ey = by / blen / cos;
	return { lat: here.lat + (ey * shiftM) / mPerLat, lon: here.lon + (ex * shiftM) / mPerLon };
}
