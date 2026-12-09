// What surrounds each course end, so the go-live gate (`golive_gate.mjs`) can
// check a start or finish without a person standing there: the public car
// parks near it, what grounds each car park lies inside, and the motor roads
// beside it.
//
// `fetch_snapshot.mjs --course-ends-only` asks Overpass once per park, for
// every start and finish in the built manifest, and writes the answer as the
// snapshot's `course_ends`. Like `road_crossings.mjs`, the parse rebuilds every
// field from a checked primitive, so a malformed response stops the fetch
// rather than landing in a reviewed file. The build then reads it offline.

import { ROAD_ACCESS_TAGS, ROAD_FETCH_PATTERN, distanceToLineM, motorRoadClass } from './road_proximity.mjs';
import { haversineM } from './course_geometry.mjs';
import { isCoordinate, isPositiveInteger, isTagString } from './osm_response.mjs';

/** How far from a course end the fetch looks for a car park. */
export const PARKING_SEARCH_M = 1500;
/** How far from a course end the fetch keeps motor roads: past the 30 m runout plus a road's half-width. */
export const ROAD_SEARCH_M = 60;
/**
 * The car parks kept per end, nearest first: the nearest PARKING_KEPT of any
 * access, so a reviewer sees the private or customers-only lots beside a start,
 * and the nearest PARKING_KEPT the public may use, so a public lot is never lost
 * behind closer refused ones (Saguaro's King Canyon start, beside three Desert
 * Museum customer lots, decisions § 2744). The gate reads the nearest public one.
 */
export const PARKING_KEPT = 3;
/**
 * Car park `access` values that do not let the public park there. `permit` is
 * not one: Virginia's state park lots are tagged `access=permit` for the
 * day-use parking pass any visitor can buy at the gate.
 */
export const PARKING_ACCESS_REFUSED = Object.freeze(['private', 'no', 'customers', 'delivery', 'employees']);
/** Car park `access` values that open a lot to the public even inside grounds that are not (`ENCLOSING_AREA_TAGS`). */
export const PARKING_ACCESS_OPEN = Object.freeze(['yes', 'permissive']);
/**
 * Grounds whose car parks serve the place, not the public: a car park whose
 * centre lies inside one of these areas (and the course end does not) is not
 * counted public unless it is itself tagged `access=yes` or `permissive`, or
 * charges a fee (`fee=yes`: a pay lot is run for whoever pays, as a zoo's or a
 * hospital's visitor garage is). An
 * untagged lot is the common case (OSM's car parks are mostly imported or
 * traced from imagery), so the lot's own tags cannot tell a school's or a
 * zoo's staff lot from a trailhead one; the grounds it sits in can (decisions
 * § 2819: a zoo staff lot inside the Saint Louis Zoo, § 2810, and a condominium
 * garage inside a residential block across Skinker Boulevard). Each key maps to
 * the values that mark such grounds:
 *   - `amenity`: schools, colleges, universities, hospitals and clinics, a
 *     prison, a place of worship: lots for pupils, staff, patients or the
 *     congregation.
 *   - `tourism`: a zoo or theme park: staff or paying-visitor lots.
 *   - `landuse`: military, industrial (employee lots), residential (residents'
 *     lots and garages) and retail (customers). Not `commercial`: a downtown
 *     office district is where a city's paid public garages stand (Rosslyn's,
 *     across the bridge from Theodore Roosevelt Island).
 * Grounds tagged with a refusing `access` (`AREA_ACCESS_REFUSED`) count too,
 * whatever else they are. A course end inside the same area is the setting
 * rather than an enclave (a campus trail, a park drawn inside a coarse
 * residential polygon), so an area that holds the end is ignored for it.
 */
export const ENCLOSING_AREA_TAGS = Object.freeze({
	amenity: Object.freeze(['school', 'college', 'university', 'kindergarten', 'hospital', 'clinic', 'prison', 'place_of_worship']),
	tourism: Object.freeze(['zoo', 'theme_park']),
	landuse: Object.freeze(['military', 'industrial', 'residential', 'retail']),
});
/** Area `access` values that close the grounds to the public. */
export const AREA_ACCESS_REFUSED = PARKING_ACCESS_REFUSED;

