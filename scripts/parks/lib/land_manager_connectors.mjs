// Land-manager connectors (decisions § 2863): where OSM leaves a gap in a
// trail wider than a join may close (`JOIN_MAX_M`), but the land manager's own
// trail layer draws the trail continuous across it, the course may cross the
// gap on that layer's line. The NPS Public Trails layer is the usual source;
// a USFS or state layer served by an ArcGIS FeatureServer works the same way.
//
// `park.json` names each connector in `trail_review.land_manager_connectors`:
// the two OSM nodes it joins, the layer URL and feature id it is drawn from,
// and a reason. `fetch_snapshot.mjs` fetches each cited feature's line into the
// snapshot's `land_manager_lines` (with the date it was queried), and the build
// turns each connector into a synthetic way: the OSM end node, the cited line
// between the points nearest each end, the other OSM end node. Its geometry is
// the land manager's, never a straight step drawn here.
//
// The gate holds every connector, and every stretch a course walks on
// connectors chained end to end, to `LAND_MANAGER_CONNECTOR_MAX_M` in one go;
// every connector to a source that was fetched, to both ends lying within
// `ON_LINE_MAX_M` of the cited line, and to no motor road running across it;
// and each course to `LAND_MANAGER_SHARE_MAX` of its length on connectors.
// Failures fail `join_gap`, the check a too-wide join already fails: a connector
// is the general case of a join.
//
// Land-manager realignments (decisions § 2871) are the other case: OSM maps
// the trail, but draws a stretch of it off the land manager's line. A
// `trail_review.land_manager_realignments` entry names the OSM way, two of its
// nodes, the cited layer and feature, and a reason; the build walks the cited
// line between the two nodes instead of the OSM geometry, under the OSM way's
// id and tags, so the course still cites the OSM way. The gate holds each to
// both ends within `ON_LINE_MAX_M` of the line, the OSM way's name matching
// the line's trail name (or a cited alias), the two lengths within
// `REALIGNMENT_LENGTH_TOLERANCE` of each other, `REALIGNMENT_MAX_M` in one go,
// no junction dropped and no motor road across it; and each course to
// `LAND_MANAGER_SHARE_MAX` on connectors and realignments together.

import { haversineM } from './course_geometry.mjs';
import { joinKey, joinRoadCrossings } from './join_roads.mjs';

/** The NPS Public Trails layer, the source the first connectors cite. */
export const NPS_PUBLIC_TRAILS_URL = 'https://mapservices.nps.gov/arcgis/rest/services/NationalDatasets/NPS_Public_Trails/FeatureServer/0';

/**
 * The longest a connector may run. The same bound as `ROAD_CONNECTOR_MAX_M`:
 * a connector links two pieces of mapped trail; a longer stretch is a trail
 * OSM does not have at all, which should be mapped, not borrowed.
 */
export const LAND_MANAGER_CONNECTOR_MAX_M = 250;

/**
 * The share of a course's length it may run on connectors, all together.
 * Tighter than `ROAD_SHARE_MAX` (15 %): a road is mapped with its tags, but a
 * connector's ground is unseen by OSM (no surface, access, crossing or
 * waterway data), so only a small part of a course may rest on it. A 5K may
 * carry 250 m, one connector at the cap; a half about 1 km.
 */
export const LAND_MANAGER_SHARE_MAX = 0.05;

/**
 * How far each end node may lie from the cited line; the points between the
 * ends are the cited line's own, so only the ends are checked. `JOIN_MAX_M`'s
 * reasoning: within a phone's GPS error the OSM node is on the land manager's
 * trail; further, the two sources disagree about where the trail is.
 */
export const ON_LINE_MAX_M = 10;

/** First synthetic node id; connector `i`'s nodes count down from `-(i + 1) * 100000`. */
const NODE_ID_BLOCK = 100000;

/**
 * Realignment `i`'s synthetic nodes count down from
 * `-(REALIGNMENT_BLOCK_OFFSET + i + 1) * NODE_ID_BLOCK`, clear of any
 * connector's.
 */
const REALIGNMENT_BLOCK_OFFSET = 5000;

/**
 * The longest stretch one realignment may redraw. A realignment moves trail
 * OSM already maps (its name, tags and junctions stay OSM's), so it is not
 * held to `LAND_MANAGER_CONNECTOR_MAX_M`, which bounds ground OSM has none
 * of; but past a kilometre the two sources disagree about a whole trail, not
 * a stretch of it, and that is a mapping question to settle first.
 */
export const REALIGNMENT_MAX_M = 1000;

/**
 * How far the cited stretch's length may differ from the OSM stretch's, as a
 * share of the OSM one. A line drawn a little to one side is about as long as
 * the other; a much shorter or longer one means the sources disagree about
 * the trail's shape (a switchback one has and the other lacks), not only its
 * place, and neither can be preferred from the desk.
 */
export const REALIGNMENT_LENGTH_TOLERANCE = 0.25;

/**
 * @typedef {{ lat: number, lon: number, ele?: number | null }} Node
 * @typedef {{ nodes: number[], layer_url: string, feature_id: number, reason: string }} ConnectorSpec
 * @typedef {{ layer_url: string, feature_id: number, name: string | null, queried_at: string, coordinates: Array<[number, number]> }} LandManagerLine
 * @typedef {{ id: number, nodes: number[], tags: Record<string, string>, connector: true, spec: ConnectorSpec, lengthM: number, endOffM: number[], lineRef: string }} ConnectorWay
 * @typedef {{ way: number, nodes: number[], layer_url: string, feature_id: number, reason: string, name_alias_source?: string }} RealignmentSpec
 * @typedef {{ id: number, nodes: number[], tags: Record<string, string>, realigned: true, spec: RealignmentSpec, lengthM: number, osmLengthM: number, endOffM: number[], lineRef: string, lineName: string | null, droppedJunctions: number[] }} RealignedWay
 */

