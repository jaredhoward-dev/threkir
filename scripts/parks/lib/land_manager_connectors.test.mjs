// Land-manager connectors (decisions § 2863) and realignments (§ 2871): the
// spec's shape, the geometry taken from the cited line, and each gate rule,
// pass and refuse.
// Run: node --test scripts/parks/lib/land_manager_connectors.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { assertTrailReview, footAccessWarnings, haversineM } from './course_geometry.mjs';
import { gateCourse } from './golive_gate.mjs';
import { joinKey } from './join_roads.mjs';
import {
	LAND_MANAGER_CONNECTOR_MAX_M,
	LAND_MANAGER_SHARE_MAX,
	NPS_PUBLIC_TRAILS_URL,
	ON_LINE_MAX_M,
	REALIGNMENT_LENGTH_TOLERANCE,
	REALIGNMENT_MAX_M,
	connectorMetres,
	connectorRunFailures,
	connectorRuns,
	connectorShareFailure,
	connectorSearchCircles,
	connectorSpecs,
	connectorWays,
	featureQueryUrl,
	gateParkConnectors,
	landManagerLineRequests,
	lineKey,
	nearestOnLine,
	parseLandManagerLine,
	gateParkRealignments,
	pinnedNodes,
	realignedMetres,
	realignedRunFailures,
	realignedWays,
	realignmentSearchCircles,
	realignmentSpecs,
	snapshotWithLandManagerLines,
	trailNameKey,
} from './land_manager_connectors.mjs';

// At the equator a degree of longitude is ~111.3 km: 0.0001 deg is ~11 m.
const M = 1 / 111320;
const nodes = {
	1: { lat: 0, lon: 0, ele: 100 },
	2: { lat: 0, lon: 60 * M, ele: 110 },
};
const ref = lineKey(NPS_PUBLIC_TRAILS_URL, 42);
/** The land manager's line: from node 1 out 20 m north, along, and back down to node 2. */
const bent = {
	layer_url: NPS_PUBLIC_TRAILS_URL,
	feature_id: 42,
	name: 'Garnet Hill Loop Trail',
	queried_at: '2026-12-04',
	coordinates: /** @type {Array<[number, number]>} */ ([
		[-50 * M, 0],
		[0, 0],
		[0, 20 * M],
		[60 * M, 20 * M],
		[60 * M, 0],
		[100 * M, 0],
	]),
};
const spec = { nodes: [1, 2], layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42, reason: 'NPS draws the trail across the gap' };
const review = (/** @type {any[]} */ list) => ({ checked_at: '2026-12-04', source_urls: [], designated: [], refused: {}, land_manager_connectors: list });
const roadsFetched = (/** @type {any[]} */ roads = []) => ({ joins: [joinKey([1, 2])], roads });

test('the spec must name two different OSM nodes and a reason, once each', () => {
	assert.deepEqual(connectorSpecs(review([spec])), [spec]);
	assert.deepEqual(connectorSpecs(undefined), []);
	assert.throws(() => connectorSpecs(review([{ ...spec, nodes: [1] }])), /must name two different OSM node ids/);
	assert.throws(() => connectorSpecs(review([{ ...spec, nodes: [1, 1] }])), /must name two different OSM node ids/);
	assert.throws(() => connectorSpecs(review([{ ...spec, nodes: [-1, 2] }])), /must name two different OSM node ids/);
	assert.throws(() => connectorSpecs(review([{ ...spec, reason: ' ' }])), /1-2 needs a reason/);
	assert.throws(() => connectorSpecs(review([spec, { ...spec, nodes: [2, 1] }])), /2-1 twice/);
	assert.throws(() => connectorSpecs({ land_manager_connectors: {} }), /must be a list/);
});

test('the feature query asks the layer for one object id as WGS 84 GeoJSON', () => {
	const url = new URL(featureQueryUrl(NPS_PUBLIC_TRAILS_URL, 42));
	assert.equal(url.origin + url.pathname, `${NPS_PUBLIC_TRAILS_URL}/query`);
	assert.equal(url.searchParams.get('objectIds'), '42');
	assert.equal(url.searchParams.get('outSR'), '4326');
	assert.equal(url.searchParams.get('f'), 'geojson');
});

test('parse keeps the line, its trail name and the query date, and refuses anything else', () => {
	const body = { features: [{ id: 42, properties: { OBJECTID: 42, TRLNAME: ' Stagecoach Road Trail ' }, geometry: { type: 'LineString', coordinates: [[-110.1234567891, 44.1], [-110.2, 44.2]] } }] };
	assert.deepEqual(parseLandManagerLine(body, NPS_PUBLIC_TRAILS_URL, 42, '2026-12-04'), {
		layer_url: NPS_PUBLIC_TRAILS_URL,
		feature_id: 42,
		name: 'Stagecoach Road Trail',
		queried_at: '2026-12-04',
		coordinates: [[-110.1234568, 44.1], [-110.2, 44.2]],
	});
	assert.throws(() => parseLandManagerLine({}, NPS_PUBLIC_TRAILS_URL, 42, '2026-12-04'), /no features list/);
	assert.throws(() => parseLandManagerLine({ features: [] }, NPS_PUBLIC_TRAILS_URL, 42, '2026-12-04'), /no such feature/);
	const multi = { features: [{ id: 42, properties: {}, geometry: { type: 'MultiLineString', coordinates: [] } }] };
	assert.throws(() => parseLandManagerLine(multi, NPS_PUBLIC_TRAILS_URL, 42, '2026-12-04'), /one LineString, got MultiLineString/);
	const bad = { features: [{ id: 42, properties: {}, geometry: { type: 'LineString', coordinates: [[0, 0], [0, 95]] } }] };
	assert.throws(() => parseLandManagerLine(bad, NPS_PUBLIC_TRAILS_URL, 42, '2026-12-04'), /malformed point/);
});

