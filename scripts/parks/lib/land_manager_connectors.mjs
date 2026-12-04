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
 * @typedef {{ lat: number, lon: number, ele?: number | null }} Node
 * @typedef {{ nodes: number[], layer_url: string, feature_id: number, reason: string }} ConnectorSpec
 * @typedef {{ layer_url: string, feature_id: number, name: string | null, queried_at: string, coordinates: Array<[number, number]> }} LandManagerLine
 * @typedef {{ id: number, nodes: number[], tags: Record<string, string>, connector: true, spec: ConnectorSpec, lengthM: number, endOffM: number[], lineRef: string }} ConnectorWay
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
		const pa = nearestOnLine(a, line.coordinates);
		const pb = nearestOnLine(b, line.coordinates);
		const forward = pa.seg < pb.seg || (pa.seg === pb.seg && pa.t <= pb.t);
		const [from, to] = forward ? [pa, pb] : [pb, pa];
		/** @type {Array<{ lat: number, lon: number }>} */
		let inner = [{ lat: from.lat, lon: from.lon }];
		for (let k = from.seg + 1; k <= to.seg; k++) inner.push({ lat: line.coordinates[k][1], lon: line.coordinates[k][0] });
		inner.push({ lat: to.lat, lon: to.lon });
		if (!forward) inner = inner.reverse();
		// Drop inner points that sit on an end node or repeat the one before.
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
		const lengthM = steps.reduce((s, m) => s + m, 0);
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
			endOffM: [pa.m, pb.m],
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
 * The course failure when connectors make up more than `LAND_MANAGER_SHARE_MAX`
 * of it, or null.
 *
 * @param {number[]} sequence
 * @param {Record<string, Node>} nodes
 * @param {Array<{ id: number, nodes: number[], connector?: true }>} ways
 * @param {number} lengthM
 */
export function connectorShareFailure(sequence, nodes, ways, lengthM) {
	const m = connectorMetres(sequence, nodes, ways);
	if (lengthM <= 0 || m / lengthM <= LAND_MANAGER_SHARE_MAX) return null;
	return {
		check: 'join_gap',
		detail: `${Math.round((m / lengthM) * 1000) / 10} % of the course runs on land-manager connectors, over ${LAND_MANAGER_SHARE_MAX * 100} %`,
	};
}

/**
 * The features to fetch for a park's connectors, one per cited
 * `<layer url>#<feature id>`, in the order first cited. An entry naming no
 * layer or feature is left out: the gate refuses it by name.
 *
 * @param {ConnectorSpec[]} specs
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
