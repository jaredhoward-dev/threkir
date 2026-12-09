// The scouting tool's network step, pure (issue #1431; method in #1430
// § "How the routes were found"): a park's OSM foot network as a junction
// graph the route search (`scout_routes.mjs`) walks.
//
//   - Trail ways: footway, path, track, cycleway, bridleway and pedestrian (a
//     car-free park drive or a pedestrian street; a plaza drawn as an area,
//     `area=yes`, is an outline, not a line anyone walks, so it is skipped),
//     minus any way the build's own foot-access rule refuses
//     (`footAccessRefusal`), so the scout never proposes a way the go-live
//     gate would stage. A bare
//     `highway=cycleway` is the one refusal the build lets a park lift
//     (`trail_review.foot_confirmed`), so it is kept, and reported as a check.
//   - Sidewalks (`footway=sidewalk|crossing`) are not trail. A run of them is
//     used only as a link of `LINK_MAX_M` or less between two trail nodes that
//     the trail itself joins only the long way round, or not at all.
//   - Near-miss junctions: a trail dead end within `NEAR_MISS_MAX_M` of
//     another trail node is joined. That is the gate's `JOIN_MAX_M`, so by
//     default every join the scout makes can be a `trail_review.joins` entry.
//
// Every join and sidewalk link is a "check this" item: each is a likely OSM
// fix. A caller may search wider (`nearMissMaxM`, `scout.mjs --join-max`) to
// see what mapping a gap would open up; a join wider than `JOIN_MAX_M` cannot
// go live, so it needs the path mapped, and `scout_routes.mjs` rates a lap
// that needs one Drop.
//
// Unit tests: scout_network.test.mjs.

import { JOIN_MAX_M, MOTOR_ACCESS_KEYS, MOTOR_ROADS, footAccessRefusal, footAccessWarning, haversineM, motorRoadClass, pedestrianMotorAccess } from './course_geometry.mjs';
import { connectorSpecs, connectorWays } from './land_manager_connectors.mjs';
import { publicParking } from './course_ends.mjs';

/** The OSM highway values a scout treats as trail (sidewalks among footways aside). */
export const SCOUT_HIGHWAYS = Object.freeze(['footway', 'path', 'track', 'cycleway', 'bridleway', 'pedestrian']);
/**
 * How far apart a trail dead end and another trail node may be for the scout
 * to join them by default: the gate's join limit, since a wider join can never
 * be a `trail_review.joins` entry (#1546: Frick, Franklin, Wissahickon and Van
 * Cortlandt picks leaned on 10.2-14.8 m joins under the old 15 m).
 */
export const NEAR_MISS_MAX_M = JOIN_MAX_M;
/** The longest sidewalk run the scout uses as a link between trail pieces (#1430). */
export const LINK_MAX_M = 400;

/**
 * @typedef {{ id: number, nodes: number[], tags?: Record<string, string> }} OsmWay
 * @typedef {{ lat: number, lon: number }} OsmNode
 * @typedef {{ id: string, kind: 'join' | 'link', nodes: [number, number], m: number, wayIds: number[], note: string }} CheckItem
 * @typedef {{ id: number, a: number, b: number, m: number, path: number[], wayIds: number[], checks: string[] }} Edge
 * @typedef {{
 *   nodes: Record<string, OsmNode>,
 *   edges: Edge[],
 *   adj: Map<number, number[]>,
 *   checks: CheckItem[],
 *   warnings: Array<{ wayId: number, reason: string, motor?: boolean }>,
 *   trailM: number,
 * }} Network
 */

/**
 * The Overpass QL for a park's foot network: every scouted highway (and the
 * sidewalks a link may use) inside an OSM boundary (`relation/<id>` or
 * `way/<id>`, as `park.json`'s `osm_boundary` names it), or within a radius of
 * a point.
 *
 * @param {{ boundary?: string, around?: { lat: number, lng: number, radiusM: number } }} where
 */