test('nearestOnLine projects onto the nearest segment', () => {
	const p = nearestOnLine({ lat: 25 * M, lon: 30 * M }, bent.coordinates);
	assert.equal(p.seg, 2);
	assert.ok(Math.abs(p.m - 5) < 0.1, `${p.m}`);
});

test('the connector follows the cited line between its two nodes, not a straight step', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	assert.deepEqual(built.unsourced, []);
	const [way] = built.ways;
	assert.equal(way.nodes[0], 1);
	assert.equal(way.nodes[way.nodes.length - 1], 2);
	assert.deepEqual(way.tags, { highway: 'path', name: 'Garnet Hill Loop Trail' });
	assert.equal(way.connector, true);
	// 20 m up, 60 m along, 20 m down: the line's own shape.
	assert.ok(Math.abs(way.lengthM - 100) < 0.5, `${way.lengthM}`);
	assert.deepEqual(way.endOffM.map((m) => Math.round(m)), [0, 0]);
	const inner = way.nodes.slice(1, -1).map((id) => built.nodes[String(id)]);
	assert.equal(inner.length, 2);
	assert.ok(inner.every((n) => n.lat > 19 * M));
	// Elevation is interpolated by distance between the end nodes.
	assert.deepEqual(inner.map((n) => n.ele), [102, 108]);
	// Reversed ends give the same line the other way.
	const back = connectorWays([{ ...spec, nodes: [2, 1] }], nodes, { [ref]: bent }).ways[0];
	assert.ok(Math.abs(back.lengthM - way.lengthM) < 1e-6);
});

test('a connector with no source, or whose line was never fetched, is unsourced', () => {
	const noSource = connectorWays([{ nodes: [1, 2], reason: 'gap', layer_url: /** @type {any} */ (undefined), feature_id: /** @type {any} */ (undefined) }], nodes, {});
	assert.equal(noSource.ways.length, 0);
	assert.match(noSource.unsourced[0].why, /names no land-manager layer URL and feature id/);
	const notFetched = connectorWays([spec], nodes, undefined);
	assert.match(notFetched.unsourced[0].why, /has no fetched line/);
	assert.deepEqual(
		gateParkConnectors(noSource, nodes, roadsFetched()).map((f) => f.check),
		['join_gap'],
	);
	assert.throws(() => connectorWays([{ ...spec, nodes: [1, 9] }], nodes, { [ref]: bent }), /node 9 is missing/);
});

test('the gate passes a sourced connector on its line, under the cap, with no road across it', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	assert.deepEqual(gateParkConnectors(built, { ...nodes, ...built.nodes }, roadsFetched()), []);
});

test('the gate refuses a connector over the length cap', () => {
	const long = { ...bent, coordinates: /** @type {Array<[number, number]>} */ ([[0, 0], [0, 200 * M], [60 * M, 200 * M], [60 * M, 0]]) };
	const built = connectorWays([spec], nodes, { [ref]: long });
	assert.ok(built.ways[0].lengthM > LAND_MANAGER_CONNECTOR_MAX_M);
	const f = gateParkConnectors(built, { ...nodes, ...built.nodes }, roadsFetched());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, new RegExp(`runs 459 m, over ${LAND_MANAGER_CONNECTOR_MAX_M} m`));
});

test('the gate refuses a connector whose end node is not on the cited line', () => {
	const off = { ...bent, coordinates: /** @type {Array<[number, number]>} */ ([[0, 0], [0, 20 * M], [60 * M, 20 * M], [60 * M, (ON_LINE_MAX_M + 5) * M]]) };
	const built = connectorWays([spec], nodes, { [ref]: off });
	const f = gateParkConnectors(built, { ...nodes, ...built.nodes }, roadsFetched());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, new RegExp(`node 2 lies 14\\.9 m from the cited line .*#42, over ${ON_LINE_MAX_M} m`));
});

test('the gate refuses a road across the connector, and stages one whose roads were not fetched', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	const all = { ...nodes, ...built.nodes };
	const road = { id: 77, tags: { highway: 'residential', name: 'Cottage Lane' }, geometry: /** @type {Array<[number, number]>} */ ([[30 * M, 30 * M], [10 * M, 30 * M]]) };
	const f = gateParkConnectors(built, all, roadsFetched([road]));
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /crosses Cottage Lane \(way 77\)/);
	assert.deepEqual(gateParkConnectors(built, all, undefined).map((x) => x.check), ['source_data']);
	assert.deepEqual(gateParkConnectors(built, all, { joins: [], roads: [] }).map((x) => x.check), ['source_data']);
});

test('a course may run at most LAND_MANAGER_SHARE_MAX on connectors', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	const all = { ...nodes, ...built.nodes };
	const seq = built.ways[0].nodes;
	assert.ok(Math.abs(connectorMetres(seq, all, built.ways) - built.ways[0].lengthM) < 0.1);
	const atCap = connectorMetres(seq, all, built.ways) / LAND_MANAGER_SHARE_MAX;
	assert.equal(connectorShareFailure(seq, all, built.ways, atCap), null);
	const over = connectorShareFailure(seq, all, built.ways, atCap - 10);
	assert.equal(over?.check, 'join_gap');
	assert.match(over?.detail ?? '', /of the course runs on land-manager connectors, over 5 %/);
});