/**
 * The key a cited feature is stored under in the snapshot's `land_manager_lines`.
 *
 * @param {string} layerUrl
 * @param {number} featureId
 */
export function lineKey(layerUrl, featureId) {
	return `${layerUrl}#${featureId}`;
}

/**
 * The park's `trail_review.land_manager_connectors`, checked for shape. Throws
 * on a malformed entry, so a bad spec stops the build, as a bad join does.
 * An entry naming no layer or feature is not malformed here: it is a
 * connector with no source, which the gate refuses by name.
 *
 * @param {any} review
 * @returns {ConnectorSpec[]}
 */
export function connectorSpecs(review) {
	const list = review?.land_manager_connectors ?? [];
	if (!Array.isArray(list)) throw new Error('trail_review land_manager_connectors must be a list');
	/** @type {Set<string>} */
	const seen = new Set();
	return list.map((c, i) => {
		const pair = c?.nodes;
		if (!Array.isArray(pair) || pair.length !== 2 || !pair.every((n) => Number.isInteger(n) && n > 0) || pair[0] === pair[1]) {
			throw new Error(`trail_review land_manager_connector ${i + 1} must name two different OSM node ids`);
		}
		if (typeof c.reason !== 'string' || c.reason.trim() === '') throw new Error(`trail_review land_manager_connector ${pair.join('-')} needs a reason`);
		const key = joinKey(pair);
		if (seen.has(key)) throw new Error(`trail_review land_manager_connectors ${pair.join('-')} twice`);
		seen.add(key);
		return { nodes: [pair[0], pair[1]], layer_url: c.layer_url, feature_id: c.feature_id, reason: c.reason };
	});
}

/**
 * The ArcGIS query URL for one cited feature, as GeoJSON in WGS 84.
 *
 * @param {string} layerUrl
 * @param {number} featureId
 */
export function featureQueryUrl(layerUrl, featureId) {
	const params = new URLSearchParams({ objectIds: String(featureId), outFields: 'OBJECTID,TRLNAME', outSR: '4326', f: 'geojson' });
	return `${layerUrl}/query?${params}`;
}

/**
 * One cited feature's line from an ArcGIS GeoJSON answer. A multi-part line
 * is refused: a connector is drawn along one continuous line, and joining its
 * parts would be drawing the gap here. Throws on anything malformed.
 *
 * @param {unknown} body
 * @param {string} layerUrl
 * @param {number} featureId
 * @param {string} queriedAt YYYY-MM-DD
 * @returns {LandManagerLine}
 */
export function parseLandManagerLine(body, layerUrl, featureId, queriedAt) {
	const features = /** @type {any} */ (body)?.features;
	if (!Array.isArray(features)) throw new Error(`${lineKey(layerUrl, featureId)}: the answer has no features list`);
	const f = features.find((/** @type {any} */ x) => x?.id === featureId || x?.properties?.OBJECTID === featureId);
	if (!f) throw new Error(`${lineKey(layerUrl, featureId)}: the layer has no such feature`);
	if (f.geometry?.type !== 'LineString') throw new Error(`${lineKey(layerUrl, featureId)}: a connector cites one LineString, got ${f.geometry?.type ?? 'no geometry'}`);
	const coordinates = f.geometry.coordinates;
	if (!Array.isArray(coordinates) || coordinates.length < 2) throw new Error(`${lineKey(layerUrl, featureId)}: the line has fewer than two points`);
	for (const c of coordinates) {
		if (!Array.isArray(c) || !Number.isFinite(c[0]) || !Number.isFinite(c[1]) || Math.abs(c[0]) > 180 || Math.abs(c[1]) > 90) {
			throw new Error(`${lineKey(layerUrl, featureId)}: the line has a malformed point`);
		}
	}
	const name = typeof f.properties?.TRLNAME === 'string' && f.properties.TRLNAME.trim() !== '' ? f.properties.TRLNAME.trim() : null;
	return {
		layer_url: layerUrl,
		feature_id: featureId,
		name,
		queried_at: queriedAt,
		coordinates: coordinates.map((/** @type {number[]} */ c) => /** @type {[number, number]} */ ([round7(c[0]), round7(c[1])])),
	};
}

/** @param {number} x */
function round7(x) {
	return Math.round(x * 1e7) / 1e7;
}

/**
 * The point on a polyline nearest `p`, on a local flat plane: which segment,
 * how far along it (0-1), the point and its distance in metres.
 *
 * @param {{ lat: number, lon: number }} p
 * @param {Array<[number, number]>} line [lon, lat] pairs
 */
export function nearestOnLine(p, line) {
	const kx = 111320 * Math.cos((p.lat * Math.PI) / 180);
	const ky = 110540;
	let best = { seg: 0, t: 0, m: Infinity, lon: line[0][0], lat: line[0][1] };
	for (let i = 1; i < line.length; i++) {
		const ax = (line[i - 1][0] - p.lon) * kx;
		const ay = (line[i - 1][1] - p.lat) * ky;
		const bx = (line[i][0] - p.lon) * kx;
		const by = (line[i][1] - p.lat) * ky;
		const dx = bx - ax;
		const dy = by - ay;
		const len2 = dx * dx + dy * dy;
		const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, -(ax * dx + ay * dy) / len2));
		const m = Math.hypot(ax + t * dx, ay + t * dy);
		if (m < best.m) {
			best = {
				seg: i - 1,
				t,
				m,
				lon: line[i - 1][0] + t * (line[i][0] - line[i - 1][0]),
				lat: line[i - 1][1] + t * (line[i][1] - line[i - 1][1]),
			};
		}
	}
	return best;
}

