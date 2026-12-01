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
//   node scripts/parks/scout.mjs --save /tmp/x.json scripts/parks/catalogue/us-va/deep-run
//   node scripts/parks/scout.mjs --from /tmp/x.json --name "Deep Run Park"
// Options: --exclude-ways 1,2,3 (ways known closed, e.g. a trail the owner
// has shut), --distances 5k,10k, --json (machine-readable picks).

import fs from 'node:fs';
import path from 'node:path';

import { fetchOverpass } from './lib/overpass.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { buildNetwork, overpassQuery, parseOverpass } from './lib/scout_network.mjs';
import { SCOUT_DISTANCES, formatReport, lapWays, planDistance } from './lib/scout_routes.mjs';

const USER_AGENT = 'threkir-park-courses/1.0 (+https://github.com/jaredhoward-dev/threkir)';

/** @param {string[]} argv */
function parseArgs(argv) {
	/** @type {Record<string, string | boolean>} */
	const opts = {};
	/** @type {string[]} */
	const rest = [];
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		if (a === '--json') opts.json = true;
		else if (a.startsWith('--')) {
			const v = argv[++i];
			if (v === undefined) throw new Error(`${a} needs a value`);
			opts[a.slice(2)] = v;
		} else rest.push(a);
	}
	return { opts, rest };
}

async function main() {
	const { opts, rest } = parseArgs(process.argv.slice(2));
	let name = typeof opts.name === 'string' ? opts.name : null;
	/** @type {string | undefined} */
	let boundary = typeof opts.boundary === 'string' ? opts.boundary : undefined;
	if (rest[0]) {
		const text = readIfExists(path.join(rest[0], 'park.json'));
		if (text === null) throw new Error(`${rest[0]} has no park.json`);
		const park = JSON.parse(text).park;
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
		if (typeof opts.save === 'string') fs.writeFileSync(opts.save, JSON.stringify(body));
	}
	const { ways, nodes } = parseOverpass(body);
	const excludeWayIds = typeof opts['exclude-ways'] === 'string' ? opts['exclude-ways'].split(',').map(Number) : [];
	const net = buildNetwork({ ways, nodes, excludeWayIds });
	const distances = typeof opts.distances === 'string' ? opts.distances.split(',') : SCOUT_DISTANCES;
	const cache = new Map();
	const picks = distances.map((d) => planDistance(net, d, { cache }));
	if (opts.json) {
		const out = picks.map((p) => (p.lap ? { ...p, ...lapWays(net, p.lap) } : p));
		console.log(JSON.stringify({ name, checks: net.checks, warnings: net.warnings, picks: out }, null, 1));
	} else {
		console.log(formatReport(name ?? 'Scouted area', net, picks));
	}
}

main().catch((err) => {
	console.error(err instanceof Error ? err.message : err);
	process.exit(1);
});