test('the go-live gate reads the connector share on a course', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	/** @type {Record<string, { lat: number, lon: number, ele?: number | null }>} */
	const all = { ...nodes, 3: { lat: -10 * M, lon: 30 * M, ele: 100 } };
	Object.assign(all, built.nodes);
	const trail = { id: 10, nodes: [2, 3, 1], tags: { highway: 'path', name: 'Loop' } };
	const sequence = [...built.ways[0].nodes, 3, 1];
	const failures = gateCourse({
		shape: 'loop',
		raceDistance: null,
		laps: null,
		lapM: null,
		sequence,
		lapSequence: null,
		nodes: all,
		ways: [trail, ...built.ways],
		line: sequence.map((id) => ({ lat: all[String(id)].lat, lng: all[String(id)].lon })),
		review: { checked_at: '2026-12-04', source_urls: [], designated: [10], refused: {} },
		snapshot: { road_crossings: { nodes: {} }, rail_crossings: { nodes: {} }, course_ends: { ends: [] } },
	});
	assert.ok(failures.some((f) => f.check === 'join_gap' && /land-manager connectors/.test(f.detail)));
});

test('the trail review passes a connector as its own entry, not an unchecked way', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	const trail = { id: 10, nodes: [2, 3, 1], tags: { highway: 'path' } };
	const sequence = [...built.ways[0].nodes, 3, 1];
	assert.deepEqual(assertTrailReview(sequence, [trail, ...built.ways], { checked_at: '2026-12-04', source_urls: [], designated: [10], refused: {} }), []);
	assert.ok(haversineM({ lat: 0, lng: 0 }, { lat: 0, lng: 60 * M }) > 59);
});

/**
 * Connectors along the equator, each on its own straight cited line: `ends`
 * are [from, to] in metres east of node 1's spot, one connector per pair.
 *
 * @param {Array<[number, number]>} ends
 */
function straightConnectors(ends) {
	/** @type {Record<string, { lat: number, lon: number, ele?: number | null }>} */
	const at = {};
	/** @type {Record<string, any>} */
	const lines = {};
	const specs = ends.map(([from, to], i) => {
		const [a, b] = [Math.round(from) + 1, Math.round(to) + 1];
		at[String(a)] = { lat: 0, lon: from * M, ele: 100 };
		at[String(b)] = { lat: 0, lon: to * M, ele: 100 };
		const featureId = 100 + i;
		lines[lineKey(NPS_PUBLIC_TRAILS_URL, featureId)] = {
			layer_url: NPS_PUBLIC_TRAILS_URL,
			feature_id: featureId,
			name: null,
			queried_at: '2026-12-04',
			coordinates: [[(from - 5) * M, 0], [(to + 5) * M, 0]],
		};
		return { nodes: [a, b], layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: featureId, reason: 'NPS draws the trail across the gap' };
	});
	const built = connectorWays(specs, at, lines);
	assert.deepEqual(built.unsourced, []);
	return { built, all: { ...at, ...built.nodes } };
}

test('two connectors chained at a node are one stretch, and over the cap together they are refused', () => {
	const { built, all } = straightConnectors([[0, 140], [140, 280]]);
	assert.ok(built.ways.every((w) => w.lengthM <= LAND_MANAGER_CONNECTOR_MAX_M));
	// Each connector passes the park gate alone.
	const joins = { joins: built.ways.map((w) => joinKey(w.spec.nodes)), roads: [] };
	assert.deepEqual(gateParkConnectors(built, all, joins), []);
	const sequence = [1, 141, 281];
	const runs = connectorRuns(sequence, all, built.ways);
	assert.equal(runs.length, 1);
	assert.ok(Math.abs(runs[0].lengthM - 280) < 0.5, `${runs[0].lengthM}`);
	assert.deepEqual(connectorRunFailures(sequence, all, built.ways), [
		{ check: 'join_gap', detail: `runs 280 m on land-manager connectors 1-141, 141-281 in one go at 0 m, over ${LAND_MANAGER_CONNECTOR_MAX_M} m` },
	]);
});

test('two connectors chained at a node pass when together they are under the cap', () => {
	const { built, all } = straightConnectors([[0, 120], [120, 240]]);
	const sequence = [1, 121, 241];
	assert.ok(Math.abs(connectorRuns(sequence, all, built.ways)[0].lengthM - 240) < 0.5);
	assert.deepEqual(connectorRunFailures(sequence, all, built.ways), []);
});

test('two connectors with mapped trail between them are two stretches, each held to the cap alone', () => {
	const { built, all } = straightConnectors([[0, 200], [210, 410]]);
	const sequence = [1, 201, 211, 411];
	const runs = connectorRuns(sequence, all, built.ways);
	assert.deepEqual(runs.map((r) => [Math.round(r.fromM), Math.round(r.lengthM), r.connectors]), [
		[0, 200, [[1, 201]]],
		[210, 200, [[211, 411]]],
	]);
	assert.deepEqual(connectorRunFailures(sequence, all, built.ways), []);
	assert.ok(Math.abs(connectorMetres(sequence, all, built.ways) - 400) < 0.5);
});