/**
 * The cited line between the points on it nearest `a` and `b`, in the
 * direction from `a` to `b`: the inner points (dropping any on an end or
 * repeating the one before), each step's length from `a` through the inner
 * points to `b`, the total, and how far each end lies off the line.
 *
 * @param {{ lat: number, lon: number }} a
 * @param {{ lat: number, lon: number }} b
 * @param {Array<[number, number]>} coordinates [lon, lat] pairs
 */
function alongLine(a, b, coordinates) {
	const pa = nearestOnLine(a, coordinates);
	const pb = nearestOnLine(b, coordinates);
	const forward = pa.seg < pb.seg || (pa.seg === pb.seg && pa.t <= pb.t);
	const [from, to] = forward ? [pa, pb] : [pb, pa];
	/** @type {Array<{ lat: number, lon: number }>} */
	let inner = [{ lat: from.lat, lon: from.lon }];
	for (let k = from.seg + 1; k <= to.seg; k++) inner.push({ lat: coordinates[k][1], lon: coordinates[k][0] });
	inner.push({ lat: to.lat, lon: to.lon });
	if (!forward) inner = inner.reverse();
	/** @type {Array<{ lat: number, lon: number }>} */
	const path = [];
	let prev = { lat: a.lat, lon: a.lon };
	for (const p of inner) {
		if (haversineM({ lat: p.lat, lng: p.lon }, { lat: prev.lat, lng: prev.lon }) < 0.5) continue;
		if (haversineM({ lat: p.lat, lng: p.lon }, { lat: b.lat, lng: b.lon }) < 0.5) continue;
		path.push(p);
		prev = p;
	}
	const all = [a, ...path, b];
	const steps = all.slice(1).map((p, k) => haversineM({ lat: all[k].lat, lng: all[k].lon }, { lat: p.lat, lng: p.lon }));
	return { path, steps, lengthM: steps.reduce((s, m) => s + m, 0), endOffM: [pa.m, pb.m] };
}

/**
 * Each connector as a synthetic way and its synthetic nodes: the first OSM
 * node, the cited line from the point nearest it to the point nearest the
 * other, the other OSM node. The way is tagged as a path carrying the layer's
 * trail name, so the route guide names it as the trail the land manager
 * draws; `connector: true` marks it for the trail review, the gate and the
 * manifest. Elevation on its inner nodes is interpolated between the two end
 * nodes by distance (a connector is at most `LAND_MANAGER_CONNECTOR_MAX_M`).
 *
 * A connector whose source was not fetched is returned with no way, and its
 * reason, so the gate can stage the park naming it; the build never refuses
 * on what the gate decides.
 *
 * @param {ConnectorSpec[]} specs
 * @param {Record<string, Node>} nodes the snapshot's OSM nodes
 * @param {Record<string, LandManagerLine> | undefined} lines the snapshot's `land_manager_lines`
 * @returns {{ ways: ConnectorWay[], nodes: Record<string, Node>, unsourced: Array<{ spec: ConnectorSpec, why: string }> }}
 */
export function connectorWays(specs, nodes, lines) {
	/** @type {ConnectorWay[]} */
	const ways = [];
	/** @type {Record<string, Node>} */
	const added = {};
	/** @type {Array<{ spec: ConnectorSpec, why: string }>} */
	const unsourced = [];
	specs.forEach((spec, i) => {
		const [a, b] = spec.nodes.map((id) => {
			const n = nodes[String(id)];
			if (!n) throw new Error(`trail_review land_manager_connector node ${id} is missing from the snapshot`);
			return n;
		});
		if (typeof spec.layer_url !== 'string' || !/^https:\/\/\S+\/FeatureServer\/\d+$/.test(spec.layer_url) || !Number.isInteger(spec.feature_id)) {
			unsourced.push({ spec, why: 'names no land-manager layer URL and feature id' });
			return;
		}
		const ref = lineKey(spec.layer_url, spec.feature_id);
		const line = lines?.[ref];
		if (!line || !Array.isArray(line.coordinates) || line.coordinates.length < 2 || typeof line.queried_at !== 'string') {
			unsourced.push({ spec, why: `has no fetched line for ${ref}; run fetch_snapshot.mjs --land-manager-lines-only` });
			return;
		}
		const { path, steps, lengthM, endOffM } = alongLine(a, b, line.coordinates);
		/** @type {number[]} */
		const ids = [];
		let along = 0;
		path.forEach((p, k) => {
			along += steps[k];
			const id = -((i + 1) * NODE_ID_BLOCK + k + 1);
			const ele = a.ele != null && b.ele != null && lengthM > 0 ? Math.round((a.ele + (b.ele - a.ele) * (along / lengthM)) * 10) / 10 : null;
			added[String(id)] = { lat: round7(p.lat), lon: round7(p.lon), ...(ele === null ? {} : { ele }) };
			ids.push(id);
		});
		ways.push({
			id: -(i + 1) * NODE_ID_BLOCK,
			nodes: [spec.nodes[0], ...ids, spec.nodes[1]],
			tags: { highway: 'path', ...(line.name ? { name: line.name } : {}) },
			connector: true,
			spec,
			lengthM,
			endOffM,
			lineRef: ref,
		});
	});
	return { ways, nodes: added, unsourced };
}

/**
 * Failures that belong to the park: a connector with no fetched source, one
 * longer than `LAND_MANAGER_CONNECTOR_MAX_M`, one with an end node more than
 * `ON_LINE_MAX_M` off the cited line, and one a motor road runs across (from
 * the snapshot's `join_roads`, fetched for connectors as for joins; missing
 * stages the park on `source_data`).
 *
 * @param {ReturnType<typeof connectorWays>} built
 * @param {Record<string, Node>} nodes OSM and synthetic nodes together
 * @param {{ joins?: string[], roads?: import('./join_roads.mjs').JoinRoad[] } | undefined} joinRoads
 * @returns {Array<{ check: string, detail: string }>}
 */
