// The build's linear race course wiring (decisions § 2581): buildPark over a
// small spec and snapshot, end to end through the manifest, the GeoJSON and
// the load payload.
// Run: node --test scripts/parks/lib/build_park.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { ADJUSTED_ATTRIBUTION, buildPark } from '../build.mjs';
import { cataloguePayload } from './catalogue_payload.mjs';

// A straight trail east along the equator, nodes 1..61 ~111.2 m apart
// (~6.7 km). Way 31 is a bare cycleway, which only foot_confirmed opens.
const nodes = Object.fromEntries(
	Array.from({ length: 61 }, (_, i) => [String(i + 1), { lat: 0, lon: i * 0.001, ele: 10 + (i % 5) }]),
);
const tags = { highway: 'cycleway', name: 'Test Trail', surface: 'asphalt' };
const ways = {
	30: { id: 30, version: 1, tags: { ...tags, foot: 'designated' }, nodes: Array.from({ length: 31 }, (_, i) => i + 1) },
	31: { id: 31, version: 1, tags, nodes: Array.from({ length: 31 }, (_, i) => i + 31) },
};

function spec() {
	/** @returns {Record<string, any>} */
	const race = (/** @type {Record<string, unknown>} */ r) => ({
		race_distance: '5k',
		surface: 'road',
		osm_ways: [30, 31],
		via: [1, 61],
		offset_m: 0,
		route_guide: { getting_there: 'Park at the lot.', ground_checked_at: null },
		...r,
	});
	return {
		park: {
			slug: 'test-trail',
			name: 'Test Trail',
			kind: 'trail',
			agency: 'other',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.org/trail',
		},
		trail_review: {
			checked_at: '2026-11-19',
			source_urls: ['https://example.org/map.pdf'],
			designated: [30, 31],
			refused: {},
			/** @type {Record<string, string> | undefined} */
			foot_confirmed: { 31: 'shared-use path per the land manager' },
		},
		courses: [],
		race_courses: [
			race({ slug: 'p2p', name: 'Test Trail, point to point', course_shape: 'point_to_point', anchor: 'via_end', via_ends_at_trail_end: true, checkpoint_count: 2 }),
			race({ slug: 'oab', name: 'Test Trail, out and back', course_shape: 'out_and_back', anchor: 'via_start', checkpoint_count: 3 }),
		],
	};
}

// What the go-live gate reads besides the ways: no road crossings, and a car
// park beside each course end (the trail's two ends and its 1.5 km mark).
const lot = (/** @type {number} */ lng) => ({ lat: 0.0005, lng, parking: [{ id: 'way/9', lat: 0.001, lng, m: 56, tags: { amenity: 'parking' } }], roads: [] });
const surroundings = {
	road_crossings: { nodes: {} },
	rail_crossings: { nodes: {} },
	course_ends: { ends: [{ ...lot(0), lat: 0 }, { ...lot(0.06), lat: 0 }, { ...lot(0.015034), lat: 0 }] },
};

/**
 * Build `s` in a throwaway park directory and return a reader over the outputs.
 *
 * @param {ReturnType<typeof spec>} s
 * @param {{ snapshotWays?: Record<string, any>, warn?: (message: string) => void, extra?: Record<string, unknown> }} [options]
 */
function build(s, { snapshotWays = ways, warn = (/** @type {string} */ _m) => {}, extra = surroundings } = {}) {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-'));
	try {
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		fs.writeFileSync(path.join(dir, 'snapshot.json'), JSON.stringify({ fetched_at: '2026-11-19', ways: snapshotWays, nodes, ...extra }));
		const out = buildPark(dir, { warn });
		return (/** @type {string} */ file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file))));
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

test('a point-to-point course measures the race distance and finishes at the trail end', () => {
	const read = build(spec());
	const manifest = read('manifest.json');
	assert.equal(manifest.park.kind, 'trail');
	const p2p = manifest.race_courses[0];
	assert.deepEqual([p2p.course_shape, p2p.distance_m, p2p.laps], ['point_to_point', 5000, undefined]);
	assert.ok(p2p.start && p2p.finish && !p2p.start_finish);
	assert.equal(p2p.finish.lng, 0.06, 'anchored at the via end, it finishes on the last node');
	assert.ok(!p2p.route_guide.steps.some((/** @type {{ kind: string }} */ st) => st.kind === 'direction'));
	assert.deepEqual(
		read('p2p.geojson').features.map((/** @type {any} */ f) => f.properties.kind),
		['race_course', 'start', 'finish', 'checkpoint', 'checkpoint'],
	);
});

test('an out-and-back course turns at half the distance, on its last checkpoint', () => {
	const oab = build(spec())('manifest.json').race_courses[1];
	assert.deepEqual([oab.course_shape, oab.distance_m, oab.turn_at_m], ['out_and_back', 5000, 2500]);
	assert.deepEqual(oab.start_finish, { lat: 0, lng: 0 });
	assert.equal(oab.checkpoints.length, 3);
	assert.equal(oab.checkpoints[2].lng, 0.022483, 'the last checkpoint sits on the turn, 2500 m out');
	assert.ok(oab.checkpoints.every((/** @type {{ lng: number }} */ c) => c.lng <= 0.022483), 'all on the way out');
});

