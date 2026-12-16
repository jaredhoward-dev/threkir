#!/usr/bin/env node
// Scout a park for race courses (issue #1431): fetch its OSM foot network
// with one Overpass query, then rate the best 5K, 10K, half and marathon laps
// it offers, Build / Maybe / Drop by backtracking, with the way ids of each
// pick to seed a `park.json`. The method is #1430 § "How the routes were
// found"; the logic is in lib/scout_network.mjs and lib/scout_routes.mjs.
//
// A scout is a starting point, not a course: every pick still goes through
// trail_review against the land manager's map, fetch_snapshot.mjs and
// build.mjs, and the go-live gate.
//
// Run (network: one Overpass query, to the first public instance that
// answers, lib/overpass.mjs; PARKS_OVERPASS_URL overrides the list):
//   node scripts/parks/scout.mjs scripts/parks/catalogue/us-va/deep-run
//   node scripts/parks/scout.mjs --boundary relation/11623997 --name "Deep Run Park"
//   node scripts/parks/scout.mjs --around 37.6466,-77.5762 --radius-m 1500 --name "Deep Run Park"
// Offline, against a saved Overpass response (never committed: it is a
// scratch copy of OSM data, and the park's snapshot.json is the reviewed one):
//   node scripts/parks/scout.mjs --raw scripts/parks/catalogue/us-va/deep-run > /tmp/x.json
//   node scripts/parks/scout.mjs --from /tmp/x.json --name "Deep Run Park"
// Each pick says how far its start sits from the nearest public car park the
// same query fetched (`nwr[amenity=parking]`, issue #1431); a response saved
// before that has none, and the report says so.
// By default the scout prefers a start at a public car park: for each distance
// it plans from the nearest lots that have a trail of their own into the
// network and takes a lot start rated Build over the free search's pick
// (planPreferringLot); the report says which it chose and why. --no-lot skips
// the preference. --lot way/<id> fixes the lead-in to that one lot's trail and
// searches laps through its junction only (planFromLot); --lot-junction <node>
// names the junction instead of the nearest.
// Options: --raw (print the Overpass response and stop), --exclude-ways 1,2,3 (ways known closed, e.g. a trail the owner
// has shut), --distances 5k,10k, --json (machine-readable picks),
// --join-max <m> (near-miss joins; default the gate's JOIN_MAX_M, and a pick
// needing a wider one rates Drop), --budget <steps> (the loop search's step
// budget per lap length, default CYCLE_SEARCH_BUDGET), --lead-in <m> (how far
// up its lead-in a start sits, default LEAD_IN_M; under the gate's 10 m
// LEAD_IN_MIN_M it warns, and 0 plans laps of the whole distance with no
// lead-in, rated on backtracking alone, each start on its lap).
// Given a park folder whose snapshot holds `land_manager_lines`, its
// `trail_review.land_manager_connectors` join the network as trail (decisions
// § 2863), so a lap across one is rated like any other; the gate still holds
// each connector to its caps.

import fs from 'node:fs';
import path from 'node:path';

import { fetchOverpass } from './lib/overpass.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { JOIN_MAX_M, haversineM } from './lib/course_geometry.mjs';
import { NEAR_MISS_MAX_M, addLandManagerConnectors, buildNetwork, overpassQuery, parseOverpass } from './lib/scout_network.mjs';
import { LEAD_IN_MIN_M } from './lib/golive_gate.mjs';
import { CYCLE_SEARCH_BUDGET, LEAD_IN_M, SCOUT_DISTANCES, formatReport, lapWays, planDistance, planFromLot, planPreferringLot, startParking } from './lib/scout_routes.mjs';

const USER_AGENT = 'threkir-park-courses/1.0 (+https://github.com/jaredhoward-dev/threkir)';

/** @param {string[]} argv */
function parseArgs(argv) {
	/** @type {Record<string, string | boolean>} */
	const opts = {};
	/** @type {string[]} */
	const rest = [];
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		if (a === '--json' || a === '--no-lot' || a === '--raw') opts[a.slice(2)] = true;
		else if (a === '--save') throw new Error('--save is gone: use --raw and redirect it, e.g. --raw <park folder> > /tmp/x.json');
		else if (a.startsWith('--')) {
			const v = argv[++i];
			if (v === undefined) throw new Error(`${a} needs a value`);
			opts[a.slice(2)] = v;
		} else rest.push(a);
	}
	return { opts, rest };
}