export function gateParkConnectors(built, nodes, joinRoads) {
	/** @type {Array<{ check: string, detail: string }>} */
	const out = [];
	for (const u of built.unsourced) {
		out.push({ check: 'join_gap', detail: `land-manager connector ${u.spec.nodes.join('-')} ${u.why}` });
	}
	if (built.ways.length === 0) return out;
	const fetched = new Set(Array.isArray(joinRoads?.joins) ? joinRoads.joins : []);
	const roads = Array.isArray(joinRoads?.roads) ? joinRoads.roads : null;
	for (const w of built.ways) {
		const name = `land-manager connector ${w.spec.nodes.join('-')}`;
		if (w.lengthM > LAND_MANAGER_CONNECTOR_MAX_M) {
			out.push({ check: 'join_gap', detail: `${name} runs ${Math.round(w.lengthM)} m, over ${LAND_MANAGER_CONNECTOR_MAX_M} m` });
		}
		const off = w.endOffM.map((m, k) => ({ m, node: w.spec.nodes[k] })).filter((e) => e.m > ON_LINE_MAX_M);
		for (const e of off) {
			out.push({ check: 'join_gap', detail: `${name}: node ${e.node} lies ${e.m.toFixed(1)} m from the cited line ${w.lineRef}, over ${ON_LINE_MAX_M} m` });
		}
		if (roads === null || !fetched.has(joinKey(w.spec.nodes))) {
			out.push({ check: 'source_data', detail: `no join_roads fetched for ${name}; run fetch_snapshot.mjs --join-roads-only` });
			continue;
		}
		for (let k = 1; k < w.nodes.length; k++) {
			const [p, q] = [nodes[String(w.nodes[k - 1])], nodes[String(w.nodes[k])]];
			for (const r of joinRoadCrossings(p, q, roads)) {
				out.push({ check: 'join_gap', detail: `${name} crosses ${r.name ?? `an unnamed ${r.highway} road`} (way ${r.id}); map the trail's crossing in OSM instead` });
			}
		}
	}
	return out;
}

/**
 * The stretches of `sequence` on connector ways, each the consecutive
 * connector edges walked in one go: two connectors that meet at a node, or
 * one walked out and back, are one stretch, as `roadConnectorRuns` measures a
 * road.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true }>} ways
 * @returns {Array<{ fromM: number, lengthM: number, connectors: number[][] }>}
 */
export function connectorRuns(sequence, nodes, ways) {
	/** @type {Map<string, { id: number, nodes: number[], spec?: ConnectorSpec }>} */
	const byEdge = new Map();
	for (const w of ways) {
		if (!w.connector) continue;
		for (let i = 1; i < w.nodes.length; i++) byEdge.set(joinKey([w.nodes[i - 1], w.nodes[i]]), w);
	}
	/** @type {Array<{ fromM: number, lengthM: number, connectors: number[][], ids: Set<number> }>} */
	const runs = [];
	let walked = 0;
	let open = false;
	for (let i = 1; i < sequence.length; i++) {
		const [a, b] = [nodes[String(sequence[i - 1])], nodes[String(sequence[i])]];
		const step = haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
		const way = byEdge.get(joinKey([sequence[i - 1], sequence[i]]));
		if (way) {
			const ends = way.spec?.nodes ?? [way.nodes[0], way.nodes[way.nodes.length - 1]];
			const last = runs[runs.length - 1];
			if (open && last) last.lengthM += step;
			else runs.push({ fromM: walked, lengthM: step, connectors: [], ids: new Set() });
			const run = runs[runs.length - 1];
			if (!run.ids.has(way.id)) {
				run.ids.add(way.id);
				run.connectors.push(ends);
			}
		}
		open = way !== undefined;
		walked += step;
	}
	return runs.map(({ fromM, lengthM, connectors }) => ({ fromM, lengthM, connectors }));
}

/**
 * Metres of `sequence` on connector ways.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true }>} ways
 */
export function connectorMetres(sequence, nodes, ways) {
	return connectorRuns(sequence, nodes, ways).reduce((m, r) => m + r.lengthM, 0);
}

/**
 * The course failures for each stretch on connectors longer than
 * `LAND_MANAGER_CONNECTOR_MAX_M` in one go. The park gate holds each connector
 * to the cap alone; this holds the walked run, so two connectors chained at a
 * node cannot together bridge what neither may alone.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true }>} ways
 * @returns {Array<{ check: string, detail: string }>}
 */
export function connectorRunFailures(sequence, nodes, ways) {
	return connectorRuns(sequence, nodes, ways)
		.filter((r) => r.lengthM > LAND_MANAGER_CONNECTOR_MAX_M)
		.map((r) => ({
			check: 'join_gap',
			detail: `runs ${Math.round(r.lengthM)} m on land-manager connector${r.connectors.length > 1 ? 's' : ''} ${r.connectors.map((c) => c.join('-')).join(', ')} in one go at ${Math.round(r.fromM)} m, over ${LAND_MANAGER_CONNECTOR_MAX_M} m`,
		}));
}

/**
 * The course failure when connectors and realigned stretches together make up
 * more than `LAND_MANAGER_SHARE_MAX` of it, or null. A realigned stretch
 * counts with the connectors: on both, the line a runner follows is the land
 * manager's and not OSM's (decisions § 2871).
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true, realigned?: true }>} ways
 * @param {number} lengthM
 */