const PARKING_TAGS = Object.freeze(['amenity', 'access', 'name', 'fee', 'parking']);
const ROAD_TAGS = Object.freeze(['highway', 'name']);
const AREA_TAGS = Object.freeze([...Object.keys(ENCLOSING_AREA_TAGS), 'access', 'barrier', 'highway', 'name', 'type']);
/** What `motorRoadClass` reads; `ROAD_TAGS` are the road's own fields, the rest its `access` in the snapshot. */
const ROAD_CLASS_TAGS = Object.freeze([...ROAD_TAGS, ...ROAD_ACCESS_TAGS]);

/**
 * @typedef {{ lat: number, lng: number }} LatLng
 * @typedef {{ id: string, tag: string, name: string | null }} EnclosingArea
 * @typedef {{ id: string, lat: number, lng: number, m: number, tags: Record<string, string>, inside?: EnclosingArea[] }} Parking
 * @typedef {{ id: number, name: string | null, highway: string, access?: Record<string, string>, line: LatLng[] }} EndRoad
 *   `access` holds the `ROAD_ACCESS_TAGS` the road carries, so `endRoadCounts`
 *   decides it again from the snapshot; a road fetched before it was kept has
 *   none and counts.
 * @typedef {{ lat: number, lng: number, parking: Parking[], roads: EndRoad[] }} CourseEnd
 */

/**
 * The Overpass filters, one per statement, for the grounds `ENCLOSING_AREA_TAGS`
 * and `AREA_ACCESS_REFUSED` name. Each leaves car parks out: a lot tagged
 * `landuse=residential` or `retail` too would otherwise come back a second
 * time from the grounds' `out geom`, with no centre to place it by.
 */
function areaFilters() {
	const alt = (/** @type {readonly string[]} */ vs) => `"^(${vs.join('|')})$"`;
	return [
		...Object.entries(ENCLOSING_AREA_TAGS).map(([k, vs]) => `[${k}~${alt(vs)}][!highway][amenity!=parking]`),
		`[access~${alt(AREA_ACCESS_REFUSED)}][!highway][!barrier][amenity!=parking]`,
	];
}

/**
 * The Overpass query for every end: car parks within `PARKING_SEARCH_M`
 * (their centre, `out center`), the grounds within the same radius that a car
 * park may lie inside (their full geometry, `out geom`, so the parse can test
 * a lot's centre against each outline offline), and the ways within
 * `ROAD_SEARCH_M` that may be motor roads (their geometry, `out geom`);
 * `parseCourseEnds` keeps those `motorRoadClass` counts.
 *
 * @param {LatLng[]} ends
 * @param {string} roadPattern the `highway` regular expression for motor roads (`ROAD_FETCH_PATTERN`)
 */
export function courseEndsQuery(ends, roadPattern) {
	const around = (/** @type {number} */ r, /** @type {LatLng} */ p) => `(around:${r},${p.lat.toFixed(7)},${p.lng.toFixed(7)})`;
	return [
		'[out:json][timeout:180];',
		'(',
		...ends.map((p) => `  nwr${around(PARKING_SEARCH_M, p)}[amenity=parking];`),
		');',
		'out center tags;',
		'(',
		...ends.flatMap((p) => areaFilters().map((f) => `  wr${around(PARKING_SEARCH_M, p)}${f};`)),
		');',
		'out geom;',
		'(',
		...ends.map((p) => `  way${around(ROAD_SEARCH_M, p)}[highway~"${roadPattern}"];`),
		');',
		'out geom tags;',
	].join('\n');
}

/**
 * @param {unknown} raw
 * @param {readonly string[]} keep
 * @param {string} what
 */
function checkedTags(raw, keep, what) {
	if (raw === undefined) return {};
	if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) throw new Error(`${what}: tags is not an object`);
	/** @type {Array<[string, string]>} */
	const out = [];
	for (const [key, value] of Object.entries(raw)) {
		if (!isTagString(key) || !isTagString(value)) throw new Error(`${what}: a tag is not a short string pair`);
		if (keep.includes(key)) out.push([key, value]);
	}
	out.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
	return Object.fromEntries(out);
}

/** @param {unknown} v @param {string} what */
function point(v, what) {
	const p = /** @type {{ lat?: unknown, lon?: unknown }} */ (v ?? {});
	if (!isCoordinate(p.lat, 90) || !isCoordinate(p.lon, 180)) throw new Error(`${what} has no valid coordinate`);
	return { lat: Math.round(p.lat * 1e7) / 1e7, lng: Math.round(p.lon * 1e7) / 1e7 };
}

