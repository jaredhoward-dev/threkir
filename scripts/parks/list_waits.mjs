#!/usr/bin/env node
// Every course that is waiting, as JSON on stdout: built and held out by the
// go-live gate, or scouted and never built (issue #1648). Reads each park's
// `manifest.json` and `waits.json`, and `unbuilt_parks.json` for scouted parks
// with no folder yet; the rules are in lib/course_waits.mjs. Exits 1,
// printing why, when a record and its manifest disagree or `unbuilt_parks.json`
// cannot be read. Connects to nothing.
//
// Run: node scripts/parks/list_waits.mjs [--region us-va] [--park <slug>]

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { UNBUILT_PARKS_FILE, WAITS_FILE, listParkWaits, listUnbuiltParkWaits, parseWaits, reconcileParkWaits } from './lib/course_waits.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const CATALOGUE = path.join(HERE, 'catalogue');
export const UNBUILT_PARKS = path.join(HERE, UNBUILT_PARKS_FILE);

/** @param {string} dir */
function subdirs(dir) {
	return fs
		.readdirSync(dir, { withFileTypes: true })
		.filter((e) => e.isDirectory())
		.map((e) => e.name)
		.sort();
}

/**
 * @param {string} root the catalogue folder
 * @param {string} unbuiltParksFile
 * @param {{ region?: string | null, park?: string | null }} [only]
 * @returns {{ waits: import('./lib/course_waits.mjs').ListedWait[], problems: string[], parks: { region: string, park: string }[] }} `parks` is every park with a manifest
 */
export function readCatalogueWaits(root, unbuiltParksFile, { region: onlyRegion = null, park: onlyPark = null } = {}) {
	/** @type {import('./lib/course_waits.mjs').ListedWait[]} */
	const waits = [];
	/** @type {string[]} */
	const problems = [];
	/** @type {{ region: string, park: string }[]} */
	const parks = [];
	for (const region of subdirs(root)) {
		if (onlyRegion !== null && region !== onlyRegion) continue;
		for (const park of subdirs(path.join(root, region))) {
			if (onlyPark !== null && park !== onlyPark) continue;
			const where = `${region}/${park}`;
			const manifestText = readIfExists(path.join(root, region, park, 'manifest.json'));
			if (manifestText === null) continue;
			parks.push({ region, park });
			const waitsText = readIfExists(path.join(root, region, park, WAITS_FILE));
			const manifest = JSON.parse(manifestText);
			const parkWaits = waitsText === null ? [] : parseWaits(waitsText, `${where}/${WAITS_FILE}`, 'park');
			const parkProblems = reconcileParkWaits(parkWaits, manifest, where);
			problems.push(...parkProblems);
			if (parkProblems.length === 0) waits.push(...listParkWaits(region, park, parkWaits, manifest));
		}
	}
	/** @param {{ region: string, park: string }} w */
	const wanted = (w) => (onlyRegion === null || w.region === onlyRegion) && (onlyPark === null || w.park === onlyPark);
	/** @type {import('./lib/course_waits.mjs').CourseWait[]} */
	let unbuilt = [];
	try {
		const unbuiltText = readIfExists(unbuiltParksFile);
		if (unbuiltText !== null) unbuilt = parseWaits(unbuiltText, UNBUILT_PARKS_FILE, 'unbuilt_park');
	} catch (err) {
		const why = err instanceof Error ? err.message : String(err);
		problems.push(why.startsWith(UNBUILT_PARKS_FILE) ? why : `${UNBUILT_PARKS_FILE} cannot be read: ${why}`);
	}
	for (const wait of unbuilt) {
		const park = /** @type {import('./lib/course_waits.mjs').UnbuiltPark} */ (wait.park);
		if (wanted({ region: park.region, park: park.slug }) && fs.existsSync(path.join(root, park.region, park.slug))) {
			problems.push(`${UNBUILT_PARKS_FILE}: wait ${wait.id} is for ${park.region}/${park.slug}, which now has a catalogue folder: move it to that folder's ${WAITS_FILE}`);
		}
	}
	waits.push(...listUnbuiltParkWaits(unbuilt).filter(wanted));
	return { waits, problems, parks };
}

/** @param {string[]} argv */
function main(argv) {
	/** @type {{ region: string | null, park: string | null }} */
	const opts = { region: null, park: null };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const value = argv[i + 1];
		if ((a === '--region' || a === '--park') && value !== undefined && !value.startsWith('--')) {
			opts[a === '--region' ? 'region' : 'park'] = value;
			i++;
			continue;
		}
		console.error('usage: node scripts/parks/list_waits.mjs [--region <region>] [--park <slug>]');
		process.exit(2);
	}
	const { waits, problems } = readCatalogueWaits(CATALOGUE, UNBUILT_PARKS, opts);
	if (problems.length > 0) {
		for (const problem of problems) console.error(problem);
		process.exit(1);
	}
	console.log(JSON.stringify({ waits }, null, 2));
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