export function connectorShareFailure(sequence, nodes, ways, lengthM) {
	const connectorM = connectorMetres(sequence, nodes, ways);
	const realignedM = realignedMetres(sequence, nodes, ways);
	const m = connectorM + realignedM;
	if (lengthM <= 0 || m / lengthM <= LAND_MANAGER_SHARE_MAX) return null;
	const what = realignedM === 0 ? 'land-manager connectors' : connectorM === 0 ? 'land-manager realignments' : 'land-manager connectors and realignments';
	return {
		check: 'join_gap',
		detail: `${Math.round((m / lengthM) * 1000) / 10} % of the course runs on ${what}, over ${LAND_MANAGER_SHARE_MAX * 100} %`,
	};
}

/**
 * The features to fetch for a park's connectors, one per cited
 * `<layer url>#<feature id>`, in the order first cited. An entry naming no
 * layer or feature is left out: the gate refuses it by name.
 *
 * @param {Array<{ layer_url: string, feature_id: number }>} specs connector and realignment specs
 * @returns {Array<{ key: string, layer_url: string, feature_id: number }>}
 */
export function landManagerLineRequests(specs) {
	/** @type {Map<string, { key: string, layer_url: string, feature_id: number }>} */
	const out = new Map();
	for (const c of specs) {
		if (typeof c.layer_url !== 'string' || !Number.isInteger(c.feature_id)) continue;
		const key = lineKey(c.layer_url, c.feature_id);
		if (!out.has(key)) out.set(key, { key, layer_url: c.layer_url, feature_id: c.feature_id });
	}
	return [...out.values()];
}

/**
 * The circle to search for motor roads round each built connector, in the
 * shape `joinRoadsQuery` takes for a join: the two ends, and a `gapM` twice
 * the farthest any point of the connector lies from the ends' midpoint, so
 * the circle holds a connector that bends away along its line as well as one
 * that runs straight.
 *
 * @param {ConnectorWay[]} ways `connectorWays(...).ways`
 * @param {Record<string, Node>} nodes OSM and synthetic nodes together
 * @returns {Array<{ a: { lat: number, lon: number }, b: { lat: number, lon: number }, gapM: number }>}
 */
export function connectorSearchCircles(ways, nodes) {
	return ways.map((w) => {
		const [a, b] = [nodes[String(w.nodes[0])], nodes[String(w.nodes[w.nodes.length - 1])]];
		const mid = { lat: (a.lat + b.lat) / 2, lng: (a.lon + b.lon) / 2 };
		const reach = Math.max(...w.nodes.map((id) => haversineM(mid, { lat: nodes[String(id)].lat, lng: nodes[String(id)].lon })));
		return { a: { lat: a.lat, lon: a.lon }, b: { lat: b.lat, lon: b.lon }, gapM: reach * 2 };
	});
}

/**
 * A snapshot with its `land_manager_lines` and `join_roads` replaced, as
 * `fetch_snapshot.mjs --land-manager-lines-only` writes it: the rest kept in
 * order, then `join_roads`, `land_manager_lines` and `course_ends` last, each
 * left out when null or absent.
 *
 * @param {Record<string, unknown>} snapshot
 * @param {Record<string, LandManagerLine> | null} lines
 * @param {unknown} joinRoads
 */
export function snapshotWithLandManagerLines(snapshot, lines, joinRoads) {
	const rest = { ...snapshot };
	const courseEnds = rest.course_ends;
	delete rest.land_manager_lines;
	delete rest.join_roads;
	delete rest.course_ends;
	return {
		...rest,
		...(joinRoads ? { join_roads: joinRoads } : {}),
		...(lines ? { land_manager_lines: lines } : {}),
		...(courseEnds ? { course_ends: courseEnds } : {}),
	};
}

/**
 * The park's `trail_review.land_manager_realignments`, checked for shape.
 * Throws on a malformed entry, as `connectorSpecs` does. An entry naming no
 * layer or feature is a realignment with no source, refused by the gate.
 *
 * @param {any} review
 * @returns {RealignmentSpec[]}
 */
export function realignmentSpecs(review) {
	const list = review?.land_manager_realignments ?? [];
	if (!Array.isArray(list)) throw new Error('trail_review land_manager_realignments must be a list');
	/** @type {Set<string>} */
	const seen = new Set();
	return list.map((r, i) => {
		if (!Number.isInteger(r?.way) || r.way <= 0) throw new Error(`trail_review land_manager_realignment ${i + 1} must name the OSM way it redraws`);
		const pair = r.nodes;
		if (!Array.isArray(pair) || pair.length !== 2 || !pair.every((n) => Number.isInteger(n) && n > 0) || pair[0] === pair[1]) {
			throw new Error(`trail_review land_manager_realignment ${i + 1} must name two different OSM nodes of way ${r.way}`);
		}
		const name = `way ${r.way} ${pair.join('-')}`;
		if (typeof r.reason !== 'string' || r.reason.trim() === '') throw new Error(`trail_review land_manager_realignment ${name} needs a reason`);
		if (r.name_alias_source !== undefined && (typeof r.name_alias_source !== 'string' || !/^https:\/\/\S+$/.test(r.name_alias_source))) {
			throw new Error(`trail_review land_manager_realignment ${name}: name_alias_source must be the https URL that documents the alias`);
		}
		const key = `${r.way}:${joinKey(pair)}`;
		if (seen.has(key)) throw new Error(`trail_review land_manager_realignments ${name} twice`);
		seen.add(key);
		return {
			way: r.way,
			nodes: [pair[0], pair[1]],
			layer_url: r.layer_url,
			feature_id: r.feature_id,
			reason: r.reason,
			...(r.name_alias_source === undefined ? {} : { name_alias_source: r.name_alias_source }),
		};
	});
}

