// Whether a `trail_review.joins` step crosses a motor road. A join is a
// straight synthetic step between two trail ends OSM leaves a few metres
// apart where the trail is plainly continuous (`joinWays`). When a road runs
// between those two ends, the trail is not continuous there: the runner
// crosses traffic at a point OSM maps no crossing on, so nothing (the route
// guide, the gate's `major_road_crossing`) could see it.
//
// A road through a join's end node is read as a crossing there
// (`crossingNeighbours`, `roadCrossingAt` with `overJoin`, which announces an
// unnamed drive too); a road across the step touches no course node, so it is
// absent from `road_crossings` and only this module sees it. `fetch_snapshot.mjs`
// fetches every way that may be a motor road around each join as the
// snapshot's `join_roads`, and the gate refuses a join any of them crosses.
//
// Both halves are pure: `parseJoinRoads` rebuilds the response from checked
// primitives, like `road_crossings.mjs`; `joinRoadCrossings` decides.

import { motorRoadClass, PEDESTRIAN_ROAD_TAGS } from './road_proximity.mjs';
import { crossableRoad } from './road_crossings.mjs';
import { isCoordinate, isPositiveInteger, isTagString } from './osm_response.mjs';

/** How far beyond the join's half-gap the fetch looks for a road, so a road through either end node is in the answer too. */
export const JOIN_ROAD_SEARCH_PAD_M = 5;

/** Road tags kept: the class, whether it is on a bridge or in a tunnel, and what `motorRoadClass` reads. */
const KEEP_TAGS = Object.freeze([...new Set(['highway', 'name', 'service', 'bridge', 'tunnel', 'layer', ...PEDESTRIAN_ROAD_TAGS])]);

/**
 * @typedef {{ lat: number, lon: number }} LatLon
 * @typedef {{ id: number, tags: Record<string, string>, geometry: Array<[number, number]> }} JoinRoad
 */

/**
 * The key a join is recorded under: its two node ids, lower first.
 *
 * @param {number[]} pair
 */
export function joinKey(pair) {
	const [a, b] = pair[0] < pair[1] ? [pair[0], pair[1]] : [pair[1], pair[0]];
	return `${a}-${b}`;
}

/**
 * The Overpass query for every possible motor road within each join's
 * half-gap plus `JOIN_ROAD_SEARCH_PAD_M` of its midpoint, with geometry.
 *
 * @param {Array<{ a: LatLon, b: LatLon, gapM: number }>} joins
 * @param {string} roadPattern `ROAD_FETCH_PATTERN`
 */
export function joinRoadsQuery(joins, roadPattern) {
	const parts = joins.map(({ a, b, gapM }) => {
		const lat = (a.lat + b.lat) / 2;
		const lon = (a.lon + b.lon) / 2;
		const r = Math.ceil(gapM / 2 + JOIN_ROAD_SEARCH_PAD_M);
		return `way(around:${r},${lat.toFixed(7)},${lon.toFixed(7)})[highway~"${roadPattern}"];`;
	});
	return ['[out:json][timeout:120];', '(', ...parts, ');', 'out tags geom;'].join('\n');
}

/**
 * The roads in an Overpass `out tags geom` response, sorted by id. Throws on
 * anything malformed, so a bad response stops the fetch.
 *
 * @param {unknown} body
 * @returns {JoinRoad[]}
 */
export function parseJoinRoads(body) {
	const elements = /** @type {any} */ (body)?.elements;
	if (!Array.isArray(elements)) throw new Error('join roads: the Overpass response has no elements list');
	/** @type {Map<number, JoinRoad>} */
	const out = new Map();
	for (const el of elements) {
		if (el?.type !== 'way') continue;
		if (!isPositiveInteger(el.id)) throw new Error('join roads: a way without a valid id');
		if (!el.tags || typeof el.tags !== 'object') throw new Error(`join roads: way ${el.id} has no tags`);
		if (!Array.isArray(el.geometry) || el.geometry.length < 2) throw new Error(`join roads: way ${el.id} has no geometry`);
		/** @type {Record<string, string>} */
		const tags = {};
		for (const k of KEEP_TAGS) {
			const v = el.tags[k];
			if (v === undefined) continue;
			if (!isTagString(v)) throw new Error(`join roads: way ${el.id} has a malformed ${k} tag`);
			tags[k] = v;
		}
		/** @type {Array<[number, number]>} */
		const geometry = el.geometry.map((/** @type {any} */ p) => {
			if (!isCoordinate(p?.lat, 90) || !isCoordinate(p?.lon, 180)) throw new Error(`join roads: way ${el.id} has a malformed point`);
			return /** @type {[number, number]} */ ([p.lat, p.lon]);
		});
		out.set(el.id, { id: el.id, tags, geometry });
	}
	return [...out.values()].sort((x, y) => x.id - y.id);
}