export function overpassQuery(where) {
	/** @type {string} */
	let scope;
	const head = ['[out:json][timeout:120];'];
	if (where.boundary) {
		const m = /^(relation|way)\/(\d+)$/.exec(where.boundary);
		if (!m) throw new Error(`boundary must be relation/<id> or way/<id>, not ${where.boundary}`);
		head.push(`${m[1] === 'relation' ? 'rel' : 'way'}(${m[2]});`, 'map_to_area->.park;');
		scope = '(area.park)';
	} else if (where.around) {
		const { lat, lng, radiusM } = where.around;
		if (![lat, lng, radiusM].every(Number.isFinite) || radiusM <= 0) throw new Error('around needs a lat, lng and a positive radius');
		scope = `(around:${Math.round(radiusM)},${lat},${lng})`;
	} else {
		throw new Error('scout needs a boundary or a point and radius');
	}
	return [
		...head,
		'(',
		`  way${scope}[highway~"^(${SCOUT_HIGHWAYS.join('|')})$"];`,
		// Roads with any motor-access key set to `no`; `classifyWay` keeps
		// the ones `motorRoadClass` finds closed to motors as trail.
		`  way${scope}[highway~"^(${MOTOR_ROADS.join('|')})$"][~"^(${MOTOR_ACCESS_KEYS.join('|')})$"~"^no$"];`,
		');',
		'out body;',
		'>;',
		'out skel qt;',
		// Public car parks, so a pick can say how far its start sits from one
		// (issue #1431); `center` stands in for a lot's outline.
		`nwr${scope}[amenity=parking];`,
		'out center;',
	].join('\n');
}

/**
 * Ways and nodes from an Overpass JSON response (`out body; >; out skel`),
 * and the public car parks in it (`amenity=parking`, kept by the gate's
 * `publicParking` on its own tags, with no grounds to judge it by here), each
 * at its `center`, the mean of its `geometry`, or its own position. A
 * response saved before the scout asked for car parks has none.
 *
 * @param {any} body
 * @returns {{ ways: OsmWay[], nodes: Record<string, OsmNode>, lots: Lot[] }}
 */
export function parseOverpass(body) {
	if (!body || !Array.isArray(body.elements)) throw new Error('Overpass response has no elements');
	/** @type {OsmWay[]} */
	const ways = [];
	/** @type {Record<string, OsmNode>} */
	const nodes = {};
	/** @type {Lot[]} */
	const lots = [];
	for (const el of body.elements) {
		if (el.tags?.amenity === 'parking' && Number.isInteger(el.id)) {
			const at = lotCentre(el);
			if (at && publicParking({ tags: el.tags })) lots.push({ id: `${el.type}/${el.id}`, lat: at.lat, lng: at.lng, tags: el.tags });
		} else if (el.type === 'node' && Number.isInteger(el.id) && Number.isFinite(el.lat) && Number.isFinite(el.lon)) {
			nodes[String(el.id)] = { lat: el.lat, lon: el.lon };
		} else if (el.type === 'way' && Number.isInteger(el.id) && Array.isArray(el.nodes) && el.nodes.length >= 2) {
			ways.push({ id: el.id, nodes: el.nodes, tags: el.tags ?? {} });
		}
	}
	return { ways, nodes, lots };
}

/** @typedef {{ id: string, lat: number, lng: number, tags: Record<string, string> }} Lot */

/** @param {any} el */
function lotCentre(el) {
	const c = el.center ?? (el.type === 'node' ? el : null);
	if (c && Number.isFinite(c.lat) && Number.isFinite(c.lon)) return { lat: c.lat, lng: c.lon };
	if (Array.isArray(el.geometry) && el.geometry.length > 0 && el.geometry.every((/** @type {any} */ g) => Number.isFinite(g?.lat) && Number.isFinite(g?.lon))) {
		const n = el.geometry.length;
		return { lat: el.geometry.reduce((/** @type {number} */ a, /** @type {any} */ g) => a + g.lat, 0) / n, lng: el.geometry.reduce((/** @type {number} */ a, /** @type {any} */ g) => a + g.lon, 0) / n };
	}
	return null;
}

/**
 * Adds a park's land-manager connectors (decisions § 2863) to the scout's
 * ways and nodes in place, each as a trail way along the land manager's line,
 * so a lap across one is rated like any other; the gate still holds each to
 * its caps. A connector whose end node is outside the scouted area is left
 * out; one with no fetched line is left out and returned in `unsourced`.
 * Null when no connector has both ends in the area.
 *
 * @param {OsmWay[]} ways
 * @param {Record<string, OsmNode>} nodes
 * @param {any} review the park's `trail_review`
 * @param {() => Record<string, import('./land_manager_connectors.mjs').LandManagerLine> | undefined} readLines the snapshot's
 *   `land_manager_lines`, read only when the park has a connector in the area
 * @returns {ReturnType<typeof connectorWays> | null}
 */
export function addLandManagerConnectors(ways, nodes, review, readLines) {
	const specs = connectorSpecs(review).filter((c) => c.nodes.every((id) => String(id) in nodes));
	if (specs.length === 0) return null;
	const built = connectorWays(specs, nodes, readLines());
	Object.assign(nodes, built.nodes);
	for (const w of built.ways) ways.push({ id: w.id, nodes: w.nodes, tags: w.tags });
	return built;
}