test('one connector walked out and back is one stretch of both ways', () => {
	const { built, all } = straightConnectors([[0, 200]]);
	const f = connectorRunFailures([1, 201, 1], all, built.ways);
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /^runs 400 m on land-manager connector 1-201 in one go/);
});

test('the go-live gate refuses a course that chains connectors over the cap', () => {
	const { built, all } = straightConnectors([[0, 140], [140, 280]]);
	all['2000'] = { lat: -1000 * M, lon: 140 * M, ele: 100 };
	const trail = { id: 10, nodes: [281, 2000, 1], tags: { highway: 'path', name: 'Loop' } };
	const sequence = [1, 141, 281, 2000, 1];
	const failures = gateCourse({
		shape: 'loop',
		raceDistance: null,
		laps: null,
		lapM: null,
		sequence,
		lapSequence: null,
		nodes: all,
		ways: [trail, ...built.ways],
		line: sequence.map((id) => ({ lat: all[String(id)].lat, lng: all[String(id)].lon })),
		review: { checked_at: '2026-12-04', source_urls: [], designated: [10], refused: {} },
		snapshot: { road_crossings: { nodes: {} }, rail_crossings: { nodes: {} }, course_ends: { ends: [] } },
	});
	assert.ok(failures.some((f) => f.check === 'join_gap' && /^runs 280 m on land-manager connectors 1-141, 141-281 in one go/.test(f.detail)), JSON.stringify(failures));
});

test('the features to fetch: one per cited layer and feature, in the order first cited, none for an unsourced entry', () => {
	const other = 'https://example.org/arcgis/rest/services/Trails/FeatureServer/3';
	const specs = connectorSpecs(
		review([
			{ ...spec, nodes: [1, 2] },
			{ ...spec, nodes: [3, 4], layer_url: other, feature_id: 7 },
			{ ...spec, nodes: [5, 6] },
			{ nodes: [7, 8], reason: 'no source named' },
			{ ...spec, nodes: [9, 10], feature_id: 'x' },
		]),
	);
	assert.deepEqual(landManagerLineRequests(specs), [
		{ key: ref, layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42 },
		{ key: lineKey(other, 7), layer_url: other, feature_id: 7 },
	]);
	assert.deepEqual(landManagerLineRequests([]), []);
});

test('the motor-road search circle reaches the farthest point of a connector that bends away from its ends', () => {
	const built = connectorWays([spec], nodes, { [ref]: bent });
	const [circle] = connectorSearchCircles(built.ways, { ...nodes, ...built.nodes });
	assert.deepEqual(circle.a, { lat: 0, lon: 0 });
	assert.deepEqual(circle.b, { lat: 0, lon: 60 * M });
	// The ends' midpoint is 30 m from each; the line's corners 20 m north of
	// the ends lie sqrt(30^2 + 20^2) = 36.1 m from it, so the circle is 72.1 m
	// across, wider than the 60 m straight gap.
	assert.ok(Math.abs(circle.gapM - 2 * Math.hypot(30, 20)) < 0.5, `gapM ${circle.gapM}`);
	const corner = built.nodes[String(built.ways[0].nodes[1])];
	const mid = { lat: 0, lng: 30 * M };
	assert.ok(circle.gapM / 2 >= haversineM(mid, { lat: corner.lat, lng: corner.lon }) - 1e-9);
});

test('a straight connector gets the circle a join of the same gap would', () => {
	const straight = { ...bent, coordinates: /** @type {Array<[number, number]>} */ ([[-10 * M, 0], [70 * M, 0]]) };
	const built = connectorWays([spec], nodes, { [ref]: straight });
	const [circle] = connectorSearchCircles(built.ways, { ...nodes, ...built.nodes });
	assert.ok(Math.abs(circle.gapM - haversineM({ lat: 0, lng: 0 }, { lat: 0, lng: 60 * M })) < 0.5, `gapM ${circle.gapM}`);
	assert.deepEqual(connectorSearchCircles([], nodes), []);
});

test('--land-manager-lines-only replaces the lines and join roads, keeps the rest in order and course_ends last', () => {
	const before = { fetched_at: '2026-01-01', nodes: { 1: nodes[1] }, join_roads: { joins: ['old'] }, land_manager_lines: { old: bent }, course_ends: { x: 1 }, ways: [] };
	const lines = { [ref]: bent };
	const roads = { joins: [joinKey([1, 2])], roads: [] };
	const after = snapshotWithLandManagerLines(before, lines, roads);
	assert.deepEqual(Object.keys(after), ['fetched_at', 'nodes', 'ways', 'join_roads', 'land_manager_lines', 'course_ends']);
	assert.equal(after.join_roads, roads);
	assert.equal(after.land_manager_lines, lines);
	assert.deepEqual(before.land_manager_lines, { old: bent }, 'the input is not changed');
	// A park whose connectors were removed loses both keys; one with no course ends gets none.
	const cleared = snapshotWithLandManagerLines({ nodes: {}, join_roads: {}, land_manager_lines: {} }, null, null);
	assert.deepEqual(Object.keys(cleared), ['nodes']);
});

