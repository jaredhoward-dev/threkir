import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { trailNamesRefusal, walkedTrailNames } from './trail_names.mjs';

const CATALOGUE = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'catalogue');

/**
 * @param {number} id
 * @param {number[]} nodes
 * @param {Record<string, string>} tags
 */
const way = (id, nodes, tags) => ({ id, version: 1, nodes, tags });

test('the names are those of the ways the line walks, each once, sorted', () => {
	const ways = [
		way(1, [1, 2, 3], { name: 'River Trail' }),
		way(2, [3, 4], { name: ' Bluff   Trail ' }),
		way(3, [4, 5], { highway: 'path' }),
		way(4, [5, 6], { name: 'River Trail' }),
		way(5, [3, 9], { name: 'Pruned Spur Trail' }),
	];
	assert.deepEqual(walkedTrailNames([1, 2, 3, 4, 5, 6], ways), ['Bluff Trail', 'River Trail']);
	assert.deepEqual(walkedTrailNames([4, 5], ways), []);
});

test('every committed course carries a loadable trail_names, each an OSM name of its park snapshot', () => {
	let live = 0;
	let named = 0;
	for (const region of fs.readdirSync(CATALOGUE)) {
		for (const park of fs.readdirSync(path.join(CATALOGUE, region))) {
			const dir = path.join(CATALOGUE, region, park);
			const read = (/** @type {string} */ f) => JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8'));
			const manifest = read('manifest.json');
			const known = new Set(
				Object.values(read('snapshot.json').ways).map((/** @type {any} */ w) => (w.tags?.name ?? '').replace(/\s+/g, ' ').trim()),
			);
			const held = new Set((manifest.release.held ?? []).map((/** @type {any} */ h) => h.course));
			for (const c of [...manifest.courses, ...(manifest.race_courses ?? [])]) {
				assert.equal(trailNamesRefusal(c.trail_names), null, `${park}/${c.slug}`);
				for (const n of c.trail_names) assert.ok(known.has(n), `${park}/${c.slug}: ${n}`);
				if (manifest.release.status !== 'live' || held.has(c.slug)) continue;
				live += 1;
				if (c.trail_names.length > 0) named += 1;
			}
		}
	}
	assert.ok(named / live >= 0.95, `${named} of ${live} live courses walk a named trail`);
});