/**
 * How the scout uses a way: as `trail`, as a sidewalk `link` candidate, or not
 * at all (`skip`, with the reason). A road `motorRoadClass` finds closed to
 * motors (Percy Warner's car-free paved loops, `highway=service` with
 * `motor_vehicle=no`, decisions § 2826) is trail; one open to them is skipped. A `highway=pedestrian` way open to motor
 * traffic stays trail with a `motor` note: the build refuses it as
 * `trail_review.designated`, so it must be a road connector or refused.
 *
 * @param {Record<string, string>} tags
 * @returns {{ use: 'trail' | 'link' | 'skip', reason?: string, warning?: string, motor?: string }}
 */
export function classifyWay(tags) {
	const carFreeRoad = MOTOR_ROADS.includes(tags.highway) && motorRoadClass(tags) === null;
	if (!SCOUT_HIGHWAYS.includes(tags.highway) && !carFreeRoad) return { use: 'skip', reason: `highway=${tags.highway ?? '(none)'}` };
	if (tags.highway === 'pedestrian' && tags.area === 'yes') return { use: 'skip', reason: 'highway=pedestrian, area=yes' };
	const refusal = footAccessRefusal(tags);
	if (refusal !== null && refusal !== 'highway=cycleway') return { use: 'skip', reason: refusal };
	if (tags.highway === 'footway' && (tags.footway === 'sidewalk' || tags.footway === 'crossing')) return { use: 'link' };
	const warning = refusal ?? footAccessWarning(tags);
	const motor = pedestrianMotorAccess(tags);
	return {
		use: 'trail',
		...(warning === null ? {} : { warning }),
		...(motor === null ? {} : { motor: `highway=pedestrian open to motor traffic (${motor}): a trail_review.road_connectors entry, or refuse it` }),
	};
}

/**
 * Dijkstra over a node-level adjacency, bounded by `maxM`.
 *
 * @param {Map<number, Array<{ to: number, m: number }>>} adj
 * @param {number} from
 * @param {number} maxM
 * @param {(id: number) => boolean} [expand] whether to search on from a reached node
 */
function nearby(adj, from, maxM, expand = () => true) {
	/** @type {Map<number, { m: number, prev: number | null }>} */
	const best = new Map([[from, { m: 0, prev: null }]]);
	const open = [from];
	const done = new Set();
	while (open.length > 0) {
		open.sort((x, y) => /** @type {any} */ (best.get(x)).m - /** @type {any} */ (best.get(y)).m);
		const u = /** @type {number} */ (open.shift());
		if (done.has(u)) continue;
		done.add(u);
		if (u !== from && !expand(u)) continue;
		const mu = /** @type {any} */ (best.get(u)).m;
		for (const { to, m } of adj.get(u) ?? []) {
			const d = mu + m;
			if (d > maxM) continue;
			const seen = best.get(to);
			if (!seen || d < seen.m) {
				best.set(to, { m: d, prev: u });
				open.push(to);
			}
		}
	}
	return best;
}

/**
 * Adds the undirected step a-b, unless the pair already has one: two OSM
 * ways over the same nodes (a duplicate, or a route drawn on top of a path)
 * are one piece of ground, as the gate's edge key counts them, and two
 * parallel steps would let an out-and-back pass for a loop.
 *
 * @param {Map<number, Array<{ to: number, m: number, wayId: number | null, check: string | null }>>} adj
 * @param {number} a
 * @param {number} b
 * @param {number} m
 * @param {number | null} wayId
 * @param {string | null} check
 * @returns {boolean} whether the step was added
 */
function addStep(adj, a, b, m, wayId, check) {
	if ((adj.get(a) ?? []).some((s) => s.to === b)) return false;
	for (const [x, y] of [
		[a, b],
		[b, a],
	]) {
		const list = adj.get(x);
		const step = { to: y, m, wayId, check };
		if (list) list.push(step);
		else adj.set(x, [step]);
	}
	return true;
}

/**
 * The scout's junction graph for a park's ways and nodes.
 *
 * @param {{ ways: OsmWay[], nodes: Record<string, OsmNode>, excludeWayIds?: number[], nearMissMaxM?: number, linkMaxM?: number }} input
 * @returns {Network}
 */