// Realignments (decisions § 2871). OSM way 50 runs east along the equator
// from node 10 to node 16, 20 m apart, but draws nodes 12-14 15 m north of the
// land manager's line, which runs straight along the equator. Node 13 is also
// on way 51, a side trail.
/** @type {Record<string, { lat: number, lon: number, ele?: number | null }>} */
const rNodes = {
	10: { lat: 0, lon: -20 * M, ele: 100 },
	11: { lat: 0, lon: 0, ele: 100 },
	12: { lat: 15 * M, lon: 20 * M, ele: 110 },
	13: { lat: 15 * M, lon: 40 * M, ele: 120 },
	14: { lat: 15 * M, lon: 60 * M, ele: 130 },
	15: { lat: 0, lon: 80 * M, ele: 140 },
	16: { lat: 0, lon: 100 * M, ele: 140 },
	17: { lat: 40 * M, lon: 40 * M, ele: 120 },
};
const osmWays = {
	50: { id: 50, nodes: [10, 11, 12, 13, 14, 15, 16], tags: { highway: 'path', name: 'Two Hour Horse Ride Trail', horse: 'designated' } },
};
const rRef = lineKey(NPS_PUBLIC_TRAILS_URL, 5932);
const straightLine = {
	layer_url: NPS_PUBLIC_TRAILS_URL,
	feature_id: 5932,
	name: 'Two Hour Horse Ride Trail',
	queried_at: '2026-12-04',
	coordinates: /** @type {Array<[number, number]>} */ ([[-30 * M, 0], [40 * M, 0], [110 * M, 0]]),
};
const rSpec = { way: 50, nodes: [11, 15], layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 5932, reason: 'OSM draws the stretch up to 15 m off the NPS line' };
const rReview = (/** @type {any[]} */ list) => ({ checked_at: '2026-12-04', source_urls: [], designated: [50], refused: {}, land_manager_realignments: list });
const rRoads = (/** @type {any[]} */ roads = []) => ({ joins: [joinKey([11, 15])], roads });
const rBuild = (/** @type {any} */ line = straightLine, /** @type {any} */ s = rSpec, /** @type {Record<string, any>} */ ways = osmWays) => realignedWays([s], ways, rNodes, { [rRef]: line });

test('a realignment names its OSM way, two of its nodes and a reason, once each', () => {
	assert.deepEqual(realignmentSpecs(rReview([rSpec])), [rSpec]);
	assert.deepEqual(realignmentSpecs(undefined), []);
	const alias = { ...rSpec, name_alias_source: 'https://www.nps.gov/thingstodo/yell-trail-garnet-hill.htm' };
	assert.deepEqual(realignmentSpecs(rReview([alias])), [alias]);
	assert.throws(() => realignmentSpecs(rReview([{ ...rSpec, way: undefined }])), /must name the OSM way it redraws/);
	assert.throws(() => realignmentSpecs(rReview([{ ...rSpec, nodes: [11, 11] }])), /two different OSM nodes of way 50/);
	assert.throws(() => realignmentSpecs(rReview([{ ...rSpec, reason: '' }])), /way 50 11-15 needs a reason/);
	assert.throws(() => realignmentSpecs(rReview([{ ...rSpec, name_alias_source: 'see the map' }])), /name_alias_source must be the https URL/);
	assert.throws(() => realignmentSpecs(rReview([rSpec, { ...rSpec, nodes: [15, 11] }])), /way 50 15-11 twice/);
	assert.throws(() => realignmentSpecs({ land_manager_realignments: {} }), /must be a list/);
});

test('a realigned stretch walks the cited line under the OSM way\'s id and tags, and the rest of the way stays OSM\'s', () => {
	const built = rBuild();
	assert.deepEqual(built.unsourced, []);
	const [way] = built.ways;
	assert.equal(way.id, 50);
	assert.equal(way.realigned, true);
	assert.deepEqual(way.tags, osmWays[50].tags);
	assert.equal(way.nodes[0], 11);
	assert.equal(way.nodes[way.nodes.length - 1], 15);
	// The line's own 80 m, not OSM's 15 m detour (25 + 20 + 20 + 25 = 90 m).
	assert.ok(Math.abs(way.lengthM - 80) < 0.5, `${way.lengthM}`);
	assert.ok(Math.abs(way.osmLengthM - 90) < 0.5, `${way.osmLengthM}`);
	const inner = way.nodes.slice(1, -1).map((id) => built.nodes[String(id)]);
	assert.equal(inner.length, 1);
	assert.equal(inner[0].lat, 0);
	// Elevation is read off the OSM stretch at the same fraction: halfway is node 13.
	assert.equal(inner[0].ele, 120);
	assert.deepEqual(way.droppedJunctions, []);
	assert.deepEqual(built.pieces.get(50)?.map((w) => w.nodes), [[10, 11], way.nodes, [15, 16]]);
	assert.ok(built.pieces.get(50)?.every((w) => w.id === 50));
	// Named from the far end first, the stretch is still drawn in the way's direction.
	const back = rBuild(straightLine, { ...rSpec, nodes: [15, 11] }).ways[0];
	assert.deepEqual(back.nodes, way.nodes);
	assert.deepEqual(gateParkRealignments(rBuild(straightLine, { ...rSpec, nodes: [15, 11] }), { ...rNodes, ...built.nodes }, rRoads()), []);
});

