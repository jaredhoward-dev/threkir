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

/**
 * How close a crossing of a braid (a side channel that leaves and rejoins a
 * stream of the same name) and a crossing of that stream must be to read as
 * one ford, in metres: Jeremys Run's split channels 31 m apart are one wade.
 */
export const BRAID_MERGE_M = 60;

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
 * @typedef {{
 *   id: number,
 *   waterway: string,
 *   name?: string,
 *   intermittent?: true,
 *   culvert?: true,
 *   line: { lat: number, lon: number }[],
 * }} Waterway
 *
 * `intermittent` is OSM's `intermittent=yes` or `seasonal=yes`: a stream that
 * runs only part of the year, still a ford when it runs. `culvert` is a
 * `tunnel=*` stretch (`tunnel=culvert` above all): the water passes under the
 * trail, so crossing it is no ford.
 */

/**
 * The snapshot's `waterways.ways` from an Overpass `out geom` answer: id,
 * `waterway` value, name when OSM gives one, `intermittent` and `culvert`
 * when tagged, and the line, sorted by id.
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
		const tags = el.tags ?? {};
		const intermittent = tags.intermittent === 'yes' || tags.seasonal === 'yes';
		const culvert = tags.tunnel !== undefined && tags.tunnel !== 'no';
		out.push({
			id: el.id,
			waterway,
			...(name ? { name } : {}),
			...(intermittent ? { intermittent: /** @type {true} */ (true) } : {}),
			...(culvert ? { culvert: /** @type {true} */ (true) } : {}),
			line: el.geometry.map((/** @type {{ lat: number, lon: number }} */ g) => ({ lat: g.lat, lon: g.lon })),
		});
	}
	return out.sort((a, b) => a.id - b.id);
}

const M_PER_DEG_LAT = 110_574;
const EPS = 1e-9;

/** @typedef {{ lat: number, lon: number }} LatLon */

/**
 * Where segment a-b meets segment c-d: the fractions `t` along a-b and `u`
 * along c-d, ends included, or null when they do not meet (or run parallel).
 * Planar on a local equirectangular projection, ample over a few metres.
 *
 * @param {LatLon} a @param {LatLon} b @param {LatLon} c @param {LatLon} d
 * @returns {{ t: number, u: number } | null}
 */
export function segmentCrossing(a, b, c, d) {
	const k = 111_320 * Math.cos((a.lat * Math.PI) / 180);
	const xy = (/** @type {LatLon} */ p) => [(p.lon - a.lon) * k, (p.lat - a.lat) * M_PER_DEG_LAT];
	const [bx, by] = xy(b);
	const [cx, cy] = xy(c);
	const [dx, dy] = xy(d);
	const sx = dx - cx, sy = dy - cy;
	const den = bx * sy - by * sx;
	if (Math.abs(den) < EPS) return null;
	const t = (cx * sy - cy * sx) / den;
	const u = (cx * by - cy * bx) / den;
	if (t < -EPS || t > 1 + EPS || u < -EPS || u > 1 + EPS) return null;
	return { t: Math.min(1, Math.max(0, t)), u: Math.min(1, Math.max(0, u)) };
}

/**
 * Whether a trail through point `p` (from `a`, on to `b`) crosses a stream
 * through the same point (from `c`, on to `d`), rather than touching it and
 * turning back: the stream's two arms lie on opposite sides of the trail's
 * path through `p`, read as the order of the four directions around `p`.
 *
 * @param {LatLon} p @param {LatLon} a @param {LatLon} b @param {LatLon} c @param {LatLon} d
 */
export function crossesThrough(p, a, b, c, d) {
	const k = 111_320 * Math.cos((p.lat * Math.PI) / 180);
	const angle = (/** @type {LatLon} */ q) => Math.atan2((q.lat - p.lat) * M_PER_DEG_LAT, (q.lon - p.lon) * k);
	const turn = (/** @type {number} */ x) => ((x % (2 * Math.PI)) + 2 * Math.PI) % (2 * Math.PI);
	const from = angle(a);
	const span = turn(angle(b) - from);
	const inside = (/** @type {LatLon} */ q) => {
		const r = turn(angle(q) - from);
		return r > EPS && r < span - EPS;
	};
	return inside(c) !== inside(d);
}