export function buildNetwork({ ways, nodes, excludeWayIds = [], nearMissMaxM = NEAR_MISS_MAX_M, linkMaxM = LINK_MAX_M }) {
	const pt = (/** @type {number} */ id) => {
		const n = nodes[String(id)];
		return { lat: n.lat, lng: n.lon };
	};
	const hasNode = (/** @type {number} */ id) => String(id) in nodes;
	const excluded = new Set(excludeWayIds);
	/** @type {Map<number, Array<{ to: number, m: number, wayId: number | null, check: string | null }>>} */
	const trail = new Map();
	/** @type {Map<number, Array<{ to: number, m: number, wayId: number }>>} */
	const sidewalk = new Map();
	/** @type {Array<{ wayId: number, reason: string, motor?: boolean }>} */
	const warnings = [];
	let trailM = 0;
	for (const way of ways) {
		if (excluded.has(way.id)) continue;
		const c = classifyWay(way.tags ?? {});
		if (c.use === 'skip') continue;
		if (c.warning) warnings.push({ wayId: way.id, reason: c.warning });
		if (c.motor) warnings.push({ wayId: way.id, reason: c.motor, motor: true });
		for (let i = 1; i < way.nodes.length; i++) {
			const [a, b] = [way.nodes[i - 1], way.nodes[i]];
			if (a === b || !hasNode(a) || !hasNode(b)) continue;
			const m = haversineM(pt(a), pt(b));
			if (c.use === 'trail') {
				if (addStep(trail, a, b, m, way.id, null)) trailM += m;
			} else {
				for (const [x, y] of [
					[a, b],
					[b, a],
				]) {
					const list = sidewalk.get(x) ?? [];
					list.push({ to: y, m, wayId: way.id });
					sidewalk.set(x, list);
				}
			}
		}
	}

	/** @type {CheckItem[]} */
	const checks = [];

	// Near-miss junctions: a dead end, and the nearest trail node within
	// reach that the trail does not already join to it nearby.
	const trailIds = [...trail.keys()];
	const maxLat = Math.max(0, ...trailIds.map((id) => Math.abs(nodes[String(id)].lat)));
	const cellDeg = nearMissMaxM / (111320 * Math.max(Math.cos((Math.min(maxLat, 85) * Math.PI) / 180), 0.05));
	/** @type {Map<string, number[]>} */
	const grid = new Map();
	const cellOf = (/** @type {number} */ id) => [Math.floor(nodes[String(id)].lat / cellDeg), Math.floor(nodes[String(id)].lon / cellDeg)];
	for (const id of trailIds) {
		const key = cellOf(id).join(',');
		const list = grid.get(key);
		if (list) list.push(id);
		else grid.set(key, [id]);
	}
	const deadEnds = trailIds.filter((id) => new Set((trail.get(id) ?? []).map((s) => s.to)).size === 1).sort((x, y) => x - y);
	const joined = new Set();
	for (const d of deadEnds) {
		const local = nearby(/** @type {any} */ (trail), d, 3 * nearMissMaxM);
		const [r, c] = cellOf(d);
		let best = null;
		let bestM = Infinity;
		for (let dr = -1; dr <= 1; dr++) {
			for (let dc = -1; dc <= 1; dc++) {
				for (const id of grid.get(`${r + dr},${c + dc}`) ?? []) {
					if (id === d || local.has(id)) continue;
					const m = haversineM(pt(d), pt(id));
					if (m <= nearMissMaxM && (m < bestM || (m === bestM && best !== null && id < best))) {
						best = id;
						bestM = m;
					}
				}
			}
		}
		if (best === null) continue;
		const key = d < best ? `${d}-${best}` : `${best}-${d}`;
		if (joined.has(key)) continue;
		joined.add(key);
		const id = `join-${checks.length + 1}`;
		checks.push({
			id,
			kind: 'join',
			nodes: [d, best],
			m: bestM,
			wayIds: [],
			note:
				bestM > JOIN_MAX_M
					? `near-miss junction ${bestM.toFixed(1)} m wide, over the gate's ${JOIN_MAX_M} m join: map the path in OSM`
					: `near-miss junction ${bestM.toFixed(1)} m wide: join it in OSM, or list it in trail_review.joins`,
		});
		addStep(trail, d, best, bestM, null, id);
	}

	// Sidewalk links, shortest first: a sidewalk run between two trail nodes
	// is kept only when the trail between them is over twice as long (or
	// missing), so a sidewalk beside a trail never stands in for it.
	const attach = new Set([...sidewalk.keys()].filter((id) => trail.has(id)));
	/** @type {Array<{ a: number, b: number, m: number, path: number[] }>} */
	const candidates = [];
	for (const a of [...attach].sort((x, y) => x - y)) {
		const reach = nearby(/** @type {any} */ (sidewalk), a, linkMaxM, (id) => !attach.has(id));
		for (const [b, { m }] of reach) {
			if (b <= a || !attach.has(b)) continue;
			/** @type {number[]} */
			const path = [];
			for (let at = /** @type {number | null} */ (b); at !== null; at = /** @type {any} */ (reach.get(at)).prev) path.unshift(at);
			candidates.push({ a, b, m, path });
		}
	}
	candidates.sort((x, y) => x.m - y.m || x.a - y.a || x.b - y.b);
	for (const cand of candidates) {
		const viaTrail = nearby(/** @type {any} */ (trail), cand.a, 2 * cand.m).get(cand.b);
		if (viaTrail) continue;
		const id = `link-${checks.length + 1}`;
		/** @type {Set<number>} */
		const wayIds = new Set();
		for (let i = 1; i < cand.path.length; i++) {
			const step = (sidewalk.get(cand.path[i - 1]) ?? []).find((s) => s.to === cand.path[i]);
			if (step) {
				wayIds.add(step.wayId);
				addStep(trail, cand.path[i - 1], cand.path[i], step.m, step.wayId, id);
			}
		}
		checks.push({
			id,
			kind: 'link',
			nodes: [cand.a, cand.b],
			m: cand.m,
			wayIds: [...wayIds].sort((x, y) => x - y),
			note: `${Math.round(cand.m)} m of sidewalk links two trail pieces: check it is open on foot, or map the trail link`,
		});
	}

	return { ...compress(trail, nodes), checks, warnings, trailM };
}