test('a realignment refuses a node off its way, a way missing from the snapshot and two that overlap', () => {
	assert.throws(() => rBuild(straightLine, { ...rSpec, nodes: [11, 17] }), /node 17 is not on way 50/);
	assert.throws(() => rBuild(straightLine, { ...rSpec, way: 99 }), /way 99 is missing from the snapshot/);
	assert.throws(
		() => realignedWays([rSpec, { ...rSpec, nodes: [13, 16] }], osmWays, rNodes, { [rRef]: straightLine }),
		/realignments of way 50 overlap/,
	);
	const two = realignedWays([{ ...rSpec, nodes: [10, 12] }, { ...rSpec, nodes: [14, 16] }], osmWays, rNodes, { [rRef]: straightLine });
	assert.deepEqual(two.pieces.get(50)?.map((w) => w.nodes[0]), [10, 12, 14]);
});

test('a realignment with no source, or whose line was never fetched, is unsourced and leaves the OSM way whole', () => {
	const none = rBuild(straightLine, { ...rSpec, layer_url: undefined, feature_id: undefined });
	assert.equal(none.ways.length, 0);
	assert.equal(none.pieces.size, 0);
	assert.match(none.unsourced[0].why, /names no land-manager layer URL and feature id/);
	const notFetched = realignedWays([rSpec], osmWays, rNodes, undefined);
	assert.match(notFetched.unsourced[0].why, /has no fetched line/);
	const f = gateParkRealignments(none, rNodes, rRoads());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /^land-manager realignment of way 50 11-15 names no/);
});

test('the gate passes a realignment on its line, of the same trail, of a like length, with no road across it', () => {
	const built = rBuild();
	assert.deepEqual(gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads()), []);
});

test('the gate refuses a realignment whose end node is not on the cited line', () => {
	const off = { ...straightLine, coordinates: /** @type {Array<[number, number]>} */ ([[-30 * M, 0], [40 * M, 0], [80 * M, -(ON_LINE_MAX_M + 2) * M], [110 * M, -(ON_LINE_MAX_M + 2) * M]]) };
	const built = rBuild(off);
	const f = gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, new RegExp(`node 15 lies 11\\.4 m from the cited line .*#5932, over ${ON_LINE_MAX_M} m`));
});

test('the gate refuses a realignment onto a line of another name unless the alias is cited', () => {
	const other = { ...straightLine, name: 'Stagecoach Road Trail' };
	const f = gateParkRealignments(rBuild(other), rNodes, rRoads());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /the OSM way is named "Two Hour Horse Ride Trail" and the cited line "Stagecoach Road Trail"/);
	const aliased = rBuild(other, { ...rSpec, name_alias_source: 'https://www.nps.gov/example' });
	assert.deepEqual(gateParkRealignments(aliased, { ...rNodes, ...aliased.nodes }, rRoads()), []);
	const unnamed = rBuild(straightLine, rSpec, /** @type {any} */ ({ 50: { ...osmWays[50], tags: { highway: 'path' } } }));
	assert.match(gateParkRealignments(unnamed, rNodes, rRoads())[0].detail, /the OSM way is named nothing/);
	// "Garnet Hill Loop" in OSM is the layer's "Garnet Hill Loop Trail".
	assert.equal(trailNameKey('Garnet Hill Loop'), trailNameKey('Garnet Hill Loop Trail'));
	assert.notEqual(trailNameKey('One Hour Horse Ride Trail'), trailNameKey('Two Hour Horse Ride Trail'));
});

test('the gate refuses a realignment whose cited stretch is far longer or shorter than the OSM one', () => {
	// The line climbs 40 m north and back: 160 m against OSM's 90 m.
	const loopy = { ...straightLine, coordinates: /** @type {Array<[number, number]>} */ ([[-30 * M, 0], [0, 0], [0, 40 * M], [80 * M, 40 * M], [80 * M, 0], [110 * M, 0]]) };
	const built = rBuild(loopy);
	assert.ok(built.ways[0].lengthM / built.ways[0].osmLengthM - 1 > REALIGNMENT_LENGTH_TOLERANCE);
	const f = gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /the cited stretch is 160 m and the OSM stretch 90 m, 77\.8 % apart, over 25 %/);
});

test('the gate refuses a realignment longer than REALIGNMENT_MAX_M in one go', () => {
	const far = 1200;
	/** @type {Record<string, any>} */
	const longNodes = { ...rNodes, 15: { lat: 0, lon: far * M, ele: 140 }, 16: { lat: 0, lon: (far + 20) * M, ele: 140 } };
	const longLine = { ...straightLine, coordinates: /** @type {Array<[number, number]>} */ ([[-30 * M, 0], [(far + 30) * M, 0]]) };
	const built = realignedWays([rSpec], osmWays, longNodes, { [rRef]: longLine });
	assert.ok(built.ways[0].lengthM > REALIGNMENT_MAX_M);
	const f = gateParkRealignments(built, { ...longNodes, ...built.nodes }, rRoads());
	assert.ok(f.some((x) => x.check === 'join_gap' && new RegExp(`redraws 1199 m, over ${REALIGNMENT_MAX_M} m`).test(x.detail)), JSON.stringify(f));
});

test('the gate refuses a realignment that would drop a junction another way makes on the stretch', () => {
	const ways = { ...osmWays, 51: { id: 51, nodes: [13, 17], tags: { highway: 'path', name: 'Side Trail' } } };
	const built = rBuild(straightLine, rSpec, ways);
	assert.deepEqual(built.ways[0].droppedJunctions, [13]);
	const f = gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads());
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /would drop node 13, which another way, the way itself, a join, a connector or a course pin also uses/);
	// Split at the junction, the two halves pass.
	const split = realignedWays([{ ...rSpec, nodes: [11, 13] }, { ...rSpec, nodes: [13, 15] }], ways, rNodes, { [rRef]: straightLine });
	assert.deepEqual(split.ways.flatMap((w) => w.droppedJunctions), []);
});

