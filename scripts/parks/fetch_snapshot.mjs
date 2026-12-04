#!/usr/bin/env node
// Fetch the source data a park's courses are built from, and write it to the
// park's committed `snapshot.json`: every OSM way the spec names (with its
// nodes) and a USGS 3DEP elevation for each node. `build.mjs` then runs
// offline against the snapshot, so a later OSM edit or an elevation-service
// change never moves a course silently; re-running this is a deliberate,
// reviewed step whose diff shows exactly what changed upstream.
//
// Sources (issue #1313 § Getting the geometry):
//   - OSM API 0.6 `way/{id}/full` (ODbL, © OpenStreetMap contributors). One
//     request per way, well inside the API usage policy for an occasional run.
//   - USGS 3DEP Elevation ImageServer `getSamples` (US public domain), up to
//     500 points a request, with the Elevation Point Query Service for any
//     point it has no data for (`lib/elevation_3dep.mjs`). US only; a park
//     elsewhere needs another source before it can be built.
//   - Overpass API (ODbL, © OpenStreetMap contributors): the motor roads
//     (and `highway=pedestrian` ways open to motors) through the course's
//     nodes, written as `road_crossings` so the route
//     guide can name each road a course crosses at grade
//     (`lib/road_crossings.mjs`). One request per park, to the first public
//     instance that answers (`lib/overpass.mjs`; `PARKS_OVERPASS_URL`
//     overrides the list), recorded with the field as `overpass_endpoint`
//     and `osm_base` (the instance's OSM data date).
//
//   - Overpass API: the running railways (`railway=rail|light_rail|
//     narrow_gauge|preserved`) through the course's nodes, written as `rail_crossings`
//     with the same provenance, so the route guide gives a `rail` step at
//     each at-grade crossing and the gate can hold an unmapped main-line one
//     (`lib/rail_crossings.mjs`, decisions § 2827). One request per park.
//
//   - Overpass API, for a park whose `trail_review.fords` lists ways: the
//     streams and rivers within 25 m of those ways, written as `waterways` so
//     the route guide can place a ford step where a listed way crosses one
//     (`lib/waterways.mjs`, decisions § 2664). One request per park.
//
//   - The land manager's ArcGIS FeatureServer (the NPS Public Trails layer,
//     public domain), for a park whose `trail_review.land_manager_connectors`
//     lists any: each cited feature's line, written as `land_manager_lines`
//     with the date it was queried (`lib/land_manager_connectors.mjs`,
//     decisions § 2863). One request per cited feature. Each connector is
//     also fetched into `join_roads`, so the gate sees a road across it.
//
// Run: node scripts/parks/fetch_snapshot.mjs scripts/parks/catalogue/us-va/pocahontas
//
// `--road-crossings-only` fetches `road_crossings` alone into an existing
// snapshot and leaves its ways, nodes and elevations exactly as they are, so a
// park's course geometry does not move with whatever OSM holds today:
//   node scripts/parks/fetch_snapshot.mjs --road-crossings-only scripts/parks/catalogue/us-va/pocahontas
//
// `--rail-crossings-only` fetches `rail_crossings` alone, the same way, for
// any number of parks in one Overpass query (the running railways in each
// park's padded node bounding box, `railBoxQuery`), so the whole catalogue is
// one request:
//   node scripts/parks/fetch_snapshot.mjs --rail-crossings-only scripts/parks/catalogue/*/*/
// Add `--report` to print the crossings and write nothing.
//
// `--course-ends-only` fetches `course_ends` (`lib/course_ends.mjs`) alone: the
// car parks (with the grounds each lies inside) and motor roads around every
// start and finish of the BUILT manifest, which the go-live gate reads. Build
// the park first, then run it, then build again; a course end that moves more
// than a few metres needs a fresh fetch, or the gate stages the park:
//   node scripts/parks/fetch_snapshot.mjs --course-ends-only scripts/parks/catalogue/us-va/pocahontas
//
// `--land-manager-lines-only` fetches `land_manager_lines` and then
// `join_roads` alone, leaving the ways, nodes and elevations as they are:
//   node scripts/parks/fetch_snapshot.mjs --land-manager-lines-only scripts/parks/catalogue/us-wy/yellowstone-tower-roosevelt
//
// `--waterways-only` fetches `waterways` alone, leaving the ways, nodes and
// elevations as they are:
//   node scripts/parks/fetch_snapshot.mjs --waterways-only scripts/parks/catalogue/us-va/shenandoah-elkwallow

