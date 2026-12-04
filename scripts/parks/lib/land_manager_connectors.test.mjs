// Land-manager connectors (decisions § 2863): the spec's shape, the
// geometry taken from the cited line, and each gate rule, pass and refuse.
// Run: node --test scripts/parks/lib/land_manager_connectors.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { assertTrailReview, haversineM } from './course_geometry.mjs';
import { gateCourse } from './golive_gate.mjs';
import { joinKey } from './join_roads.mjs';
import {
	LAND_MANAGER_CONNECTOR_MAX_M,
	LAND_MANAGER_SHARE_MAX,
	NPS_PUBLIC_TRAILS_URL,
	ON_LINE_MAX_M,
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
	snapshotWithLandManagerLines,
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