test('the gate refuses a road across a realignment, and stages one whose roads were not fetched', () => {
	const built = rBuild();
	const all = { ...rNodes, ...built.nodes };
	const road = { id: 78, tags: { highway: 'service', name: 'Stagecoach Road' }, geometry: /** @type {Array<[number, number]>} */ ([[5 * M, 50 * M], [-5 * M, 50 * M]]) };
	const f = gateParkRealignments(built, all, rRoads([road]));
	assert.deepEqual(f.map((x) => x.check), ['join_gap']);
	assert.match(f[0].detail, /crosses Stagecoach Road \(way 78\)/);
	assert.deepEqual(gateParkRealignments(built, all, undefined).map((x) => x.check), ['source_data']);
	const [circle] = realignmentSearchCircles(built.ways, all);
	assert.ok(Math.abs(circle.gapM - 80) < 0.5, `gapM ${circle.gapM}`);
});

test('realigned metres count with connectors toward LAND_MANAGER_SHARE_MAX, and not toward the connector cap', () => {
	const built = rBuild();
	const all = { ...rNodes, ...built.nodes };
	const seq = built.ways[0].nodes;
	const m = realignedMetres(seq, all, built.ways);
	assert.ok(Math.abs(m - 80) < 0.5, `${m}`);
	assert.deepEqual(connectorRunFailures(seq, all, built.ways), []);
	assert.equal(connectorShareFailure(seq, all, built.ways, m / LAND_MANAGER_SHARE_MAX), null);
	const over = connectorShareFailure(seq, all, built.ways, m / LAND_MANAGER_SHARE_MAX - 10);
	assert.match(over?.detail ?? '', /of the course runs on land-manager realignments, over 5 %/);
	// With a connector walked too, the two are summed.
	const conn = connectorWays([spec], nodes, { [ref]: bent });
	const both = { ...all, ...nodes, ...conn.nodes };
	const seq2 = [...conn.ways[0].nodes];
	const total = connectorMetres(seq2, both, conn.ways) + m;
	const failure = connectorShareFailure([...seq, ...seq2], both, [...built.ways, ...conn.ways], total / LAND_MANAGER_SHARE_MAX - 10);
	assert.match(failure?.detail ?? '', /land-manager connectors and realignments, over 5 %/);
});

test('the features to fetch include each realignment\'s cited line', () => {
	assert.deepEqual(landManagerLineRequests([...connectorSpecs(review([spec])), ...realignmentSpecs(rReview([rSpec]))]), [
		{ key: ref, layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 42 },
		{ key: rRef, layer_url: NPS_PUBLIC_TRAILS_URL, feature_id: 5932 },
	]);
});

test('a reversed spec keeps each end-offset message on its own node', () => {
	const off = { ...straightLine, coordinates: /** @type {Array<[number, number]>} */ ([[-30 * M, 0], [40 * M, 0], [80 * M, -(ON_LINE_MAX_M + 2) * M], [110 * M, -(ON_LINE_MAX_M + 2) * M]]) };
	const built = rBuild(off, { ...rSpec, nodes: [15, 11] });
	assert.deepEqual(built.ways[0].nodes[0], 11, 'drawn in the way\'s own direction');
	assert.ok(built.ways[0].endOffM[0] > ON_LINE_MAX_M, 'offset 0 is node 15, the spec\'s first');
	const f = gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads());
	assert.equal(f.length, 1);
	assert.match(f[0].detail, /way 50 15-11: node 15 lies 11\.4 m from the cited line/);
});

test('a spec end the way passes twice is refused as ambiguous, and an inner node the way passes twice is a dropped junction', () => {
	const closed = { 70: { id: 70, nodes: [11, 12, 13, 14, 15, 11], tags: osmWays[50].tags } };
	assert.throws(() => rBuild(straightLine, { ...rSpec, way: 70, nodes: [11, 13] }, closed), /node 11 is on way 70 more than once/);
	const touching = { 71: { id: 71, nodes: [10, 11, 12, 13, 14, 15, 16, 13], tags: osmWays[50].tags } };
	const built = rBuild(straightLine, { ...rSpec, way: 71 }, touching);
	assert.deepEqual(built.ways[0].droppedJunctions, [13]);
	assert.match(gateParkRealignments(built, { ...rNodes, ...built.nodes }, rRoads())[0].detail, /would drop node 13/);
});

test('a node the park pins elsewhere is a junction a realignment may not drop', () => {
	const park = {
		trail_review: { joins: [{ nodes: [12, 99], reason: 'x' }], land_manager_connectors: [{ nodes: [98, 14] }] },
		courses: [{ start_node: 97, direction: 'cw' }],
		race_courses: [{ via: [96, 95], lead_in_via: [94], loop_via: [93, 13] }],
	};
	assert.deepEqual([...pinnedNodes(park)].sort((a, b) => a - b), [12, 13, 14, 93, 94, 95, 96, 97, 98, 99]);
	assert.deepEqual(pinnedNodes({}).size, 0);
	const built = realignedWays([rSpec], osmWays, rNodes, { [rRef]: straightLine }, pinnedNodes(park));
	assert.deepEqual(built.ways[0].droppedJunctions, [12, 13, 14]);
	// Pinning the realignment's own ends drops nothing.
	assert.deepEqual(realignedWays([rSpec], osmWays, rNodes, { [rRef]: straightLine }, [11, 15]).ways[0].droppedJunctions, []);
});