/**
 * Each realignment as a way walking the cited line between its two OSM
 * nodes, carrying the OSM way's id and tags, and the OSM way cut into the
 * pieces outside every realigned stretch. `pieces` maps each realigned OSM way
 * id to the ways that stand in for it on a course: its outside pieces and its
 * realigned stretches. The stretch's inner OSM nodes are left out, so any of
 * them that another snapshot way uses, that the way itself passes twice, or
 * that the park pins elsewhere (`pinned`: a join or connector end, a course
 * start or via pin) is recorded as a dropped junction for the gate. Two
 * realignments of one way may share an end node; the course is held to
 * `REALIGNMENT_MAX_M` on them in one go (`realignedRunFailures`). Elevation on the drawn points is read off the OSM stretch at the
 * same fraction of its length.
 *
 * Throws when a named way is not in the snapshot, a node is not on its way
 * or is on it twice (a closed or self-touching way), or two realignments of
 * one way overlap: the spec is wrong, as a missing
 * connector node is. A realignment whose source was not fetched is returned
 * as unsourced, and its OSM way is left whole.
 *
 * @param {RealignmentSpec[]} specs
 * @param {Record<string, { id: number, nodes: number[], tags?: Record<string, string> }>} osmWays the snapshot's ways
 * @param {Record<string, Node>} nodes the snapshot's OSM nodes
 * @param {Record<string, LandManagerLine> | undefined} lines the snapshot's `land_manager_lines`
 * @param {Iterable<number>} [pinned] nodes the park uses outside its OSM ways (`pinnedNodes`)
 * @returns {{ ways: RealignedWay[], pieces: Map<number, Array<{ id: number, nodes: number[], tags?: Record<string, string> }>>, nodes: Record<string, Node>, unsourced: Array<{ spec: RealignmentSpec, why: string }> }}
 */
export function realignedWays(specs, osmWays, nodes, lines, pinned = []) {
	/** @type {RealignedWay[]} */
	const ways = [];
	/** @type {Record<string, Node>} */
	const added = {};
	/** @type {Array<{ spec: RealignmentSpec, why: string }>} */
	const unsourced = [];
	/** @type {Map<number, Array<{ lo: number, hi: number, way: RealignedWay }>>} */
	const cuts = new Map();
	/**
	 * How often each node is used: once per place on a snapshot way (so a
	 * way that touches itself counts its node twice), plus once if the park
	 * pins it elsewhere. Over one, the node is a junction.
	 *
	 * @type {Map<number, number>}
	 */
	const uses = new Map();
	for (const w of Object.values(osmWays)) for (const n of w.nodes) uses.set(n, (uses.get(n) ?? 0) + 1);
	for (const n of pinned) uses.set(n, (uses.get(n) ?? 0) + 1);
	specs.forEach((spec, i) => {
		const osm = osmWays[String(spec.way)];
		if (!osm) throw new Error(`trail_review land_manager_realignment way ${spec.way} is missing from the snapshot`);
		const idx = spec.nodes.map((id) => {
			const k = osm.nodes.indexOf(id);
			if (k < 0) throw new Error(`trail_review land_manager_realignment node ${id} is not on way ${spec.way}`);
			// A closed way, or one that touches itself, passes the node twice,
			// so the stretch between the two ends is not one stretch.
			if (osm.nodes.indexOf(id, k + 1) >= 0) {
				throw new Error(`trail_review land_manager_realignment node ${id} is on way ${spec.way} more than once; end the realignment at a node the way passes once`);
			}
			return k;
		});
		if (typeof spec.layer_url !== 'string' || !/^https:\/\/\S+\/FeatureServer\/\d+$/.test(spec.layer_url) || !Number.isInteger(spec.feature_id)) {
			unsourced.push({ spec, why: 'names no land-manager layer URL and feature id' });
			return;
		}
		const ref = lineKey(spec.layer_url, spec.feature_id);
		const line = lines?.[ref];
		if (!line || !Array.isArray(line.coordinates) || line.coordinates.length < 2 || typeof line.queried_at !== 'string') {
			unsourced.push({ spec, why: `has no fetched line for ${ref}; run fetch_snapshot.mjs --land-manager-lines-only` });
			return;
		}
		// Drawn in the OSM way's own direction, so the way stays one way.
		const [lo, hi] = idx[0] < idx[1] ? idx : [idx[1], idx[0]];
		const [startId, endId] = [osm.nodes[lo], osm.nodes[hi]];
		const [a, b] = [nodes[String(startId)], nodes[String(endId)]];
		if (!a || !b) throw new Error(`trail_review land_manager_realignment way ${spec.way}: node ${!a ? startId : endId} is missing from the snapshot`);
		const stretch = osm.nodes.slice(lo, hi + 1).map((id) => nodes[String(id)]);
		const osmSteps = stretch.slice(1).map((p, k) => haversineM({ lat: stretch[k].lat, lng: stretch[k].lon }, { lat: p.lat, lng: p.lon }));
		const osmLengthM = osmSteps.reduce((s, m) => s + m, 0);
		const { path, steps, lengthM, endOffM } = alongLine(a, b, line.coordinates);
		/** @param {number} f */
		const eleAt = (f) => {
			let along = 0;
			const target = f * osmLengthM;
			for (let k = 0; k < osmSteps.length; k++) {
				const [p, q] = [stretch[k], stretch[k + 1]];
				if (along + osmSteps[k] >= target) {
					if (p.ele == null || q.ele == null) return null;
					const t = osmSteps[k] === 0 ? 0 : (target - along) / osmSteps[k];
					return Math.round((p.ele + (q.ele - p.ele) * t) * 10) / 10;
				}
				along += osmSteps[k];
			}
			return stretch[stretch.length - 1].ele ?? null;
		};
		/** @type {number[]} */
		const ids = [];
		let along = 0;
		path.forEach((p, k) => {
			along += steps[k];
			const id = -((REALIGNMENT_BLOCK_OFFSET + i + 1) * NODE_ID_BLOCK + k + 1);
			const ele = lengthM > 0 ? eleAt(along / lengthM) : null;
			added[String(id)] = { lat: round7(p.lat), lon: round7(p.lon), ...(ele === null ? {} : { ele }) };
			ids.push(id);
		});
		// Keep the end nodes in the spec's order in what the manifest records.
		const endOff = idx[0] < idx[1] ? endOffM : [endOffM[1], endOffM[0]];
		/** @type {RealignedWay} */
		const way = {
			id: osm.id,
			nodes: [startId, ...ids, endId],
			tags: { ...(osm.tags ?? {}) },
			realigned: true,
			spec,
			lengthM,
			osmLengthM,
			endOffM: endOff,
			lineRef: ref,
			lineName: line.name ?? null,
			droppedJunctions: osm.nodes.slice(lo + 1, hi).filter((n) => (uses.get(n) ?? 0) > 1),
		};
		ways.push(way);
		const list = cuts.get(osm.id) ?? [];
		list.push({ lo, hi, way });
		cuts.set(osm.id, list);
	});
	/** @type {Map<number, Array<{ id: number, nodes: number[], tags?: Record<string, string> }>>} */
	const pieces = new Map();
	for (const [id, list] of cuts) {
		const osm = osmWays[String(id)];
		list.sort((x, y) => x.lo - y.lo);
		for (let k = 1; k < list.length; k++) {
			if (list[k].lo < list[k - 1].hi) throw new Error(`trail_review land_manager_realignments of way ${id} overlap`);
		}
		/** @type {Array<{ id: number, nodes: number[], tags?: Record<string, string> }>} */
		const out = [];
		let from = 0;
		for (const c of list) {
			if (c.lo > from) out.push({ ...osm, nodes: osm.nodes.slice(from, c.lo + 1) });
			out.push(c.way);
			from = c.hi;
		}
		if (from < osm.nodes.length - 1) out.push({ ...osm, nodes: osm.nodes.slice(from) });
		pieces.set(id, out);
	}
	return { ways, pieces, nodes: added, unsourced };
}