/**
 * A numeric option, or its default when absent.
 *
 * @param {Record<string, string | boolean>} opts
 * @param {string} name
 * @param {number} fallback
 * @param {(n: number) => boolean} ok
 * @param {string} what
 */
function numberOpt(opts, name, fallback, ok, what) {
	const raw = opts[name];
	if (raw === undefined) return fallback;
	const n = Number(raw);
	if (typeof raw !== 'string' || raw.trim() === '' || !ok(n)) throw new Error(`--${name} must be ${what}, not ${raw}`);
	return n;
}

/** @param {number} ms */
function seconds(ms) {
	return `${(ms / 1000).toFixed(1)} s`;
}

async function main() {
	const { opts, rest } = parseArgs(process.argv.slice(2));
	const nearMissMaxM = numberOpt(opts, 'join-max', NEAR_MISS_MAX_M, (n) => Number.isFinite(n) && n >= 0, 'a distance in metres');
	const budget = numberOpt(opts, 'budget', CYCLE_SEARCH_BUDGET, (n) => Number.isInteger(n) && n > 0, 'a positive whole number of steps');
	const leadInM = numberOpt(opts, 'lead-in', LEAD_IN_M, (n) => Number.isFinite(n) && n >= 0, 'a distance in metres');
	if (leadInM === 0) console.warn('--lead-in 0: laps of the whole distance with no lead-in, rated on backtracking alone. Each start lands on its lap, which the gate\'s lead_in check holds: give every pick a lead-in before building it.');
	else if (leadInM < LEAD_IN_MIN_M) console.warn(`--lead-in ${leadInM}: under the gate's ${LEAD_IN_MIN_M} m lead_in floor, so a lap that fits its share exactly puts the start too near the lap and rates Drop.`);
	if (nearMissMaxM > JOIN_MAX_M) console.warn(`Joining near misses up to ${nearMissMaxM} m: a pick that needs a join over the gate's ${JOIN_MAX_M} m rates Drop until the path is mapped.`);
	let name = typeof opts.name === 'string' ? opts.name : null;
	/** @type {string | undefined} */
	let boundary = typeof opts.boundary === 'string' ? opts.boundary : undefined;
	/** @type {any} */
	let parkSpec = null;
	if (rest[0]) {
		const text = readIfExists(path.join(rest[0], 'park.json'));
		if (text === null) throw new Error(`${rest[0]} has no park.json`);
		parkSpec = JSON.parse(text);
		const park = parkSpec.park;
		name ??= park.name;
		boundary ??= park.osm_boundary;
	}
	/** @type {any} */
	let body;
	if (typeof opts.from === 'string') {
		body = JSON.parse(fs.readFileSync(opts.from, 'utf8'));
	} else {
		/** @type {{ lat: number, lng: number, radiusM: number } | undefined} */
		let around;
		if (typeof opts.around === 'string') {
			const [lat, lng] = opts.around.split(',').map(Number);
			around = { lat, lng, radiusM: Number(opts['radius-m'] ?? 1500) };
		}
		const answer = await fetchOverpass(overpassQuery(around ? { around } : { boundary }), {
			userAgent: USER_AGENT,
			onFailover: ({ endpoint, cause, next, waitMs }) =>
				console.warn(
					`Overpass ${endpoint}: ${cause}; trying ${next}${waitMs === null ? ' (the failed one is not asked again)' : ` (the failed one rests ${Math.round(waitMs / 1000)} s)`}`,
				),
		});
		console.warn(`Overpass: answered by ${answer.endpoint}, OSM data as of ${answer.osmBase ?? 'unknown'}`);
		body = answer.body;
		if (opts.raw) {
			process.stdout.write(`${JSON.stringify(body)}\n`);
			return;
		}
	}
	const { ways, nodes, lots } = parseOverpass(body);
	const sawLots = body.elements.some((/** @type {any} */ el) => el?.tags?.amenity === 'parking');
	const built = addLandManagerConnectors(ways, nodes, parkSpec?.trail_review, () => JSON.parse(readIfExists(path.join(rest[0], 'snapshot.json')) ?? '{}').land_manager_lines);
	if (built) {
		for (const u of built.unsourced) console.warn(`Land-manager connector ${u.spec.nodes.join('-')} ${u.why}; left out of the network.`);
		console.warn(`Land-manager connectors in the network: ${built.ways.map((w) => `${w.spec.nodes.join('-')} (${Math.round(w.lengthM)} m)`).join(', ') || 'none'}.`);
	}
	const excludeWayIds = typeof opts['exclude-ways'] === 'string' ? opts['exclude-ways'].split(',').map(Number) : [];
	const net = buildNetwork({ ways, nodes, excludeWayIds, nearMissMaxM });
	const distances = typeof opts.distances === 'string' ? opts.distances.split(',') : SCOUT_DISTANCES;
	const cache = new Map();
	// Progress goes to stderr, so --json output stays clean; a long search
	// says how far through its start nodes it is every 15 s.
	let lastBeat = 0;
	let started = 0;
	/** @param {string} _d */
	const onSearchFor = (_d) => (/** @type {{ distance: string, laps: number, lapM: number, done: boolean, ms?: number, truncated?: boolean }} */ { distance, laps, lapM, done, ms, truncated }) => {
		const what = `${distance}, ${laps} × ${(lapM / 1000).toFixed(2)} km`;
		if (!done) {
			started = Date.now();
			lastBeat = started;
			console.warn(`Searching ${what}...`);
		} else if (truncated) {
			console.warn(`  ${what}: budget exhausted after ${seconds(ms ?? 0)}: a start node used up its share of the ${budget.toLocaleString('en-US')} steps, so a longer loop may exist (--budget raises it).`);
		} else {
			console.warn(`  ${what}: searched in ${seconds(ms ?? 0)}.`);
		}
	};
	const onProgress = (/** @type {{ done: number, of: number, steps: number }} */ { done, of, steps }) => {
		const now = Date.now();
		if (now - lastBeat < 15_000) return;
		lastBeat = now;
		console.warn(`  ... ${done} of ${of} start nodes, ${steps.toLocaleString('en-US')} steps, ${seconds(now - started)}`);
	};
	/** @type {number | null} */
	let lotNode = null;
	const junction = opts['lot-junction'] === undefined ? undefined : numberOpt(opts, 'lot-junction', NaN, (n) => Number.isInteger(n) && n > 0, 'an OSM node id');
	if (typeof opts.lot === 'string') {
		const lot = lots.find((l) => l.id === opts.lot);
		if (!lot) throw new Error(`--lot ${opts.lot} is not a public car park in the response (${lots.map((l) => l.id).join(', ') || 'none'})`);
		let bestM = Infinity;
		for (const id of net.adj.keys()) {
			const n = net.nodes[String(id)];
			const m = haversineM({ lat: n.lat, lng: n.lon }, lot);
			if (m < bestM) {
				bestM = m;
				lotNode = id;
			}
		}
		if (lotNode === null) throw new Error('the network has no node to start from');
		console.warn(`--lot ${opts.lot}: the lead-in is fixed to the trail from node ${lotNode}, ${Math.round(bestM)} m from the lot's centre, to ${junction === undefined ? 'the nearest junction a loop can use' : `node ${junction}`}; laps are searched through that junction only.`);
	}
	const preferLot = lotNode === null && opts['no-lot'] !== true && sawLots && lots.length > 0;
	if (preferLot) console.warn(`Preferring a start at a public car park (${lots.length} in the response); --no-lot skips it, --lot way/<id> fixes one.`);
	const picks = distances.map((d) =>
		lotNode !== null ? (planFromLot(net, d, { lotNode, junction, budget, onSearch: onSearchFor(d), onProgress }) ?? { distance: d, laps: null, lap: null, rating: null, why: junction === undefined ? `node ${lotNode} reaches no junction a loop can use` : `node ${junction} is not a loop junction the lot's node ${lotNode} reaches`, truncated: false }) :
		preferLot ? planPreferringLot(net, d, lots, { cache, budget, leadInM, onSearch: onSearchFor(d), onProgress }) :
		planDistance(net, d, { cache, budget, leadInM, onSearch: onSearchFor(d), onProgress }),
	);
	if (opts.json) {
		const out = picks.map((p) => (p.lap ? { ...p, ...lapWays(net, p.lap), startParking: sawLots ? startParking(net, p, lots) : null } : p));
		console.log(JSON.stringify({ name, checks: net.checks, warnings: net.warnings, lots: sawLots ? lots : null, picks: out }, null, 1));
	} else {
		console.log(formatReport(name ?? 'Scouted area', net, picks, leadInM, sawLots ? lots : null));
	}
}

main().catch((err) => {
	console.error(err instanceof Error ? err.message : err);
	process.exit(1);
});