/** @param {LatLon} a @param {LatLon} b @param {number} f @returns {LatLon} */
function lerp(a, b, f) {
	return { lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f };
}

/**
 * The positions along a walked path where an edge on a listed ford way
 * crosses a waterway, in metres from the path's start, ascending.
 *
 * Only a real crossing counts: the stream must continue on the far side, so
 * one that starts or ends on the trail, or touches it and bends back, gives
 * nothing. A crossing through a shared node is read once, from the edge that
 * reaches it (or the edge that leaves it, when the edge before is not on a
 * ford way). A culvert stretch passes under the trail and gives nothing, and
 * crossings closer together than `mergeM` are one.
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
	const pt = (/** @type {number} */ i) => ({ lat: points[i].lat, lon: points[i].lng });
	const braids = braidIds(waterways);
	/** @type {{ at: number, name: string | null, braid: boolean }[]} */
	const hits = [];
	for (let i = 0; i + 1 < points.length; i++) {
		if (!isFordEdge(i)) continue;
		const a = pt(i);
		const b = pt(i + 1);
		const len = cum[i + 1] - cum[i];
		for (const w of waterways) {
			if (w.culvert) continue;
			const line = w.line;
			for (let j = 1; j < line.length; j++) {
				const hit = segmentCrossing(a, b, line[j - 1], line[j]);
				if (!hit) continue;
				const atStart = hit.t < EPS, atEnd = hit.t > 1 - EPS;
				// A trail node on the stream is read from the edge that reaches it.
				if (atStart && i > 0 && isFordEdge(i - 1)) continue;
				// A stream vertex on the trail is read from the segment that reaches it.
				if (hit.u < EPS && j > 1) continue;
				const before = atStart ? (i > 0 ? pt(i - 1) : null) : a;
				const after = atEnd ? (i + 2 < points.length ? pt(i + 2) : null) : b;
				const up = hit.u < EPS ? (j > 1 ? line[j - 2] : null) : line[j - 1];
				const down = hit.u > 1 - EPS ? (j + 1 < line.length ? line[j + 1] : null) : line[j];
				if (!before || !after || !up || !down) continue;
				if (!crossesThrough(lerp(a, b, hit.t), before, after, up, down)) continue;
				hits.push({ at: cum[i] + hit.t * len, name: w.name ?? null, braid: braids.has(w.id) });
			}
		}
	}
	hits.sort((x, y) => x.at - y.at);
	/** @type {typeof hits} */
	const out = [];
	for (const h of hits) {
		const last = out[out.length - 1];
		if (last && h.at - last.at < mergeM) continue;
		const sameRun = last && h.name !== null && h.name === last.name && (h.braid || last.braid);
		if (sameRun && h.at - last.at < BRAID_MERGE_M) continue;
		out.push(h);
	}
	return out.map((h) => h.at);
}

/**
 * The waterways that are braids: both ends on another waterway of the same
 * name (within 1 m of one of its points), a side channel rather than a stream
 * of its own.
 *
 * @param {Waterway[]} waterways
 */
export function braidIds(waterways) {
	const near = (/** @type {LatLon} */ p, /** @type {Waterway} */ w) =>
		w.line.some((q) => Math.abs(q.lat - p.lat) * M_PER_DEG_LAT < 1 && Math.abs(q.lon - p.lon) * M_PER_DEG_LAT * Math.cos((p.lat * Math.PI) / 180) < 1);
	/** @type {Set<number>} */
	const out = new Set();
	for (const w of waterways) {
		if (!w.name) continue;
		const first = w.line[0], last = w.line[w.line.length - 1];
		if (waterways.some((o) => o.id !== w.id && o.name === w.name && near(first, o) && near(last, o))) out.add(w.id);
	}
	return out;
}
