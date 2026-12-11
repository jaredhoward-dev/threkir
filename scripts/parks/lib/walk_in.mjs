// The walk from where a runner arrives to a lap race's start line (issue
// #1584): the lead-in from its first node, the trailhead, to the start line
// the build places part way along it, and the public car park at that
// trailhead when the snapshot's `course_ends` lists one.
// Pure. Run its tests: node --test scripts/parks/lib/walk_in.test.mjs

import { haversineM, pathLengthM, round6, simplify, slice } from './course_geometry.mjs';
import { publicParking } from './course_ends.mjs';
import { START_PARKING_START_M } from './golive_gate.mjs';

/** @typedef {import('./course_geometry.mjs').LatLng} LatLng */
/** @typedef {{ line: [number, number][], distance_m: number, car_park: { lat: number, lng: number } | null }} WalkIn */

/** A start line nearer the trailhead than this is at it: no walk is drawn. */
export const WALK_IN_MIN_M = 20;
/** The longest walk a course carries; a lead-in is far shorter, so more is a broken build. */
export const WALK_IN_MAX_M = 3000;
/** A public car park this close to the trailhead is where the walk starts from: the gate's own bound for a start that is at a lot. */
export const WALK_IN_CAR_PARK_MAX_M = START_PARKING_START_M;
export const WALK_IN_MAX_POINTS = 500;
/** The walk ends on the course line's first point; the build places it there exactly. */
export const WALK_IN_FROM_START_M = 5;
/** The stated distance and the simplified line's length may differ by this share, or by `WALK_IN_FROM_START_M`. */
export const WALK_IN_DISTANCE_TOLERANCE = 0.05;

const SIMPLIFY_EPSILON_M = 1;

/**
 * @param {{
 *   leadIn: LatLng[],
 *   startLineM: number,
 *   start: { lat: number, lng: number },
 *   ends?: Array<{ parking: import('./course_ends.mjs').Parking[] }> | null,
 * }} input `leadIn` from the trailhead to the loop, `startLineM` how far along
 *   it the start line sits, `start` the course line's first point
 * @returns {WalkIn | null} null when the start line is at the trailhead
 */
export function walkIn({ leadIn, startLineM, start, ends = null }) {
	if (!(startLineM >= WALK_IN_MIN_M) || leadIn.length < 2) return null;
	const leadInM = pathLengthM(leadIn);
	if (startLineM > leadInM + WALK_IN_FROM_START_M) {
		throw new Error(`walk_in: the start line is ${Math.round(startLineM)} m along a lead-in of ${Math.round(leadInM)} m`);
	}
	const walked = simplify(slice(leadIn, 0, startLineM), SIMPLIFY_EPSILON_M);
	/** @type {[number, number][]} */
	const line = walked.map((p) => [round6(p.lng), round6(p.lat)]);
	const last = walked[walked.length - 1];
	if (haversineM(last, start) > WALK_IN_FROM_START_M) {
		throw new Error(`walk_in: the walk ends ${Math.round(haversineM(last, start))} m from the course's first point`);
	}
	line[line.length - 1] = [start.lng, start.lat];
	const origin = { lat: line[0][1], lng: line[0][0] };
	const lots = [...new Map((ends ?? []).flatMap((e) => e.parking).filter(publicParking).map((p) => [p.id, p])).values()]
		.map((p) => ({ p, m: haversineM(origin, p) }))
		.filter((x) => x.m <= WALK_IN_CAR_PARK_MAX_M)
		.sort((a, b) => a.m - b.m || (a.p.id < b.p.id ? -1 : 1));
	return {
		line,
		distance_m: Math.round(startLineM),
		car_park: lots.length > 0 ? { lat: round6(lots[0].p.lat), lng: round6(lots[0].p.lng) } : null,
	};
}

/**
 * The GeoJSON feature a course file carries its walk as, after the course
 * line, so a reader that takes the first LineString still gets the course.
 *
 * @param {WalkIn} walk
 */
export function walkInFeature(walk) {
	return {
		type: 'Feature',
		properties: { kind: 'walk_in', distance_m: walk.distance_m, ...(walk.car_park ? { car_park: walk.car_park } : {}) },
		geometry: { type: 'LineString', coordinates: walk.line },
	};
}

/**
 * Why a walk is not one the load may write, or null. The database holds the
 * same shape only loosely, so a hand-edited GeoJSON fails here.
 *
 * @param {any} walk
 * @param {{ lat: number, lng: number }} start the course line's first point
 * @returns {string | null}
 */
export function walkInRefusal(walk, start) {
	const inRange = (/** @type {unknown} */ lat, /** @type {unknown} */ lng) =>
		typeof lat === 'number' && typeof lng === 'number' && Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180;
	if (walk == null || typeof walk !== 'object' || Array.isArray(walk)) return 'it is not an object';
	const { line, distance_m: m, car_park: lot } = walk;
	if (!Array.isArray(line) || line.length < 2 || line.length > WALK_IN_MAX_POINTS) return `its line needs 2-${WALK_IN_MAX_POINTS} points`;
	if (!line.every((c) => Array.isArray(c) && c.length === 2 && inRange(c[1], c[0]))) return 'its line holds a point that is not a [lng, lat] in range';
	if (!Number.isInteger(m) || m < WALK_IN_MIN_M || m > WALK_IN_MAX_M) return `distance_m must be a whole number from ${WALK_IN_MIN_M} to ${WALK_IN_MAX_M}`;
	const points = line.map((/** @type {[number, number]} */ c) => ({ lat: c[1], lng: c[0] }));
	const off = haversineM(points[points.length - 1], start);
	if (off > WALK_IN_FROM_START_M) return `it ends ${off.toFixed(1)} m from the start line, over ${WALK_IN_FROM_START_M} m`;
	const lineM = pathLengthM(points);
	if (Math.abs(lineM - m) > Math.max(WALK_IN_FROM_START_M, m * WALK_IN_DISTANCE_TOLERANCE)) return `its line measures ${lineM.toFixed(0)} m against a stated ${m} m`;
	if (lot != null) {
		if (typeof lot !== 'object' || Object.keys(lot).sort().join(',') !== 'lat,lng' || !inRange(lot.lat, lot.lng)) return 'car_park is not a lat and lng in range';
		const lotM = haversineM(lot, points[0]);
		if (lotM > WALK_IN_CAR_PARK_MAX_M) return `car_park is ${lotM.toFixed(0)} m from where the walk begins, over ${WALK_IN_CAR_PARK_MAX_M} m`;
	}
	return null;
}