test('the built manifest loads with each shape and no laps', () => {
	const read = build(spec());
	const payload = cataloguePayload(read('manifest.json'), read);
	assert.deepEqual(
		payload.courses.map((c) => [c.slug, c.course_shape, c.laps, c.official_distance_m]),
		[
			['p2p', 'point_to_point', null, 5000],
			['oab', 'out_and_back', null, 5000],
		],
	);
});

test('the gate puts a park live when every course passes, and the build reads no release from park.json', () => {
	const manifest = build(spec())('manifest.json');
	assert.deepEqual(manifest.release, { status: 'live' });
	assert.deepEqual(manifest.race_courses.map((/** @type {any} */ c) => c.gate_failures), [[], []]);
	assert.throws(() => build(/** @type {any} */ ({ ...spec(), release: { status: 'live' } })), /declares a release, but the go-live gate derives it/);
});

test('a course that fails is held while its passing sibling loads; missing data still holds a course', () => {
	// The point-to-point keeps its ends; the out-and-back's start has no course_ends entry.
	const extra = { road_crossings: { nodes: {} }, rail_crossings: { nodes: {} }, course_ends: { ends: [{ ...lot(0.06), lat: 0 }, { ...lot(0.015034), lat: 0 }] } };
	const manifest = build(spec(), { extra })('manifest.json');
	assert.equal(manifest.release.status, 'live');
	assert.deepEqual(manifest.release.held.map((/** @type {any} */ h) => h.course), ['oab']);
	assert.match(manifest.release.held[0].reason, /^Go-live gate failed: source_data\./);
	assert.deepEqual(manifest.race_courses[0].gate_failures, []);
});

test('missing gate data stages the park, never publishes it', () => {
	const manifest = build(spec(), { extra: {} })('manifest.json');
	assert.equal(manifest.release.status, 'staged');
	assert.match(manifest.release.reason, /^Go-live gate failed: p2p: source_data; oab: source_data\./);
});

test('a bare cycleway with no foot confirmation holds the course that walks it on foot_access', () => {
	const s = spec();
	delete s.trail_review.foot_confirmed;
	const manifest = build(s)('manifest.json');
	assert.equal(manifest.release.status, 'live', 'the out-and-back stays on way 30 and passes');
	assert.deepEqual(manifest.release.held.map((/** @type {any} */ h) => h.course), ['p2p']);
	assert.deepEqual(manifest.race_courses[0].gate_failures, [
		{ check: 'foot_access', detail: 'way 31 is closed to people on foot (highway=cycleway)' },
	]);
});