import fs from 'node:fs';
import path from 'node:path';

import { compactJson } from './lib/compact_json.mjs';
import { parseWayFull } from './lib/osm_response.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { parseRoadCrossings } from './lib/road_crossings.mjs';
import { RAIL_FETCH_PATTERN, parseRailCrossings, railBox, railBoxQuery } from './lib/rail_crossings.mjs';
import { ROAD_FETCH_PATTERN } from './lib/road_proximity.mjs';
import { courseEndsQuery, parseCourseEnds } from './lib/course_ends.mjs';
import { courseEndPoints } from './lib/golive_gate.mjs';
import { haversineM } from './lib/course_geometry.mjs';
import { fetchJsonWithRetry } from './lib/fetch_retry.mjs';
import { fetchOverpass } from './lib/overpass.mjs';
import { joinKey, joinRoadsQuery, parseJoinRoads } from './lib/join_roads.mjs';
import { connectorSpecs, connectorWays, featureQueryUrl, lineKey, parseLandManagerLine } from './lib/land_manager_connectors.mjs';
import { parseWaterways, waterwaysQuery } from './lib/waterways.mjs';
import { fillElevations, openElevationCache } from './lib/elevation_cache.mjs';
import { GET_SAMPLES_BATCH, threeDepFetcher } from './lib/elevation_3dep.mjs';

const USER_AGENT = 'threkir-park-courses/1.0 (+https://github.com/jaredhoward-dev/threkir)';
const OSM_API = 'https://api.openstreetmap.org/api/0.6';
const ELEVATION_CONCURRENCY = 2;
const REQUEST_TIMEOUT_MS = 30_000;

/**
 * A JSON request with the project's User-Agent, retried on transient failures
 * (`lib/fetch_retry.mjs`). A POST (a 3DEP getSamples batch) gets a longer
 * deadline.
 *
 * @param {string} url @param {RequestInit} [init]
 */
function getJson(url, init = {}) {
	return fetchJsonWithRetry(
		url,
		{ ...init, headers: { 'User-Agent': USER_AGENT, ...init.headers } },
		{
			timeoutMs: init.method === 'POST' ? 4 * REQUEST_TIMEOUT_MS : REQUEST_TIMEOUT_MS,
			onRetry: ({ attempt, waitMs, cause }) =>
				console.warn(`${init.method ?? 'GET'} ${url}: ${cause}; retry ${attempt} in ${Math.round(waitMs / 1000)} s`),
		},
	);
}

/**
 * One Overpass query, failing over between public instances
 * (`lib/overpass.mjs`). Returns the body and the provenance a snapshot
 * field records: which instance answered and its OSM data date.
 *
 * @param {string} query
 */
async function overpass(query) {
	const { body, endpoint, osmBase } = await fetchOverpass(query, {
		userAgent: USER_AGENT,
		onFailover: ({ endpoint: failed, cause, next, waitMs }) =>
			console.warn(
				`Overpass ${failed}: ${cause}; trying ${next}${waitMs === null ? ' (the failed one is not asked again)' : ` (the failed one rests ${Math.round(waitMs / 1000)} s)`}`,
			),
	});
	return { body, provenance: { overpass_endpoint: endpoint, osm_base: osmBase } };
}

/**
 * Write through a temporary file and rename it into place, so a run killed
 * mid-write leaves the previous `snapshot.json`, never half of a new one.
 *
 * @param {string} snapshotPath @param {unknown} snapshot
 */
function writeSnapshot(snapshotPath, snapshot) {
	const tmp = `${snapshotPath}.tmp`;
	fs.writeFileSync(tmp, compactJson(snapshot));
	fs.renameSync(tmp, snapshotPath);
}

/**
 * The snapshot's `road_crossings`: every motor road through one of the
 * course nodes, from one Overpass query.
 *
 * @param {number[]} nodeIds
 */
async function fetchRoadCrossings(nodeIds) {
	const query = [
		'[out:json][timeout:180];',
		`node(id:${nodeIds.join(',')})->.course;`,
		`way(bn.course)[highway~"${ROAD_FETCH_PATTERN}"]->.roads;`,
		'.roads out body;',
		'node(w.roads);',
		'out body;',
	].join('\n');
	const { body, provenance } = await overpass(query);
	return {
		fetched_at: new Date().toISOString().slice(0, 10),
		source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
		...provenance,
		nodes: parseRoadCrossings(body, nodeIds),
	};
}