/**
 * Collapses a node-level adjacency into a junction graph: one edge per chain
 * of degree-2 nodes, carrying its length, node path, ways and checks.
 *
 * @param {Map<number, Array<{ to: number, m: number, wayId: number | null, check: string | null }>>} adj
 * @param {Record<string, OsmNode>} nodes
 */
function compress(adj, nodes) {
	const degree = (/** @type {number} */ id) => (adj.get(id) ?? []).length;
	const junction = new Set([...adj.keys()].filter((id) => degree(id) !== 2));
	/** @type {Set<string>} */
	const used = new Set();
	const stepKey = (/** @type {number} */ a, /** @type {number} */ b, /** @type {number} */ i) => `${a}>${b}#${i}`;
	/** @type {Edge[]} */
	const edges = [];
	/** @type {Map<number, number[]>} */
	const jAdj = new Map();
	const walk = (/** @type {number} */ start, /** @type {number} */ i) => {
		const steps = adj.get(start) ?? [];
		if (used.has(stepKey(start, steps[i].to, i))) return;
		const path = [start];
		let m = 0;
		/** @type {Set<number>} */
		const wayIds = new Set();
		/** @type {Set<string>} */
		const checks = new Set();
		let at = start;
		let step = steps[i];
		let idx = i;
		for (;;) {
			used.add(stepKey(at, step.to, idx));
			const back = (adj.get(step.to) ?? []).findIndex((s, k) => s.to === at && s.m === step.m && !used.has(stepKey(step.to, at, k)));
			if (back >= 0) used.add(stepKey(step.to, at, back));
			m += step.m;
			if (step.wayId !== null) wayIds.add(step.wayId);
			if (step.check !== null) checks.add(step.check);
			path.push(step.to);
			const prev = at;
			at = step.to;
			if (junction.has(at)) break;
			const nextIdx = (adj.get(at) ?? []).findIndex((s, k) => !used.has(stepKey(at, s.to, k)) && !(s.to === prev && k === back));
			if (nextIdx < 0) break;
			idx = nextIdx;
			step = /** @type {any} */ (adj.get(at))[nextIdx];
		}
		const edge = { id: edges.length, a: start, b: at, m, path, wayIds: [...wayIds].sort((x, y) => x - y), checks: [...checks].sort() };
		edges.push(edge);
		for (const end of new Set([edge.a, edge.b])) {
			const list = jAdj.get(end);
			if (list) list.push(edge.id);
			else jAdj.set(end, [edge.id]);
		}
	};
	const order = [...adj.keys()].sort((x, y) => x - y);
	for (const id of order) if (junction.has(id)) (adj.get(id) ?? []).forEach((_, i) => walk(id, i));
	// A ring with no junction on it: start it at its lowest node.
	for (const id of order) {
		if (junction.has(id) || (adj.get(id) ?? []).every((s, i) => used.has(stepKey(id, s.to, i)))) continue;
		junction.add(id);
		walk(id, 0);
	}
	/** @type {Record<string, OsmNode>} */
	const kept = {};
	for (const e of edges) for (const id of e.path) kept[String(id)] = nodes[String(id)];
	return { nodes: kept, edges, adj: jAdj };
}