test('the build warns, and still builds, on a bike-designated path with no foot tag', () => {
	// York River State Park's bike-only trails are tagged exactly this way.
	const bikeWays = { ...ways, 30: { ...ways[30], tags: { highway: 'path', bicycle: 'designated', name: 'Bike Trail' } } };
	/** @type {string[]} */
	const warnings = [];
	const read = build(spec(), { snapshotWays: bikeWays, warn: (m) => warnings.push(m) });
	assert.equal(read('manifest.json').race_courses.length, 2);
	assert.equal(warnings.length, 2, 'once per course that walks it');
	assert.match(warnings[0], /^p2p: way 30 \(bicycle=designated with no foot tag\) may be bike-only; check the land manager's trail map/);
	assert.match(warnings[1], /^oab: way 30 /);

	const confirmed = spec();
	/** @type {Record<string, string>} */ (confirmed.trail_review.foot_confirmed)[30] = 'open to walkers per the park trail map';
	warnings.length = 0;
	build(confirmed, { snapshotWays: bikeWays, warn: (m) => warnings.push(m) });
	assert.deepEqual(warnings, [], 'the land manager\'s word in foot_confirmed settles it');
});

test('a course anchored at the trail end can finish short of it, and the guard still reads the real end', () => {
	const s = spec();
	s.race_courses[0].offset_m = 50;
	const p2p = build(s)('manifest.json').race_courses[0];
	assert.equal(p2p.distance_m, 5000);
	assert.ok(Math.abs(p2p.finish.lng - (0.06 - 50 / 111194.93)) < 1e-6, 'finishes 50 m before the trail end');
});

test('an out-and-back puts its checkpoints on the way out, the last on the turn, so none overlap', () => {
	const s = spec();
	s.race_courses[1].checkpoint_count = 2;
	const oab = build(s)('manifest.json').race_courses[1];
	assert.deepEqual(oab.checkpoints.map((/** @type {{ lng: number }} */ c) => c.lng), [0.011242, 0.022483]);
});
test('the build refuses a via_ends_at_trail_end course whose via stops short of the end', () => {
	const s = spec();
	s.race_courses[0].via = [1, 60];
	assert.throws(() => build(s), /p2p: via_ends_at_trail_end, but the via's last node \(node 60\) joins 2 edges/);
});

test('the build refuses listed fords its snapshot fetched no waterways around, and places a ford step where they cross one', () => {
	const s = spec();
	/** @type {any} */ (s.trail_review).fords = [30];
	assert.throws(() => build(s), /trail_review\.fords lists way\(s\) 30 that its waterways were not fetched around; run node scripts\/parks\/fetch_snapshot\.mjs --waterways-only/);
	const stale = { ...surroundings, waterways: { ford_ways: [31], ways: [] } };
	assert.throws(() => build(s, { extra: stale }), /lists way\(s\) 30 that/);
	// A stream across way 30 at 2.3 km (between nodes 21 and 22 of the 0.001-degree grid), inside both courses.
	const stream = { id: 900, waterway: 'stream', line: [{ lat: 0.001, lon: 0.0205 }, { lat: -0.001, lon: 0.0205 }] };
	const read = build(s, { extra: { ...surroundings, waterways: { ford_ways: [30], ways: [stream] } } });
	const fords = read('manifest.json').race_courses.map((/** @type {any} */ c) =>
		c.route_guide.steps.filter((/** @type {any} */ st) => st.crossing === 'ford').length);
	assert.deepEqual(fords, [1, 2], "the point-to-point crosses once, the out-and-back out and back");
});

test('the build refuses a lead-in that doubles back over its own nodes, naming the course and the node', () => {
	// Out past node 3 and back to node 2, as Elizabeth Furnace's lead-in once was: the
	// distance can still look right, so the build names it before the loop is traced.
	const s = spec();
	s.race_courses.push({
		slug: 'laps',
		name: 'Test Trail, laps',
		race_distance: '5k',
		course_shape: 'loop',
		surface: 'road',
		osm_ways: [30, 31],
		lead_in_via: [1, 3, 2],
		loop_via: [2, 4, 2],
		laps: 1,
		checkpoints_per_lap: 1,
	});
	assert.throws(() => build(s), /^Error: laps: the lead-in revisits node 2 \(steps 2 and 4 of 4\)/);
});

/**
 * The test trail with way 31 cut loose from way 30: it starts at node 100,
 * `gapM` east of node 31, as OSM draws a near-miss junction.
 *
 * @param {number} gapM
 */
function gappedBuild(
	gapM,
	/** @type {Array<{ nodes: number[], reason: string }> | undefined} */ joins,
	/** @type {import('./join_roads.mjs').JoinRoad[]} */ roads = [],
	/** @type {(s: ReturnType<typeof spec>) => void} */ edit = () => {},
) {
	const s = spec();
	/** @type {any} */ (s.trail_review).joins = joins;
	edit(s);
	const gapped = { ...ways, 31: { ...ways[31], nodes: [100, ...ways[31].nodes.slice(1)] } };
	const gappedNodes = { ...nodes, 100: { lat: 0, lon: 0.03 + gapM / 111195, ele: 10 } };
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-'));
	try {
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		const joinRoads = joins ? { join_roads: { joins: joins.map((j) => [...j.nodes].sort((x, y) => x - y).join('-')), roads } } : {};
		fs.writeFileSync(path.join(dir, 'snapshot.json'), JSON.stringify({ fetched_at: '2026-11-19', ways: gapped, nodes: gappedNodes, ...surroundings, ...joinRoads }));
		const out = buildPark(dir);
		return (/** @type {string} */ file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file))));
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

test('a trail_review join closes a near-miss junction, is reported with its gap, and adds no guide step', () => {
	assert.throws(() => gappedBuild(2.9, undefined), /not reachable/);
	const read = gappedBuild(2.9, [{ nodes: [31, 100], reason: 'near-miss junction in OSM' }]);
	const p2p = read('manifest.json').race_courses.find((/** @type {any} */ c) => c.slug === 'p2p');
	assert.deepEqual(p2p.joins, [{ nodes: [31, 100], gap_m: 2.9 }]);
	assert.equal(p2p.distance_m, 5000);
	assert.deepEqual(
		p2p.route_guide.steps.map((/** @type {any} */ s) => s.kind),
		['start', 'checkpoint', 'checkpoint', 'finish'],
	);
});

test('a join over the cap stages the park, naming its gap', () => {
	const manifest = gappedBuild(15, [{ nodes: [31, 100], reason: 'near-miss junction in OSM' }])('manifest.json');
	assert.deepEqual(manifest.gate.park_failures, [{ check: 'join_gap', detail: 'join 31-100 spans 15.0 m, over 10 m' }]);
	assert.match(manifest.release.reason, /^Go-live gate failed: park: join_gap/);
});

test('a join a road runs across between its nodes stages the park; one with no join_roads stages on source_data', () => {
	const across = /** @type {import('./join_roads.mjs').JoinRoad} */ ({
		id: 77,
		tags: { highway: 'service' },
		geometry: [[-0.0001, 0.03 + 1.45 / 111195], [0.0001, 0.03 + 1.45 / 111195]],
	});
	const joins = [{ nodes: [31, 100], reason: 'near-miss junction in OSM' }];
	const manifest = gappedBuild(2.9, joins, [across])('manifest.json');
	assert.deepEqual(manifest.gate.park_failures, [
		{ check: 'join_gap', detail: 'join 31-100 crosses an unnamed service road (way 77) between its nodes; map the trail\'s crossing in OSM instead' },
	]);
	assert.equal(manifest.release.status, 'staged');
	assert.equal(gappedBuild(2.9, joins, [])('manifest.json').release.status, 'live');
});

test('a land-manager connector across a gap lands in the manifest with its source, length and attribution', () => {
	// Way 31 starts at node 100, 50 m east of node 31: wider than a join may
	// close, so the land manager's line carries the course across it.
	const gapM = 50;
	const layer = 'https://mapservices.nps.gov/arcgis/rest/services/NationalDatasets/NPS_Public_Trails/FeatureServer/0';
	const s = spec();
	/** @type {any} */ (s.trail_review).land_manager_connectors = [{ nodes: [31, 100], layer_url: layer, feature_id: 42, reason: 'NPS draws the trail across the gap' }];
	const gapped = { ...ways, 31: { ...ways[31], nodes: [100, ...ways[31].nodes.slice(1)] } };
	const gappedNodes = { ...nodes, 100: { lat: 0, lon: 0.03 + gapM / 111195, ele: 10 } };
	const line = { layer_url: layer, feature_id: 42, name: 'Test Trail', queried_at: '2026-12-04', coordinates: [[0.0299, 0], [0.031, 0]] };
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-'));
	/** @type {(file: string) => any} */
	let read;
	try {
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		fs.writeFileSync(
			path.join(dir, 'snapshot.json'),
			JSON.stringify({
				fetched_at: '2026-11-19',
				ways: gapped,
				nodes: gappedNodes,
				...surroundings,
				join_roads: { joins: ['31-100'], roads: [] },
				land_manager_lines: { [`${layer}#42`]: line },
			}),
		);
		const out = buildPark(dir);
		read = (file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file))));
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
	const manifest = read('manifest.json');
	assert.deepEqual(manifest.gate.park_failures, []);
	assert.match(manifest.attribution, /; trail connectors: the land manager's trail map, cited per course$/);
	const p2p = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'p2p');
	assert.deepEqual(p2p.land_manager_connectors, [{ nodes: [31, 100], length_m: gapM, layer_url: layer, feature_id: 42 }]);
	assert.equal(p2p.source_ref, `way/30,way/31,land_manager/${layer}#42`);
	assert.deepEqual(p2p.gate_failures, []);
	// The out-and-back turns before the gap, so it walks no connector and cites none.
	const oab = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'oab');
	assert.equal(oab.land_manager_connectors, undefined);
	assert.equal(oab.source_ref, 'way/30,way/31');
});