/**
 * The snapshot's `rail_crossings`: every running railway through one of the
 * course nodes, from one Overpass query. `nodes` is `{}` for a park no
 * railway crosses, so a fetched park says so rather than leaving the field out.
 *
 * @param {number[]} nodeIds
 */
async function fetchRailCrossings(nodeIds) {
	const query = [
		'[out:json][timeout:180];',
		`node(id:${nodeIds.join(',')})->.course;`,
		`way(bn.course)[railway~"${RAIL_FETCH_PATTERN}"]->.rails;`,
		'.rails out body;',
		'node(w.rails);',
		'out body;',
	].join('\n');
	const { body, provenance } = await overpass(query);
	return {
		fetched_at: new Date().toISOString().slice(0, 10),
		source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
		...provenance,
		nodes: parseRailCrossings(body, nodeIds),
	};
}

/**
 * Fetch `rail_crossings` into existing snapshots, one Overpass query for all
 * of them, after `road_crossings` and before the fields that follow it in a
 * full fetch; with `report`, print them and write nothing.
 *
 * @param {string[]} snapshotPaths @param {boolean} report
 */
async function railCrossingsOnly(snapshotPaths, report) {
	const parks = snapshotPaths.map((snapshotPath) => {
		const text = readIfExists(snapshotPath);
		if (text === null) throw new Error(`${snapshotPath} does not exist; run without --rail-crossings-only first`);
		const snapshot = JSON.parse(text);
		delete snapshot.rail_crossings;
		return { snapshotPath, snapshot };
	});
	const { body, provenance } = await overpass(railBoxQuery(parks.map((p) => railBox(p.snapshot.nodes))));
	for (const { snapshotPath, snapshot } of parks) {
		const rail = {
			fetched_at: new Date().toISOString().slice(0, 10),
			source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
			...provenance,
			nodes: parseRailCrossings(body, Object.keys(snapshot.nodes).map(Number)),
		};
		writeRailCrossings(snapshotPath, snapshot, rail, report);
	}
}

/**
 * @param {string} snapshotPath @param {Record<string, unknown>} snapshot
 * @param {{ osm_base: string | null, nodes: Record<string, import('./lib/rail_crossings.mjs').RailNode> }} rail
 * @param {boolean} report
 */
function writeRailCrossings(snapshotPath, snapshot, rail, report) {
	const ids = Object.keys(rail.nodes);
	if (report) {
		for (const id of ids) {
			const e = rail.nodes[id];
			console.log(`${snapshotPath}: node ${id} (${e.tags.railway ?? 'no railway tag'}) on ${e.lines.map((l) => `way ${l.id} ${l.tags.usage ?? ''} ${l.tags.name ?? ''}`.trim()).join('; ')}`);
		}
		console.log(`${snapshotPath}: ${ids.length} course nodes on a railway (osm_base ${rail.osm_base}), not written`);
		return;
	}
	/** @type {Record<string, unknown>} */
	const out = {};
	for (const [k, v] of Object.entries(snapshot)) {
		out[k] = v;
		if (k === 'road_crossings') out.rail_crossings = rail;
	}
	if (!('rail_crossings' in out)) out.rail_crossings = rail;
	writeSnapshot(snapshotPath, out);
	console.log(`${snapshotPath}: ${ids.length} course nodes on a railway`);
}

/**
 * The snapshot's `join_roads`: every way that may be a motor road around each
 * of the park's `trail_review.joins`, from one Overpass query, for the gate's
 * join check (`lib/join_roads.mjs`), and around each land-manager
 * connector drawn from `lines`; null when the park lists neither.
 *
 * @param {any} spec
 * @param {Record<string, { lat: number, lon: number }>} nodes
 * @param {Record<string, import('./lib/land_manager_connectors.mjs').LandManagerLine>} [lines] the snapshot's `land_manager_lines`
 */