/**
 * Each end's surroundings from the Overpass response to `courseEndsQuery`.
 *
 * @param {unknown} body
 * @param {LatLng[]} ends
 * @returns {CourseEnd[]}
 */
export function parseCourseEnds(body, ends) {
	const elements = /** @type {{ elements?: unknown }} */ (body ?? {}).elements;
	if (!Array.isArray(elements)) throw new Error('Overpass response has no elements array');
	/** @type {Array<{ id: string, at: LatLng, tags: Record<string, string> }>} */
	const parks = [];
	/** @type {EndRoad[]} */
	const roads = [];
	/** @type {Map<string, { area: EnclosingArea, rings: LatLng[][] }>} */
	const areas = new Map();
	for (const raw of elements) {
		if (typeof raw !== 'object' || raw === null) throw new Error('an Overpass element is not an object');
		const el = /** @type {Record<string, any>} */ (raw);
		if (!['node', 'way', 'relation'].includes(el.type)) throw new Error(`unexpected Overpass element type ${JSON.stringify(el.type)}`);
		if (!isPositiveInteger(el.id)) throw new Error(`${el.type} id ${JSON.stringify(el.id)} is not a positive integer`);
		const what = `${el.type} ${el.id}`;
		if (el.tags?.amenity === 'parking') {
			const at = point(el.type === 'node' ? el : el.center, what);
			parks.push({ id: `${el.type}/${el.id}`, at, tags: checkedTags(el.tags, PARKING_TAGS, what) });
			continue;
		}
		const areaTags = checkedTags(el.tags, AREA_TAGS, what);
		const tag = enclosingTag(areaTags);
		if (tag !== null) {
			const rings = areaRings(el, what);
			if (rings.length > 0) areas.set(`${el.type}/${el.id}`, { area: { id: `${el.type}/${el.id}`, tag, name: areaTags.name ?? null }, rings });
			continue;
		}
		if (el.type !== 'way') throw new Error(`${what} is neither a car park nor a road`);
		const tags = checkedTags(el.tags, ROAD_CLASS_TAGS, what);
		if (!new RegExp(ROAD_FETCH_PATTERN).test(tags.highway ?? '')) {
			throw new Error(`${what} has highway ${JSON.stringify(tags.highway)}, not a motor road`);
		}
		// The query asks for every pedestrian way and every road whatever its
		// access; one closed to motors (a car-free park drive) is no road.
		if (motorRoadClass(tags) === null) continue;
		if (!Array.isArray(el.geometry) || el.geometry.length < 2) throw new Error(`${what} has no geometry`);
		const access = Object.fromEntries(Object.entries(tags).filter(([k]) => ROAD_ACCESS_TAGS.includes(k)));
		roads.push({
			id: el.id,
			name: tags.name ?? null,
			highway: /** @type {string} */ (tags.highway),
			...(Object.keys(access).length > 0 ? { access } : {}),
			line: el.geometry.map((/** @type {unknown} */ g, /** @type {number} */ i) => point(g, `${what} point ${i}`)),
		});
	}
	const uniqueParks = [...new Map(parks.map((p) => [p.id, p])).values()];
	const uniqueRoads = [...new Map(roads.map((r) => [r.id, r])).values()].sort((a, b) => a.id - b.id);
	return ends.map((end) => {
		const around = [...areas.values()].filter((a) => !insideRings(end, a.rings));
		const near = uniqueParks
			.map((p) => ({
				id: p.id,
				lat: p.at.lat,
				lng: p.at.lng,
				m: Math.round(haversineM(end, p.at)),
				tags: p.tags,
				inside: around
					.filter((a) => insideRings(p.at, a.rings))
					.map((a) => a.area)
					.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)),
			}))
			.filter((p) => p.m <= PARKING_SEARCH_M)
			.sort((a, b) => a.m - b.m || (a.id < b.id ? -1 : 1));
		const kept = new Set([...near.slice(0, PARKING_KEPT), ...near.filter(publicParking).slice(0, PARKING_KEPT)]);
		return {
			lat: end.lat,
			lng: end.lng,
			parking: near.filter((p) => kept.has(p)),
			roads: uniqueRoads.filter((r) => distanceToLineM(end, r.line) <= ROAD_SEARCH_M),
		};
	});
}