/**
 * The test trail with way 30's stretch from node 5 to node 6 (or `to`)
 * realigned onto a land-manager line that runs 5.5 m north of OSM's between
 * them, built end to end.
 *
 * @param {Record<string, unknown>} lineOverrides
 * @param {number} to
 */
function realignedBuild(lineOverrides = {}, to = 6) {
	const layer = 'https://mapservices.nps.gov/arcgis/rest/services/NationalDatasets/NPS_Public_Trails/FeatureServer/0';
	const s = spec();
	/** @type {any} */ (s.trail_review).land_manager_realignments = [
		{ way: 30, nodes: [5, to], layer_url: layer, feature_id: 5932, reason: 'OSM draws the stretch 5.5 m off the land manager\'s line' },
	];
	const line = {
		layer_url: layer,
		feature_id: 5932,
		name: 'Test Trail',
		queried_at: '2026-12-04',
		coordinates: [[0.003, 0], [0.004, 0], [0.0042, 0.00005], [0.0048, 0.00005], [0.005, 0], [0.006, 0], [0.01, 0]],
		...lineOverrides,
	};
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-'));
	try {
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		fs.writeFileSync(
			path.join(dir, 'snapshot.json'),
			JSON.stringify({
				fetched_at: '2026-11-19',
				ways,
				nodes,
				...surroundings,
				join_roads: { joins: [`5-${to}`], roads: [] },
				land_manager_lines: { [`${layer}#5932`]: line },
			}),
		);
		const out = buildPark(dir);
		return { layer, read: (/** @type {string} */ file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file)))) };
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