async function fetchJoinRoads(spec, nodes, lines = undefined) {
	/** @type {Array<{ nodes: number[] }>} */
	const joins = spec.trail_review?.joins ?? [];
	const geo = joins.map((j) => {
		const [a, b] = j.nodes.map((/** @type {number} */ id) => {
			const n = nodes[String(id)];
			if (!n) throw new Error(`join node ${id} is missing from the snapshot`);
			return { lat: n.lat, lon: n.lon };
		});
		return { a, b, gapM: haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon }) };
	});
	// A land-manager connector bends along its line, so its search circle is
	// sized to reach its farthest point from the midpoint of its two ends.
	const specs = connectorSpecs(spec.trail_review);
	const built = specs.length > 0 ? connectorWays(specs, nodes, lines) : { ways: [], nodes: {}, unsourced: [] };
	const all = { ...nodes, ...built.nodes };
	for (const w of built.ways) {
		const [a, b] = [all[String(w.nodes[0])], all[String(w.nodes[w.nodes.length - 1])]];
		const mid = { lat: (a.lat + b.lat) / 2, lng: (a.lon + b.lon) / 2 };
		const reach = Math.max(...w.nodes.map((id) => haversineM(mid, { lat: all[String(id)].lat, lng: all[String(id)].lon })));
		geo.push({ a: { lat: a.lat, lon: a.lon }, b: { lat: b.lat, lon: b.lon }, gapM: reach * 2 });
	}
	if (geo.length === 0) return null;
	const { body, provenance } = await overpass(joinRoadsQuery(geo, ROAD_FETCH_PATTERN));
	return {
		fetched_at: new Date().toISOString().slice(0, 10),
		source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
		...provenance,
		joins: [...joins.map((j) => joinKey(j.nodes)), ...built.ways.map((w) => joinKey(w.spec.nodes))],
		roads: parseJoinRoads(body),
	};
}

/**
 * The snapshot's `land_manager_lines`: each feature a
 * `trail_review.land_manager_connectors` entry cites, from the land manager's
 * layer, keyed `<layer url>#<feature id>`; null when the park lists none.
 * An entry naming no source is skipped here and refused by the gate.
 *
 * @param {any} spec
 */
async function fetchLandManagerLines(spec) {
	const specs = connectorSpecs(spec.trail_review);
	if (specs.length === 0) return null;
	const queriedAt = new Date().toISOString().slice(0, 10);
	/** @type {Record<string, import('./lib/land_manager_connectors.mjs').LandManagerLine>} */
	const out = {};
	for (const c of specs) {
		if (typeof c.layer_url !== 'string' || !Number.isInteger(c.feature_id)) continue;
		const key = lineKey(c.layer_url, c.feature_id);
		if (out[key]) continue;
		out[key] = parseLandManagerLine(await getJson(featureQueryUrl(c.layer_url, c.feature_id)), c.layer_url, c.feature_id, queriedAt);
	}
	return Object.fromEntries(Object.entries(out).sort(([a], [b]) => a.localeCompare(b)));
}

/** @param {string} dir */
async function landManagerLinesOnly(dir) {
	const snapshotPath = path.join(dir, 'snapshot.json');
	const text = readIfExists(snapshotPath);
	if (text === null) throw new Error(`${snapshotPath} does not exist; run without --land-manager-lines-only first`);
	const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
	const parsed = JSON.parse(text);
	const lines = await fetchLandManagerLines(spec);
	delete parsed.land_manager_lines;
	delete parsed.join_roads;
	const { course_ends: courseEnds, ...rest } = parsed;
	const joinRoads = await fetchJoinRoads(spec, rest.nodes, lines ?? undefined);
	writeSnapshot(snapshotPath, {
		...rest,
		...(joinRoads ? { join_roads: joinRoads } : {}),
		...(lines ? { land_manager_lines: lines } : {}),
		...(courseEnds ? { course_ends: courseEnds } : {}),
	});
	console.log(`${snapshotPath}: ${lines ? Object.keys(lines).length : 0} land-manager lines`);
}

/** @param {string} dir */
async function joinRoadsOnly(dir) {
	const snapshotPath = path.join(dir, 'snapshot.json');
	const text = readIfExists(snapshotPath);
	if (text === null) throw new Error(`${snapshotPath} does not exist; run without --join-roads-only first`);
	const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
	const parsed = JSON.parse(text);
	delete parsed.join_roads;
	const { course_ends: courseEnds, ...rest } = parsed;
	const joinRoads = await fetchJoinRoads(spec, rest.nodes, rest.land_manager_lines);
	// The same field order a full fetch writes: join_roads before course_ends.
	writeSnapshot(snapshotPath, {
		...rest,
		...(joinRoads ? { join_roads: joinRoads } : {}),
		...(courseEnds ? { course_ends: courseEnds } : {}),
	});
	console.log(`${snapshotPath}: ${joinRoads ? `${joinRoads.roads.length} roads around ${joinRoads.joins.length} joins` : 'no joins'}`);
}

/**
 * The snapshot's `waterways`: the streams and rivers around the park's listed
 * ford ways, from one Overpass query; null when it lists none.
 *
 * @param {{ trail_review?: { fords?: number[] } }} spec
 */