// Way 60 runs east along the equator, nodes 20-24 every 450 m, with a
// land-manager line along the same equator.
/** @type {Record<string, { lat: number, lon: number, ele?: number | null }>} */
const longNodes = Object.fromEntries([20, 21, 22, 23, 24].map((id, k) => [String(id), { lat: 0, lon: k * 450 * M, ele: 100 }]));
const longWays = { 60: { id: 60, nodes: [20, 21, 22, 23, 24], tags: osmWays[50].tags } };
const longLine = { ...straightLine, coordinates: /** @type {Array<[number, number]>} */ ([[-10 * M, 0], [1900 * M, 0]]) };
const longBuild = (/** @type {number[][]} */ pairs) => {
	const built = realignedWays(pairs.map((nodes) => ({ ...rSpec, way: 60, nodes })), longWays, longNodes, { [rRef]: longLine });
	return { built, all: { ...longNodes, ...built.nodes }, ways: /** @type {any[]} */ (built.pieces.get(60)) };
};
const walk = (/** @type {any[]} */ ways) => ways.reduce((/** @type {number[]} */ seq, w) => [...seq, ...(seq.length ? w.nodes.slice(1) : w.nodes)], []);

test('two realignments sharing an end node are one stretch, refused when together they run over REALIGNMENT_MAX_M', () => {
	const { built, all, ways } = longBuild([[20, 22], [22, 24]]);
	// Each is 900 m, under the cap alone, so the park gate passes both.
	assert.deepEqual(gateParkRealignments(built, all, { joins: [joinKey([20, 22]), joinKey([22, 24])], roads: [] }), []);
	const f = realignedRunFailures(walk(ways), all, ways);
	assert.equal(f.length, 1);
	assert.match(f[0].detail, new RegExp(`runs 1798 m on the land manager's line in one go \\(realignment of way 60 20-22, realignment of way 60 22-24\\) at 0 m, over ${REALIGNMENT_MAX_M} m`));
});

test('two realignments sharing an end node pass when together they are under the cap', () => {
	const { all, ways } = longBuild([[20, 21], [21, 22]]);
	assert.deepEqual(realignedRunFailures(walk(ways), all, ways), []);
	// Out and back over one 900 m realignment is one 1800 m stretch.
	const one = longBuild([[20, 22]]);
	const [stretch] = one.ways;
	assert.equal(realignedRunFailures([...stretch.nodes, ...stretch.nodes.slice(0, -1).reverse()], one.all, one.ways).length, 1);
});

test('a realignment chained to a connector is one stretch for the realignment cap, and a connector run alone is not its business', () => {
	const { all, ways } = longBuild([[22, 24]]);
	const realigned = ways.find((w) => w.realigned);
	/** @type {Record<string, any>} */
	const withConn = { ...all, 30: { lat: 0, lon: 650 * M, ele: 100 } };
	// A connector from node 30 to node 22, 250 m: at the connector cap, and 1150 m with the realignment.
	const connector = { id: -100000, nodes: [30, 22], connector: /** @type {true} */ (true), spec: { nodes: [30, 22] } };
	const seq = [30, ...realigned.nodes];
	const f = realignedRunFailures(seq, withConn, [connector, ...ways]);
	assert.equal(f.length, 1);
	assert.match(f[0].detail, /runs 1149 m on the land manager's line in one go \(connector 30-22, realignment of way 60 22-24\)/);
	assert.deepEqual(connectorRunFailures(seq, withConn, [connector, ...ways]), []);
	assert.deepEqual(realignedRunFailures([30, 22], withConn, [connector]), []);
});

test('a course over two pieces of one realigned way reports that way once in the trail review and foot checks', () => {
	const bike = { 50: { ...osmWays[50], tags: { highway: 'path', name: 'Two Hour Horse Ride Trail', bicycle: 'designated' } } };
	const built = rBuild(straightLine, rSpec, bike);
	const pieces = /** @type {any[]} */ (built.pieces.get(50));
	assert.equal(pieces.length, 3);
	const seq = walk(pieces);
	assert.throws(
		() => assertTrailReview(seq, pieces, { checked_at: '2026-12-04', source_urls: [], designated: [], refused: {} }),
		(/** @type {Error} */ err) => (err.message.match(/way 50 has not been checked/g) ?? []).length === 1,
	);
	assert.equal(footAccessWarnings(seq, pieces).length, 1);
});

test('the go-live gate holds a course on two adjacent realignments over the cap', () => {
	const { all, ways } = longBuild([[20, 22], [22, 24]]);
	const seq = walk(ways);
	const failures = gateCourse({
		shape: 'loop',
		raceDistance: null,
		laps: null,
		lapM: null,
		sequence: seq,
		lapSequence: null,
		nodes: all,
		ways,
		line: seq.map((/** @type {number} */ id) => ({ lat: all[String(id)].lat, lng: all[String(id)].lon })),
		review: { checked_at: '2026-12-04', source_urls: [], designated: [60], refused: {} },
		snapshot: { road_crossings: { nodes: {} }, rail_crossings: { nodes: {} }, course_ends: { ends: [] } },
	});
	assert.ok(failures.some((f) => f.check === 'join_gap' && /on the land manager's line in one go/.test(f.detail)), JSON.stringify(failures));
});