test('a land-manager realignment walks the cited line in place of the OSM stretch, and the course still cites the OSM way', () => {
	const { layer, read } = realignedBuild();
	const manifest = read('manifest.json');
	assert.deepEqual(manifest.gate.park_failures, []);
	assert.match(manifest.attribution, /; realigned trail: the land manager's trail map, cited per course$/);
	// The out-and-back runs 2.5 km out from node 1, through the realigned stretch.
	const oab = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'oab');
	assert.equal(oab.land_manager_realignments.length, 1);
	const [r] = oab.land_manager_realignments;
	assert.deepEqual({ way: r.way, nodes: r.nodes, layer_url: r.layer_url, feature_id: r.feature_id }, { way: 30, nodes: [5, 6], layer_url: layer, feature_id: 5932 });
	assert.ok(r.length_m > r.osm_length_m, `${r.length_m} vs ${r.osm_length_m}`);
	assert.equal(oab.source_ref, `way/30,way/31,land_manager/${layer}#5932`);
	assert.equal(oab.land_manager_connectors, undefined);
	assert.deepEqual(oab.gate_failures, []);
	assert.equal(oab.distance_m, 5000);
	// The GeoJSON line runs along the land manager's line, 5.5 m north of OSM's.
	const coords = read('oab.geojson').features[0].geometry.coordinates;
	assert.ok(coords.some((/** @type {number[]} */ c) => c[1] > 0.00004 && c[0] > 0.0041 && c[0] < 0.0049));
	// The point-to-point starts east of node 10 and walks none of it.
	const p2p = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'p2p');
	assert.equal(p2p.land_manager_realignments, undefined);
	assert.equal(p2p.source_ref, 'way/30,way/31');
});

test('a course walking realigned stretches over LAND_MANAGER_SHARE_MAX is held under join_gap', () => {
	// Nodes 5 to 10 are 556 m, walked out and back: over 5 % of the 5 km.
	const manifest = realignedBuild({ coordinates: [[0.003, 0], [0.01, 0]] }, 10).read('manifest.json');
	assert.deepEqual(manifest.gate.park_failures, []);
	const oab = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'oab');
	assert.deepEqual(oab.gate_failures, [{ check: 'join_gap', detail: '22.2 % of the course runs on land-manager realignments, over 5 %' }]);
});

test('a realignment onto a line of another trail stages the park under join_gap', () => {
	const manifest = realignedBuild({ name: 'Other Trail' }).read('manifest.json');
	assert.deepEqual(manifest.gate.park_failures.map((/** @type {any} */ f) => f.check), ['join_gap']);
	assert.match(manifest.gate.park_failures[0].detail, /way 30 5-6: the OSM way is named "Test Trail" and the cited line "Other Trail"/);
	assert.equal(manifest.release.status, 'staged');
});

test('every committed park rebuilds byte for byte from its spec and snapshot', () => {
	const root = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'catalogue');
	for (const region of fs.readdirSync(root)) {
		for (const park of fs.readdirSync(path.join(root, region))) {
			const dir = path.join(root, region, park);
			for (const [file, contents] of buildPark(dir)) {
				assert.equal(contents, fs.readFileSync(file, 'utf8'), `${file} is stale`);
			}
		}
	}
});

test('a dated seasonal closure lands on the loop and race courses it names, and a course it skips gets no key', () => {
	// A committed park with a loop course and race courses, built in a copy
	// with dated closures added to its trail_review (decisions § 2660).
	const source = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'catalogue', 'us-va', 'pocahontas');
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-seasons-'));
	try {
		const s = JSON.parse(fs.readFileSync(path.join(source, 'park.json'), 'utf8'));
		const closure = (/** @type {Record<string, unknown>} */ dated) => ({
			trails: 'The test trails',
			closure: 'Closed for the test season.',
			source_urls: ['https://example.org/closures'],
			...dated,
		});
		s.trail_review.seasonal_closures = [
			closure({ courses: ['beaver-lake-trail', 'swift-creek-5k'], closed_from: '11-01', reopens_on: '05-15' }),
			closure({ courses: ['swift-creek-5k'], closed_from: null, reopens_on: '2027-03-01' }),
			// Prose only: no dates, so it reaches no course.
			closure({}),
		];
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		fs.copyFileSync(path.join(source, 'snapshot.json'), path.join(dir, 'snapshot.json'));
		const out = buildPark(dir);
		const read = (/** @type {string} */ file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file))));
		const manifest = read('manifest.json');
		const loop = manifest.courses.find((/** @type {any} */ c) => c.slug === 'beaver-lake-trail');
		assert.deepEqual(loop.seasonal_closures, [{ closed_from: '11-01', reopens_on: '05-15' }]);
		const race = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'swift-creek-5k');
		assert.deepEqual(race.seasonal_closures, [
			{ closed_from: '11-01', reopens_on: '05-15' },
			{ closed_from: null, reopens_on: '2027-03-01' },
		]);
		const untouched = manifest.race_courses.find((/** @type {any} */ c) => c.slug === 'swift-creek-10k');
		assert.equal('seasonal_closures' in untouched, false, 'a course no dated closure names carries no key');
		const payload = cataloguePayload(manifest, read);
		const bySlug = Object.fromEntries(payload.courses.map((c) => [c.slug, c.seasonal_closures]));
		assert.deepEqual(bySlug['beaver-lake-trail'], [{ closed_from: '11-01', reopens_on: '05-15' }]);
		assert.equal(bySlug['swift-creek-5k'].length, 2);
		assert.deepEqual(bySlug['swift-creek-10k'], [], 'the payload loads an empty list for it');
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
});