/**
 * The `key=value` that makes an element grounds a car park may lie inside, or
 * null. A refusing `access` is named first, since it is the stronger reason.
 * A road is never grounds (a private service road is a road the end-roads
 * search keeps), and a barrier's `access` is the gate's, not the grounds'
 * (a fenced landuse drawn as one way is still the landuse).
 *
 * @param {Record<string, string>} tags
 */
export function enclosingTag(tags) {
	if (tags.amenity === 'parking' || tags.highway !== undefined) return null;
	if (tags.barrier === undefined && AREA_ACCESS_REFUSED.includes(tags.access ?? '')) return `access=${tags.access}`;
	for (const [k, vs] of Object.entries(ENCLOSING_AREA_TAGS)) {
		if (vs.includes(tags[k] ?? '')) return `${k}=${tags[k]}`;
	}
	return null;
}

/**
 * The outline rings of a closed way, or of a multipolygon relation's outer and
 * inner member ways (each as drawn: a ring may be split over several members,
 * which the even-odd test below reads correctly once they close). An open way
 * (a fence, a private track) or any other relation is no area: none.
 *
 * @param {Record<string, any>} el
 * @param {string} what
 * @returns {LatLng[][]}
 */
function areaRings(el, what) {
	if (el.type === 'way') {
		if (!Array.isArray(el.geometry) || el.geometry.length < 4) return [];
		const line = el.geometry.map((/** @type {unknown} */ g, /** @type {number} */ i) => point(g, `${what} point ${i}`));
		const [a, b] = [line[0], line[line.length - 1]];
		return a.lat === b.lat && a.lng === b.lng ? [line] : [];
	}
	if (el.type !== 'relation' || !['multipolygon', 'boundary'].includes(el.tags?.type)) return [];
	if (!Array.isArray(el.members)) throw new Error(`${what} has no members`);
	return el.members
		.filter((/** @type {any} */ m) => m?.type === 'way' && ['outer', 'inner', ''].includes(m.role) && Array.isArray(m.geometry))
		.map((/** @type {any} */ m, /** @type {number} */ i) => m.geometry.map((/** @type {unknown} */ g, /** @type {number} */ j) => point(g, `${what} member ${i} point ${j}`)));
}

/**
 * Whether a point lies inside the area the rings bound, by the even-odd rule
 * over every ring's edges together, so an inner ring is a hole.
 *
 * @param {LatLng} p
 * @param {LatLng[][]} rings
 */
export function insideRings(p, rings) {
	let inside = false;
	for (const ring of rings) {
		for (let i = 1; i < ring.length; i++) {
			const a = ring[i - 1];
			const b = ring[i];
			if (a.lat > p.lat === b.lat > p.lat) continue;
			const x = a.lng + ((p.lat - a.lat) / (b.lat - a.lat)) * (b.lng - a.lng);
			if (p.lng < x) inside = !inside;
		}
	}
	return inside;
}

/**
 * Whether the public may park at a car park: not by a refusing OSM `access`,
 * and not inside grounds that serve their own (`ENCLOSING_AREA_TAGS`) unless
 * the lot itself says `access=yes` or `permissive`, or `fee=yes`. A car park fetched before
 * the grounds were (no `inside` at all) is judged by its `access` alone, as it
 * was then; `fetch_snapshot.mjs --course-ends-only` brings it up to date.
 *
 * @param {Partial<Parking> & Pick<Parking, 'tags'>} p
 */
export function publicParking(p) {
	const access = p.tags.access ?? '';
	if (PARKING_ACCESS_REFUSED.includes(access)) return false;
	if ((p.inside?.length ?? 0) > 0 && !PARKING_ACCESS_OPEN.includes(access) && p.tags.fee !== 'yes') return false;
	return true;
}

/**
 * Whether a fetched course-end road still counts as a motor road, by
 * `motorRoadClass` over its class and the access tags the fetch kept. A road
 * without `access` counts, as it did: the parse kept only roads
 * `motorRoadClass` counted, and a pedestrian way kept before its tags were
 * would read as car-free without them.
 *
 * @param {EndRoad} road
 */
export function endRoadCounts(road) {
	if (road.access === undefined) return true;
	return motorRoadClass({ ...road.access, highway: road.highway }) !== null;
}