/**
 * Lower case, letters and digits only, one space between words, and a
 * trailing "trail" dropped: OSM's "Garnet Hill Loop" and the layer's "Garnet
 * Hill Loop Trail" name one trail.
 *
 * @param {string | null | undefined} name
 */
export function trailNameKey(name) {
	return (name ?? '')
		.toLowerCase()
		.replace(/[^a-z0-9]+/g, ' ')
		.trim()
		.replace(/ trail$/, '');
}

/**
 * Failures that belong to the park for each realignment: no fetched source;
 * an end node more than `ON_LINE_MAX_M` off the cited line; the OSM way's
 * name not the line's trail name, with no `name_alias_source`; the two
 * stretches' lengths more than `REALIGNMENT_LENGTH_TOLERANCE` apart; a drawn
 * stretch over `REALIGNMENT_MAX_M`; an inner node used anywhere else (the
 * redrawn line would drop that junction); and a motor road across it, read
 * from `join_roads` as for a connector.
 *
 * @param {ReturnType<typeof realignedWays>} built
 * @param {Record<string, Node>} nodes OSM and synthetic nodes together
 * @param {{ joins?: string[], roads?: import('./join_roads.mjs').JoinRoad[] } | undefined} joinRoads
 * @returns {Array<{ check: string, detail: string }>}
 */
export function gateParkRealignments(built, nodes, joinRoads) {
	/** @type {Array<{ check: string, detail: string }>} */
	const out = [];
	const label = (/** @type {RealignmentSpec} */ s) => `land-manager realignment of way ${s.way} ${s.nodes.join('-')}`;
	for (const u of built.unsourced) out.push({ check: 'join_gap', detail: `${label(u.spec)} ${u.why}` });
	if (built.ways.length === 0) return out;
	const fetched = new Set(Array.isArray(joinRoads?.joins) ? joinRoads.joins : []);
	const roads = Array.isArray(joinRoads?.roads) ? joinRoads.roads : null;
	for (const w of built.ways) {
		const name = label(w.spec);
		w.endOffM.forEach((m, k) => {
			if (m > ON_LINE_MAX_M) out.push({ check: 'join_gap', detail: `${name}: node ${w.spec.nodes[k]} lies ${m.toFixed(1)} m from the cited line ${w.lineRef}, over ${ON_LINE_MAX_M} m` });
		});
		const osmName = w.tags.name ?? null;
		if ((osmName === null || trailNameKey(osmName) !== trailNameKey(w.lineName)) && w.spec.name_alias_source === undefined) {
			out.push({
				check: 'join_gap',
				detail: `${name}: the OSM way is named ${osmName === null ? 'nothing' : `"${osmName}"`} and the cited line "${w.lineName ?? ''}"; cite the source that documents the alias as name_alias_source, or cite the right line`,
			});
		}
		const ratio = w.osmLengthM > 0 ? w.lengthM / w.osmLengthM - 1 : Infinity;
		if (Math.abs(ratio) > REALIGNMENT_LENGTH_TOLERANCE) {
			out.push({
				check: 'join_gap',
				detail: `${name}: the cited stretch is ${Math.round(w.lengthM)} m and the OSM stretch ${Math.round(w.osmLengthM)} m, ${Math.round(ratio * 1000) / 10} % apart, over ${REALIGNMENT_LENGTH_TOLERANCE * 100} %`,
			});
		}
		if (w.lengthM > REALIGNMENT_MAX_M) out.push({ check: 'join_gap', detail: `${name} redraws ${Math.round(w.lengthM)} m, over ${REALIGNMENT_MAX_M} m` });
		for (const n of w.droppedJunctions) {
			out.push({ check: 'join_gap', detail: `${name} would drop node ${n}, which another way, the way itself, a join, a connector or a course pin also uses; end the realignment at that node` });
		}
		if (roads === null || !fetched.has(joinKey(w.spec.nodes))) {
			out.push({ check: 'source_data', detail: `no join_roads fetched for ${name}; run fetch_snapshot.mjs --join-roads-only` });
			continue;
		}
		for (let k = 1; k < w.nodes.length; k++) {
			const [p, q] = [nodes[String(w.nodes[k - 1])], nodes[String(w.nodes[k])]];
			for (const r of joinRoadCrossings(p, q, roads)) {
				out.push({ check: 'join_gap', detail: `${name} crosses ${r.name ?? `an unnamed ${r.highway} road`} (way ${r.id}); map the trail's crossing in OSM instead` });
			}
		}
	}
	return out;
}