const M_PER_DEG = (Math.PI / 180) * 6371008.8;
const correction = { from_m: 1500, to_m: 1800, shift_m: -5, reason: 'the way is traced from old imagery', surveyed_on: '2026-12-07', runners: 6 };

test('a line correction is applied before the course is cut, measured, checkpointed, guided and gated', () => {
	const plain = build(spec());
	const s = spec();
	s.race_courses[0].line_corrections = [correction];
	const read = build(s);
	const manifest = read('manifest.json');
	const [p2p, oab] = manifest.race_courses;
	const [p2p0, oab0] = plain('manifest.json').race_courses;

	assert.deepEqual(p2p.line_corrections, [{ ...correction, taper_m: 25 }]);
	assert.equal(p2p.geometry_source, 'osm');
	assert.equal(manifest.attribution, `© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP; ${ADJUSTED_ATTRIBUTION}`);
	assert.deepEqual(oab, oab0, 'a correction is one course\'s own: its sibling on the same ways is built as before');
	assert.ok(!('line_corrections' in oab));

	// Cut after the correction: still exactly the race distance, finishing on
	// the trail end, so the start line gives way by what the tapers added.
	assert.equal(p2p.distance_m, 5000);
	assert.deepEqual(p2p.finish, p2p0.finish);
	const added = 2 * (Math.hypot(25, 5) - 25);
	assert.ok(Math.abs((p2p.start.lng - p2p0.start.lng) * M_PER_DEG - added) < 0.2, 'the start moves up the trail by the added length');

	// The drawn line: eastbound, a negative shift is to the left, north.
	const line = read('p2p.geojson').features[0].geometry.coordinates;
	const startM = p2p0.start.lng * M_PER_DEG;
	const shifted = line.filter((/** @type {number[]} */ c) => Math.abs(c[1] * M_PER_DEG - 5) < 0.2);
	assert.ok(shifted.length >= 2);
	assert.ok(Math.abs(shifted[0][0] * M_PER_DEG - startM - 1500) < 0.2, 'from 1500 m of the uncorrected line');
	assert.ok(Math.abs(shifted[shifted.length - 1][0] * M_PER_DEG - startM - 1800) < 0.2, 'to 1800 m of it');
	assert.ok(line.every((/** @type {number[]} */ c) => c[1] === 0 || c[0] * M_PER_DEG > startM + 1474), 'nothing moves short of the taper');

	// The checkpoint a third of the way round sits on the corrected line.
	assert.ok(Math.abs(p2p.checkpoints[0].lat * M_PER_DEG - 5) < 0.2);
	assert.equal(p2p0.checkpoints[0].lat, 0);
	assert.equal(p2p.checkpoints[1].lat, 0);

	assert.equal(p2p.route_guide.steps.length, p2p0.route_guide.steps.length);
	assert.deepEqual(p2p.gate_failures, []);
	assert.deepEqual(manifest.release, { status: 'live' });
	assert.equal(cataloguePayload(manifest, read).attribution, manifest.attribution);
});

