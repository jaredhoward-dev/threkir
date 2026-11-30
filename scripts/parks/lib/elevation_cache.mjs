// Resumable elevation progress for `fetch_snapshot.mjs`.
//
// A park's EPQS fetch can run for most of an hour, and the snapshot is only
// written once everything (ways, elevations, road crossings) is in hand, so a
// failure late in the run used to throw every elevation away. Each elevation
// is appended to a JSON-lines file beside the snapshot the moment it arrives;
// a re-run reads it back and fetches only what is missing, and the file is
// removed once `snapshot.json` is written. Entries are keyed on the point,
// not the node id, so a node that moved between runs is fetched again.

import fs from 'node:fs';
import path from 'node:path';

import { readIfExists } from './read_if_exists.mjs';

export const ELEVATION_CACHE_FILE = 'snapshot.elevations.partial.jsonl';
/** A cache left behind longer than this is an abandoned run, not a resume. */
export const ELEVATION_CACHE_MAX_AGE_MS = 7 * 24 * 3600 * 1000;

/** @param {number} lat @param {number} lon */
function pointKey(lat, lon) {
	return `${lat},${lon}`;
}

/**
 * The cache file in `dir`, with what earlier runs saved already loaded.
 *
 * @param {string} dir the park's catalogue folder
 * @param {{ now?: number }} [opts]
 */
export function openElevationCache(dir, { now = Date.now() } = {}) {
	const file = path.join(dir, ELEVATION_CACHE_FILE);
	/** @type {Map<string, number>} */
	const saved = new Map();
	let text = readIfExists(file) ?? '';
	if (text !== '' && now - fs.statSync(file).mtimeMs > ELEVATION_CACHE_MAX_AGE_MS) {
		fs.rmSync(file, { force: true });
		text = '';
	}
	// Close a torn last line, so the next append starts a line of its own.
	if (text !== '' && !text.endsWith('\n')) fs.appendFileSync(file, '\n');
	for (const line of text.split('\n')) {
		if (line.trim() === '') continue;
		// A run killed mid-write leaves a torn line; that point is fetched again.
		try {
			const { lat, lon, ele } = JSON.parse(line);
			if (Number.isFinite(lat) && Number.isFinite(lon) && Number.isFinite(ele)) saved.set(pointKey(lat, lon), ele);
		} catch {
			// skipped: see above
		}
	}
	return {
		file,
		get size() {
			return saved.size;
		},
		/** @param {number} lat @param {number} lon */
		get(lat, lon) {
			return saved.get(pointKey(lat, lon));
		},
		/** @param {number} lat @param {number} lon @param {number} ele */
		add(lat, lon, ele) {
			saved.set(pointKey(lat, lon), ele);
			fs.appendFileSync(file, `${JSON.stringify({ lat, lon, ele })}\n`);
		},
		remove() {
			fs.rmSync(file, { force: true });
		},
	};
}

/** @typedef {ReturnType<typeof openElevationCache>} ElevationCache */

/**
 * Give every node in `missing` its `ele`: from the cache where an earlier run
 * saved it, otherwise from `fetchElevation`, `concurrency` at a time, saving
 * each to the cache as it lands. On the first failure no worker starts
 * another point; the ones in flight finish and are saved, then the failure
 * is thrown.
 *
 * @param {Array<{ lat: number, lon: number, ele?: number }>} missing
 * @param {{ cache: ElevationCache, fetchElevation: (lat: number, lon: number) => Promise<number>, concurrency: number }} opts
 * @returns {Promise<{ fetched: number, resumed: number }>}
 */
export async function fillElevations(missing, { cache, fetchElevation, concurrency }) {
	let resumed = 0;
	const queue = [];
	for (const node of missing) {
		const ele = cache.get(node.lat, node.lon);
		if (ele === undefined) {
			queue.push(node);
		} else {
			node.ele = ele;
			resumed++;
		}
	}
	let fetched = 0;
	/** @type {unknown[]} */
	const failures = [];
	await Promise.all(
		Array.from({ length: concurrency }, async () => {
			while (failures.length === 0) {
				const node = queue.shift();
				if (!node) return;
				try {
					const ele = await fetchElevation(node.lat, node.lon);
					cache.add(node.lat, node.lon, ele);
					node.ele = ele;
					fetched++;
				} catch (err) {
					failures.push(err);
				}
			}
		}),
	);
	if (failures.length > 0) throw failures[0];
	return { fetched, resumed };
}
