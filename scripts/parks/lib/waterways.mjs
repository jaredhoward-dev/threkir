// Where a course fords water: the waterways around the ways a park's
// `trail_review.fords` lists, and the points where a walked ford way crosses
// one (decisions § 2664).
//
// `trail_review.fords` names whole ways ("this trail crosses water with no
// bridge"), not where along them. OSM often maps a stream crossing as a
// shared node, or as two lines that simply cross, with no `ford=yes` way, so
// the route guide could not place a ford step there. The snapshot's
// `waterways` holds the streams and rivers near those ways (one Overpass
// query, `fetch_snapshot.mjs`), and `fordCrossingsAlong` finds each point a
// listed way's walked edge crosses one, so the guide can say "ford" there.
//
// Pure: no network.

/** The `waterway=*` values a runner fords: running water, not a dam or weir. */
export const FORDABLE_WATERWAYS = Object.freeze(['river', 'stream', 'brook', 'canal', 'ditch', 'drain', 'tidal_channel']);

/** How far from a listed ford way a waterway is fetched, in metres. */
export const WATERWAY_AROUND_M = 25;

/**
 * The Overpass query for the waterways around the listed ford ways.
 *
 * @param {number[]} fordWayIds
 */
export function waterwaysQuery(fordWayIds) {
	if (fordWayIds.length === 0) throw new Error('waterwaysQuery: no ford ways');
	return [
		'[out:json][timeout:180];',
		`way(id:${[...fordWayIds].sort((a, b) => a - b).join(',')})->.fords;`,
		`way(around.fords:${WATERWAY_AROUND_M})[waterway~"^(${FORDABLE_WATERWAYS.join('|')})$"];`,
		'out geom;',
	].join('\n');
}

/**
 * @typedef {{ id: number, waterway: string, name?: string, line: { lat: number, lon: number }[] }} Waterway
 */

/**
 * The snapshot's `waterways.ways` from an Overpass `out geom` answer: id,
 * `waterway` value, name when OSM gives one, and the line, sorted by id.
 *
 * @param {any} body
 * @returns {Waterway[]}
 */
export function parseWaterways(body) {
	if (!body || !Array.isArray(body.elements)) throw new Error('Overpass answer has no elements');
	/** @type {Waterway[]} */
	const out = [];
	for (const el of body.elements) {
		if (el.type !== 'way' || !Array.isArray(el.geometry) || el.geometry.length < 2) continue;
		const waterway = el.tags?.waterway;
		if (!FORDABLE_WATERWAYS.includes(waterway)) continue;
		const name = typeof el.tags?.name === 'string' && el.tags.name.trim() ? el.tags.name.trim() : null;
		out.push({
			id: el.id,
			waterway,
			...(name ? { name } : {}),
			line: el.geometry.map((/** @type {{ lat: number, lon: number }} */ g) => ({ lat: g.lat, lon: g.lon })),
		});
	}
	return out.sort((a, b) => a.id - b.id);
}

const M_PER_DEG_LAT = 110_574;

/**
 * Where segment a-b crosses segment c-d, as a fraction along a-b, or null.
 * Planar on a local equirectangular projection, ample over a few metres.
 *
 * @param {{ lat: number, lon: number }} a @param {{ lat: number, lon: number }} b
 * @param {{ lat: number, lon: number }} c @param {{ lat: number, lon: number }} d
 */
export function segmentCrossing(a, b, c, d) {
	const k = 111_320 * Math.cos((a.lat * Math.PI) / 180);
	const xy = (/** @type {{ lat: number, lon: number }} */ p) => [(p.lon - a.lon) * k, (p.lat - a.lat) * M_PER_DEG_LAT];
	const [ax, ay] = [0, 0];
	const [bx, by] = xy(b);
	const [cx, cy] = xy(c);
	const [dx, dy] = xy(d);
	const rx = bx - ax, ry = by - ay, sx = dx - cx, sy = dy - cy;
	const den = rx * sy - ry * sx;
	if (Math.abs(den) < 1e-9) return null;
	const t = ((cx - ax) * sy - (cy - ay) * sx) / den;
	const u = ((cx - ax) * ry - (cy - ay) * rx) / den;
	if (t < 0 || t > 1 || u < 0 || u > 1) return null;
	return t;
}

/**
 * The positions along a walked path where an edge on a listed ford way
 * crosses a waterway, in metres from the path's start, ascending. A crossing
 * through a shared node is found once (on the edge that reaches the node),
 * and crossings closer together than `mergeM` are one.
 *
 * @param {{
 *   points: { lat: number, lng: number }[],
 *   cum: number[],
 *   isFordEdge: (i: number) => boolean,
 *   waterways: Waterway[],
 *   mergeM: number,
 * }} input `isFordEdge(i)` says whether edge i (point i to point i + 1) is on a listed ford way
 * @returns {number[]}
 */
export function fordCrossingsAlong({ points, cum, isFordEdge, waterways, mergeM }) {
	/** @type {number[]} */
	const hits = [];
	for (let i = 0; i + 1 < points.length; i++) {
		if (!isFordEdge(i)) continue;
		const a = { lat: points[i].lat, lon: points[i].lng };
		const b = { lat: points[i + 1].lat, lon: points[i + 1].lng };
		const len = cum[i + 1] - cum[i];
		for (const w of waterways) {
			for (let j = 1; j < w.line.length; j++) {
				const t = segmentCrossing(a, b, w.line[j - 1], w.line[j]);
				if (t !== null) hits.push(cum[i] + t * len);
			}
		}
	}
	hits.sort((x, y) => x - y);
	/** @type {number[]} */
	const out = [];
	for (const h of hits) if (out.length === 0 || h - out[out.length - 1] >= mergeM) out.push(h);
	return out;
}