test('an out-and-back is corrected on its way out and comes back over the same ground', () => {
	const s = spec();
	s.race_courses[1].line_corrections = [{ ...correction, from_m: 1000, to_m: 1300, shift_m: 5 }];
	const read = build(s);
	const oab = read('manifest.json').race_courses[1];
	assert.deepEqual([oab.distance_m, oab.turn_at_m], [5000, 2500]);
	const line = read('oab.geojson').features[0].geometry.coordinates;
	const south = line.filter((/** @type {number[]} */ c) => Math.abs(c[1] * M_PER_DEG + 5) < 0.2);
	assert.ok(south.length >= 4 && south.length % 2 === 0, 'the same shifted vertices out and back');
	assert.ok(oab.checkpoints[2].lng < 0.022483, 'the turn comes sooner along the trail: the way out is longer');

	const past = spec();
	past.race_courses[1].line_corrections = [{ ...correction, from_m: 2400, to_m: 2600 }];
	assert.throws(() => build(past), /^Error: oab: line_corrections: entry 1: to_m 2600 is past 2500\.0 m, the end of the line's first pass/);
});

test('the build refuses a correction below the survey floor, naming the course', () => {
	const s = spec();
	s.race_courses[0].line_corrections = [{ ...correction, runners: 4 }];
	assert.throws(() => build(s), /^Error: p2p: line_corrections: entry 1: runners 4 is under the floor of 5 distinct runners/);
	s.race_courses[0].line_corrections = [];
	assert.throws(() => build(s), /^Error: p2p: line_corrections: must be a list of at least one correction/);
});

test('a correction cannot move a join the park gate measures, and one clear of it leaves the park checks as they were', () => {
	// The join 31-100 sits about 1661 m into the point-to-point course.
	const join = [{ nodes: [31, 100], reason: 'near-miss junction in OSM' }];
	const plain = gappedBuild(2.9, join)('manifest.json');
	assert.throws(
		() => gappedBuild(2.9, join, [], (s) => { s.race_courses[0].line_corrections = [correction]; }),
		/^Error: p2p: line_corrections: the range 1500-1800 m and its 25 m tapers move node (31|100) \(16\d\d\.\d m\), which is on a trail_review join/,
	);
	const clear = gappedBuild(2.9, join, [], (s) => { s.race_courses[0].line_corrections = [{ ...correction, from_m: 500, to_m: 800 }]; })('manifest.json');
	assert.deepEqual(clear.gate, plain.gate);
	assert.deepEqual(clear.release, plain.release);
	assert.deepEqual(clear.race_courses[0].joins, plain.race_courses[0].joins, 'the join is walked and measured as before');
	assert.equal(clear.race_courses[0].line_corrections.length, 1);
});

test('a correction that moves a course end past the fetched course_ends holds the course until they are fetched again', () => {
	const s = spec();
	s.race_courses[0].line_corrections = [{ ...correction, from_m: 4700, to_m: 5000, shift_m: 12 }];
	const p2p = build(s)('manifest.json').race_courses[0];
	assert.ok(Math.abs(p2p.finish.lat * M_PER_DEG + 12) < 0.2, 'the finish itself is 12 m to the right');
	assert.deepEqual(p2p.gate_failures.map((/** @type {{ check: string }} */ f) => f.check), ['source_data']);
	assert.match(p2p.gate_failures[0].detail, /no course_ends entry within 10 m of the finish/);
});

test('a trace failure of the uncorrected course is reported as the spec\'s, not the correction\'s', () => {
	assert.throws(
		() => gappedBuild(2.9, undefined, [], (s) => { s.race_courses[0].line_corrections = [correction]; }),
		(/** @type {Error} */ err) => /not reachable/.test(err.message) && !/line_corrections/.test(err.message),
	);
});

/**
 * A committed park built in a copy with `corrections` on one of its courses.
 * @param {'courses' | 'race_courses'} kind
 * @param {string} slug
 * @param {unknown[]} corrections
 */
function pocahontasWith(kind, slug, corrections) {
	const source = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'catalogue', 'us-va', 'pocahontas');
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'build-park-corrected-'));
	try {
		const s = JSON.parse(fs.readFileSync(path.join(source, 'park.json'), 'utf8'));
		s[kind].find((/** @type {{ slug: string }} */ c) => c.slug === slug).line_corrections = corrections;
		fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(s));
		fs.copyFileSync(path.join(source, 'snapshot.json'), path.join(dir, 'snapshot.json'));
		const out = buildPark(dir, { warn: () => {} });
		const read = (/** @type {string} */ file) => JSON.parse(/** @type {string} */ (out.get(path.join(dir, file))));
		const committed = (/** @type {string} */ file) => JSON.parse(fs.readFileSync(path.join(source, file), 'utf8'));
		return { read, committed };
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

/**
 * How far the corrected line's vertices sit from the committed line, at most.
 * @param {number[][]} line
 * @param {number[][]} from
 */
function furthestM(line, from) {
	const cos = Math.cos((from[0][1] * Math.PI) / 180);
	const xy = (/** @type {number[]} */ c) => [c[0] * cos * M_PER_DEG, c[1] * M_PER_DEG];
	const base = from.map(xy);
	let worst = 0;
	for (const c of line) {
		const [x, y] = xy(c);
		let best = Infinity;
		for (let i = 1; i < base.length; i++) {
			const [ax, ay] = base[i - 1];
			const [dx, dy] = [base[i][0] - ax, base[i][1] - ay];
			const len2 = dx * dx + dy * dy;
			const t = len2 > 0 ? Math.min(Math.max(((x - ax) * dx + (y - ay) * dy) / len2, 0), 1) : 0;
			best = Math.min(best, Math.hypot(ax + t * dx - x, ay + t * dy - y));
		}
		worst = Math.max(worst, best);
	}
	return worst;
}