async function fetchWaterways(spec) {
	const fords = spec.trail_review?.fords ?? [];
	if (fords.length === 0) return null;
	const { body, provenance } = await overpass(waterwaysQuery(fords));
	return {
		fetched_at: new Date().toISOString().slice(0, 10),
		source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
		...provenance,
		ford_ways: [...fords].sort((a, b) => a - b),
		ways: parseWaterways(body),
	};
}

/** @param {string} dir */
async function waterwaysOnly(dir) {
	const snapshotPath = path.join(dir, 'snapshot.json');
	const text = readIfExists(snapshotPath);
	if (text === null) throw new Error(`${snapshotPath} does not exist; run without --waterways-only first`);
	const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
	const rest = JSON.parse(text);
	const courseEnds = rest.course_ends;
	delete rest.course_ends;
	delete rest.waterways;
	const waterways = await fetchWaterways(spec);
	// The same field order a full fetch writes: waterways after road_crossings, before course_ends.
	const snapshot = {
		...rest,
		...(waterways ? { waterways } : {}),
		...(courseEnds ? { course_ends: courseEnds } : {}),
	};
	writeSnapshot(snapshotPath, snapshot);
	console.log(`${snapshotPath}: ${waterways ? waterways.ways.length : 0} waterways around the listed fords`);
}

/** @param {string} snapshotPath */
async function roadCrossingsOnly(snapshotPath) {
	const text = readIfExists(snapshotPath);
	if (text === null) throw new Error(`${snapshotPath} does not exist; run without --road-crossings-only first`);
	const snapshot = JSON.parse(text);
	const nodeIds = Object.keys(snapshot.nodes).map(Number);
	snapshot.road_crossings = await fetchRoadCrossings(nodeIds);
	writeSnapshot(snapshotPath, snapshot);
	console.log(`${snapshotPath}: ${Object.keys(snapshot.road_crossings.nodes).length} course nodes on a motor road`);
}

/**
 * The snapshot's `course_ends`, for every start and finish the built
 * manifest's course lines have, from one Overpass query.
 *
 * @param {string} dir
 */
async function courseEndsOnly(dir) {
	const snapshotPath = path.join(dir, 'snapshot.json');
	const text = readIfExists(snapshotPath);
	if (text === null) throw new Error(`${snapshotPath} does not exist; run without --course-ends-only first`);
	const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json'), 'utf8'));
	const lines = [...(manifest.courses ?? []), ...(manifest.race_courses ?? [])].map((entry) => {
		const gj = JSON.parse(fs.readFileSync(path.join(dir, entry.geojson), 'utf8'));
		const line = gj.features.find((/** @type {any} */ f) => f.geometry.type === 'LineString').geometry.coordinates;
		return line.map((/** @type {number[]} */ c) => ({ lat: c[1], lng: c[0] }));
	});
	const ends = courseEndPoints(lines);
	const { body, provenance } = await overpass(courseEndsQuery(ends, ROAD_FETCH_PATTERN));
	const snapshot = JSON.parse(text);
	snapshot.course_ends = {
		fetched_at: new Date().toISOString().slice(0, 10),
		source: 'OpenStreetMap via the Overpass API, © OpenStreetMap contributors, ODbL 1.0',
		...provenance,
		ends: parseCourseEnds(body, ends),
	};
	writeSnapshot(snapshotPath, snapshot);
	console.log(`${snapshotPath}: ${ends.length} course ends`);
}