/**
 * Whether segment p1-p2 meets segment q1-q2, on a local flat plane in metres
 * around p1 (a join is metres long, so the plane is exact enough). Touching
 * counts: a road drawn through a join's end node meets it there.
 *
 * @param {LatLon} p1 @param {LatLon} p2 @param {LatLon} q1 @param {LatLon} q2
 */
function segmentsMeet(p1, p2, q1, q2) {
	const k = Math.cos((p1.lat * Math.PI) / 180);
	const xy = (/** @type {LatLon} */ p) => [(p.lon - p1.lon) * 111320 * k, (p.lat - p1.lat) * 110540];
	const [a, b, c, d] = [xy(p1), xy(p2), xy(q1), xy(q2)];
	const cross = (/** @type {number[]} */ o, /** @type {number[]} */ u, /** @type {number[]} */ v) =>
		(u[0] - o[0]) * (v[1] - o[1]) - (u[1] - o[1]) * (v[0] - o[0]);
	const eps = 1e-6;
	const d1 = cross(c, d, a);
	const d2 = cross(c, d, b);
	const d3 = cross(a, b, c);
	const d4 = cross(a, b, d);
	if (((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps)) && ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps))) return true;
	const on = (/** @type {number[]} */ o, /** @type {number[]} */ u, /** @type {number[]} */ v, /** @type {number} */ cr) =>
		Math.abs(cr) <= eps && Math.min(o[0], u[0]) - eps <= v[0] && v[0] <= Math.max(o[0], u[0]) + eps && Math.min(o[1], u[1]) - eps <= v[1] && v[1] <= Math.max(o[1], u[1]) + eps;
	return on(c, d, a, d1) || on(c, d, b, d2) || on(a, b, c, d3) || on(a, b, d, d4);
}

/**
 * The motor roads (`crossableRoad` as across a join: any class, named or not,
 * open to motors, not on a bridge or in a tunnel) that run across a join's step between its two nodes. Such a
 * road touches no course node, so it is absent from `road_crossings`: no
 * route guide step or `major_road_crossing` could read it, nor its signal. A
 * road through a join's end node is the crossing read's (`roadCrossingAt`
 * with `overJoin`), so it is left out here.
 *
 * @param {LatLon} a the join's first node
 * @param {LatLon} b the join's second node
 * @param {JoinRoad[]} roads the snapshot's `join_roads.roads`
 * @returns {Array<{ id: number, name: string | null, highway: string }>}
 */
export function joinRoadCrossings(a, b, roads) {
	const out = [];
	for (const road of roads) {
		// The crossing read's own test, as across a join: it honours a road
		// closed to motors (`access=no`, `motor_vehicle=no`) and counts an
		// unnamed drive.
		if (!crossableRoad(road.tags, { overJoin: true })) continue;
		const highway = /** @type {string} */ (motorRoadClass(road.tags));
		const pts = road.geometry.map(([lat, lon]) => ({ lat, lon }));
		if (pts.some((q) => samePoint(q, a) || samePoint(q, b))) continue;
		for (let i = 1; i < pts.length; i++) {
			if (segmentsMeet(a, b, pts[i - 1], pts[i])) {
				out.push({ id: road.id, name: road.tags.name?.trim() || null, highway });
				break;
			}
		}
	}
	return out;
}

/** @param {LatLon} p @param {LatLon} q */
function samePoint(p, q) {
	return Math.abs(p.lat - q.lat) < 1e-7 && Math.abs(p.lon - q.lon) < 1e-7;
}