/**
 * Metres of `sequence` on realigned stretches.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], realigned?: true }>} ways
 */
export function realignedMetres(sequence, nodes, ways) {
	/** @type {Set<string>} */
	const edges = new Set();
	for (const w of ways) {
		if (!w.realigned) continue;
		for (let i = 1; i < w.nodes.length; i++) edges.add(joinKey([w.nodes[i - 1], w.nodes[i]]));
	}
	let m = 0;
	for (let i = 1; i < sequence.length; i++) {
		if (!edges.has(joinKey([sequence[i - 1], sequence[i]]))) continue;
		const [a, b] = [nodes[String(sequence[i - 1])], nodes[String(sequence[i])]];
		m += haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
	}
	return m;
}

/**
 * The circle to search for motor roads round each realigned stretch, as
 * `connectorSearchCircles` draws one round a connector.
 *
 * @param {RealignedWay[]} ways `realignedWays(...).ways`
 * @param {Record<string, Node>} nodes OSM and synthetic nodes together
 */
export function realignmentSearchCircles(ways, nodes) {
	return connectorSearchCircles(/** @type {ConnectorWay[]} */ (/** @type {unknown} */ (ways)), nodes);
}

/**
 * The nodes a park uses outside its OSM ways' own geometry: each
 * `trail_review.joins` and `land_manager_connectors` end, and every course's
 * start node and via pins. A realignment may not drop one of them.
 *
 * @param {any} spec the park's `park.json`
 * @returns {Set<number>}
 */
export function pinnedNodes(spec) {
	/** @type {Set<number>} */
	const out = new Set();
	const add = (/** @type {unknown} */ list) => {
		if (Array.isArray(list)) for (const n of list) if (Number.isInteger(n)) out.add(/** @type {number} */ (n));
	};
	for (const j of spec?.trail_review?.joins ?? []) add(j?.nodes);
	for (const c of spec?.trail_review?.land_manager_connectors ?? []) add(c?.nodes);
	for (const c of [...(spec?.courses ?? []), ...(spec?.race_courses ?? [])]) {
		add([c?.start_node]);
		add(c?.via);
		add(c?.lead_in_via);
		add(c?.loop_via);
	}
	return out;
}

/**
 * The course failures for each stretch walked on the land manager's line in
 * one go that holds a realigned edge and runs over `REALIGNMENT_MAX_M`.
 * Consecutive edges on realignments, or on a realignment and a connector, are
 * one stretch: two realignments sharing an end node, or one chained to a
 * connector, put the runner on the land manager's line for their sum, which
 * is what the cap bounds. The connector part stays held to
 * `LAND_MANAGER_CONNECTOR_MAX_M` by `connectorRunFailures`.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true, realigned?: true, spec?: { nodes: number[], way?: number } }>} ways
 * @returns {Array<{ check: string, detail: string }>}
 */
export function realignedRunFailures(sequence, nodes, ways) {
	/** @type {Map<string, { nodes: number[], connector?: true, realigned?: true, spec?: { nodes: number[], way?: number } }>} */
	const byEdge = new Map();
	for (const w of ways) {
		if (!w.connector && !w.realigned) continue;
		for (let i = 1; i < w.nodes.length; i++) byEdge.set(joinKey([w.nodes[i - 1], w.nodes[i]]), w);
	}
	/** @type {Array<{ fromM: number, lengthM: number, realigned: boolean, parts: string[] }>} */
	const runs = [];
	let walked = 0;
	let open = false;
	for (let i = 1; i < sequence.length; i++) {
		const [a, b] = [nodes[String(sequence[i - 1])], nodes[String(sequence[i])]];
		const step = haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
		const way = byEdge.get(joinKey([sequence[i - 1], sequence[i]]));
		if (way) {
			if (!open) runs.push({ fromM: walked, lengthM: 0, realigned: false, parts: [] });
			const run = runs[runs.length - 1];
			run.lengthM += step;
			if (way.realigned) run.realigned = true;
			const ends = way.spec?.nodes ?? [way.nodes[0], way.nodes[way.nodes.length - 1]];
			const part = way.realigned ? `realignment of way ${way.spec?.way} ${ends.join('-')}` : `connector ${ends.join('-')}`;
			if (!run.parts.includes(part)) run.parts.push(part);
		}
		open = way !== undefined;
		walked += step;
	}
	return runs
		.filter((r) => r.realigned && r.lengthM > REALIGNMENT_MAX_M)
		.map((r) => ({
			check: 'join_gap',
			detail: `runs ${Math.round(r.lengthM)} m on the land manager's line in one go (${r.parts.join(', ')}) at ${Math.round(r.fromM)} m, over ${REALIGNMENT_MAX_M} m`,
		}));
}