test('a trail loop is traced, measured and gated over its corrected ground', () => {
	const { read, committed } = pocahontasWith('courses', 'beaver-lake-trail', [{ ...correction, from_m: 700, to_m: 800, shift_m: 5 }]);
	const find = (/** @type {any} */ m) => m.courses.find((/** @type {any} */ c) => c.slug === 'beaver-lake-trail');
	const [loop, loop0] = [find(read('manifest.json')), find(committed('manifest.json'))];
	assert.equal(loop.line_corrections[0].taper_m, 25);
	assert.notEqual(loop.distance_m, loop0.distance_m, 'the distance is measured from the corrected line');
	assert.ok(Math.abs(loop.distance_m - loop0.distance_m) < 20);
	assert.deepEqual(loop.gate_failures, []);
	assert.equal(loop.checkpoints.length, loop0.checkpoints.length);
	assert.ok(loop.route_guide.steps.length > 0);
	const moved = furthestM(read('beaver-lake-trail.geojson').features[0].geometry.coordinates, committed('beaver-lake-trail.geojson').features[0].geometry.coordinates);
	assert.ok(moved > 4.5 && moved < 10.5, `the drawn line sits ${moved.toFixed(1)} m from the committed one at most: the shift, or a mitred corner of it`);
	assert.match(read('manifest.json').attribution, new RegExp(`; ${ADJUSTED_ATTRIBUTION}$`));
	assert.equal(cataloguePayload(read('manifest.json'), read).courses.length, cataloguePayload(committed('manifest.json'), committed).courses.length);
});

test('a lapped race course is corrected on its first lap, then trimmed to its distance and gated', () => {
	const { read, committed } = pocahontasWith('race_courses', 'swift-creek-5k', [{ ...correction, from_m: 700, to_m: 800, shift_m: 5 }]);
	const find = (/** @type {any} */ m, /** @type {string} */ slug) => m.race_courses.find((/** @type {any} */ c) => c.slug === slug);
	const [race, race0] = [find(read('manifest.json'), 'swift-creek-5k'), find(committed('manifest.json'), 'swift-creek-5k')];
	assert.equal(race.distance_m, 5000, 'trimmed after the correction');
	assert.notEqual(race.lap_m, race0.lap_m, 'the lap is measured over the corrected ground');
	assert.equal(race.lead_in_m, race0.lead_in_m, 'the correction is clear of the lead-in');
	assert.ok(Math.abs(race.start_line_from_lead_in_start_m - race0.start_line_from_lead_in_start_m - (race.lap_m - race0.lap_m) / 2) < 0.11, 'each end gives way by half the change');
	assert.deepEqual(race.gate_failures, []);
	const moved = furthestM(read('swift-creek-5k.geojson').features[0].geometry.coordinates, committed('swift-creek-5k.geojson').features[0].geometry.coordinates);
	assert.ok(moved > 4.5 && moved < 10.5, `${moved.toFixed(1)} m`);
	assert.deepEqual(find(read('manifest.json'), 'swift-creek-10k'), find(committed('manifest.json'), 'swift-creek-10k'), 'the 10k on the same lap is another course and is not moved');
	assert.deepEqual(read('manifest.json').release, committed('manifest.json').release);
});

test('nothing a corrected loop carries is measured on the line from before the correction', () => {
	const { read, committed } = pocahontasWith('courses', 'beaver-lake-trail', [{ ...correction, from_m: 700, to_m: 800, shift_m: 5 }]);
	const find = (/** @type {any} */ m) => m.courses.find((/** @type {any} */ c) => c.slug === 'beaver-lake-trail');
	const [loop, loop0] = [find(read('manifest.json')), find(committed('manifest.json'))];
	assert.notEqual(loop.distance_m, loop0.distance_m);
	const steps = loop.route_guide.steps;
	assert.equal(steps.at(-1).kind, 'finish');
	assert.equal(steps.at(-1).at_m, loop.distance_m, 'the route guide finishes at the corrected distance');
	assert.notEqual(steps.at(-1).at_m, loop0.route_guide.steps.at(-1).at_m);
	const pct = ((loop.distance_m - loop.published_distance_m) / loop.published_distance_m) * 100;
	assert.ok(Math.abs(loop.published_deviation_pct - pct) <= 0.1, 'the published-distance check reads the corrected distance');
	assert.notEqual(loop.published_deviation_pct, loop0.published_deviation_pct);
	const line = read('beaver-lake-trail.geojson').features;
	const drawn = line.filter((/** @type {any} */ f) => f.properties.kind === 'checkpoint').map((/** @type {any} */ f) => f.geometry.coordinates);
	assert.deepEqual(drawn, loop.checkpoints.map((/** @type {{ lat: number, lng: number }} */ c) => [c.lng, c.lat]), 'the drawn checkpoints are the manifest\'s');
	const start = line.find((/** @type {any} */ f) => f.properties.kind === 'start_finish').geometry.coordinates;
	assert.deepEqual(start, line[0].geometry.coordinates[0].slice(0, 2), 'the start line is the corrected line\'s first point');
	const corrected = steps.filter((/** @type {any} */ s) => s.kind === 'checkpoint').map((/** @type {any} */ s) => s.at_m);
	const before = loop0.route_guide.steps.filter((/** @type {any} */ s) => s.kind === 'checkpoint').map((/** @type {any} */ s) => s.at_m);
	assert.deepEqual(corrected, before, 'curated checkpoint metres are placed along the corrected line, where the drawn points above sit');
});