async function main() {
	const args = process.argv.slice(2);
	const flags = ['--road-crossings-only', '--rail-crossings-only', '--report', '--course-ends-only', '--waterways-only', '--join-roads-only', '--land-manager-lines-only'];
	const dir = args.find((a) => !flags.includes(a));
	if (!dir) {
		console.error('usage: node scripts/parks/fetch_snapshot.mjs [--road-crossings-only | --rail-crossings-only [--report] (one or more dirs) | --course-ends-only | --waterways-only | --join-roads-only | --land-manager-lines-only] <catalogue/park dir>');
		process.exit(2);
	}
	if (args.includes('--road-crossings-only')) {
		await roadCrossingsOnly(path.join(dir, 'snapshot.json'));
		return;
	}
	if (args.includes('--rail-crossings-only')) {
		const dirs = args.filter((a) => !flags.includes(a));
		await railCrossingsOnly(dirs.map((d) => path.join(d, 'snapshot.json')), args.includes('--report'));
		return;
	}
	if (args.includes('--course-ends-only')) {
		await courseEndsOnly(dir);
		return;
	}
	if (args.includes('--join-roads-only')) {
		await joinRoadsOnly(dir);
		return;
	}
	if (args.includes('--land-manager-lines-only')) {
		await landManagerLinesOnly(dir);
		return;
	}
	if (args.includes('--waterways-only')) {
		await waterwaysOnly(dir);
		return;
	}
	const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
	const snapshotPath = path.join(dir, 'snapshot.json');
	const previousSnapshot = JSON.parse(readIfExists(snapshotPath) ?? '{"nodes":{}}');
	/** @type {Record<string, { lat: number, lon: number, ele?: number }>} */
	const previous = previousSnapshot.nodes;

	/** @type {Set<number>} */
	const wayIds = new Set();
	for (const course of [...(spec.courses ?? []), ...(spec.race_courses ?? [])]) {
		for (const id of course.osm_ways) wayIds.add(id);
	}

	/** @type {Record<string, { id: number, version: number, tags: Record<string, string>, nodes: number[] }>} */
	const ways = {};
	/** @type {Record<string, { lat: number, lon: number, ele?: number }>} */
	const nodes = {};
	for (const id of [...wayIds].sort((a, b) => a - b)) {
		const parsed = parseWayFull(await getJson(`${OSM_API}/way/${id}/full.json`), id);
		ways[String(id)] = parsed.way;
		Object.assign(nodes, parsed.nodes);
	}

	/** @type {Array<{ lat: number, lon: number, ele?: number }>} */
	const missing = [];
	for (const [id, node] of Object.entries(nodes)) {
		const old = previous[id];
		// Reuse an elevation only for a node that has not moved.
		if (old && old.lat === node.lat && old.lon === node.lon && old.ele != null) {
			node.ele = old.ele;
		} else {
			missing.push(node);
		}
	}
	// One getSamples request answers a whole batch in about the time EPQS
	// took for one point. Each batch is saved as it lands, so a run that
	// fails later resumes from here instead of starting over.
	const cache = openElevationCache(dir);
	let fromEpqs = 0;
	const { fetched, resumed } = await fillElevations(missing, {
		cache,
		fetchElevations: threeDepFetcher({
			getJson,
			onFallback: ({ lat, lon }) => {
				fromEpqs++;
				console.warn(`getSamples has no elevation at ${lat},${lon}; asking EPQS`);
			},
		}),
		batchSize: GET_SAMPLES_BATCH,
		concurrency: ELEVATION_CONCURRENCY,
	});

	const sortedNodes = Object.fromEntries(
		Object.entries(nodes).sort(([a], [b]) => Number(a) - Number(b)),
	);
	const waterways = await fetchWaterways(spec);
	const landManagerLines = await fetchLandManagerLines(spec);
	const joinRoads = await fetchJoinRoads(spec, sortedNodes, landManagerLines ?? undefined);
	const snapshot = {
		fetched_at: new Date().toISOString().slice(0, 10),
		sources: {
			geometry: 'OpenStreetMap API 0.6, © OpenStreetMap contributors, ODbL 1.0',
			// Names EPQS only when this run asked it for a point; points
			// resumed from the partial file are not counted.
			elevation: `USGS 3D Elevation Program, 3DEPElevation ImageServer getSamples${fromEpqs ? ' and Elevation Point Query Service' : ''} (public domain)`,
		},
		ways,
		nodes: sortedNodes,
		road_crossings: await fetchRoadCrossings(Object.keys(sortedNodes).map(Number)),
		rail_crossings: await fetchRailCrossings(Object.keys(sortedNodes).map(Number)),
		...(waterways ? { waterways } : {}),
		...(joinRoads ? { join_roads: joinRoads } : {}),
		...(landManagerLines ? { land_manager_lines: landManagerLines } : {}),
		// Kept, not re-fetched: the ends come from the built manifest, and the
		// gate stages any end that no longer sits where they were fetched.
		...(previousSnapshot.course_ends ? { course_ends: previousSnapshot.course_ends } : {}),
	};
	writeSnapshot(snapshotPath, snapshot);
	cache.remove();
	console.log(
		`${snapshotPath}: ${Object.keys(ways).length} ways, ${Object.keys(nodes).length} nodes, ${fetched} elevations fetched${resumed ? `, ${resumed} resumed from ${path.basename(cache.file)}` : ''}`,
	);
}

await main();
