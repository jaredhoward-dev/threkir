import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { ELEVATION_CACHE_FILE, ELEVATION_CACHE_MAX_AGE_MS, fillElevations, openElevationCache } from './elevation_cache.mjs';

function tmpDir() {
	return fs.mkdtempSync(path.join(os.tmpdir(), 'elevation-cache-'));
}

/** @param {number} n */
function nodes(n) {
	return Array.from({ length: n }, (_, i) => /** @type {{ lat: number, lon: number, ele?: number }} */ ({ lat: 37 + i / 1000, lon: -77 }));
}

/** @param {number} lat */
const eleFor = (lat) => Math.round((lat - 37) * 1e6) / 10;

test('a run that fails part way keeps what it fetched, and a re-run fetches only the rest', async () => {
	const dir = tmpDir();
	const first = nodes(10);
	let calls = 0;
	await assert.rejects(
		fillElevations(first, {
			cache: openElevationCache(dir),
			concurrency: 1,
			fetchElevation: async (lat) => {
				if (++calls === 7) throw new Error('GET epqs -> gave up after 8 attempts; last: HTTP 500');
				return eleFor(lat);
			},
		}),
		/HTTP 500/,
	);
	assert.equal(openElevationCache(dir).size, 6);

	const second = nodes(10);
	/** @type {number[]} */
	const fetchedLats = [];
	const cache = openElevationCache(dir);
	const result = await fillElevations(second, {
		cache,
		concurrency: 4,
		fetchElevation: async (lat) => {
			fetchedLats.push(lat);
			return eleFor(lat);
		},
	});
	assert.deepEqual(result, { fetched: 4, resumed: 6 });
	assert.deepEqual(fetchedLats.sort(), second.slice(6).map((n) => n.lat));
	assert.deepEqual(
		second.map((n) => n.ele),
		second.map((n) => eleFor(n.lat)),
		'resumed and fetched elevations are the same values a clean run gets',
	);
	cache.remove();
	assert.equal(fs.existsSync(path.join(dir, ELEVATION_CACHE_FILE)), false);
});

test('after a failure no new point is started; points already in flight are saved', async () => {
	const dir = tmpDir();
	/** @type {Array<() => void>} */
	const release = [];
	let started = 0;
	const run = fillElevations(nodes(10), {
		cache: openElevationCache(dir),
		concurrency: 3,
		fetchElevation: (lat) => {
			started++;
			if (started === 1) return Promise.reject(new Error('boom'));
			return new Promise((resolve) => release.push(() => resolve(eleFor(lat))));
		},
	});
	await new Promise((r) => setImmediate(r));
	for (const r of release) r();
	await assert.rejects(run, /boom/);
	assert.equal(started, 3);
	assert.equal(openElevationCache(dir).size, 2);
});

test('a node that moved is fetched again: entries are keyed on the point', async () => {
	const dir = tmpDir();
	openElevationCache(dir).add(37, -77, 100);
	const moved = [{ lat: 37.00001, lon: -77 }];
	const result = await fillElevations(moved, { cache: openElevationCache(dir), concurrency: 1, fetchElevation: async () => 101 });
	assert.deepEqual(result, { fetched: 1, resumed: 0 });
});

test('a torn last line is skipped, and the next entry still lands on a line of its own', () => {
	const dir = tmpDir();
	const file = path.join(dir, ELEVATION_CACHE_FILE);
	fs.writeFileSync(file, '{"lat":37,"lon":-77,"ele":100}\n{"lat":37.1,"lo');
	const cache = openElevationCache(dir);
	assert.equal(cache.size, 1);
	cache.add(37.2, -77, 120);
	const reopened = openElevationCache(dir);
	assert.equal(reopened.size, 2);
	assert.equal(reopened.get(37.2, -77), 120);
});

test('a cache older than the age limit is an abandoned run and is discarded', () => {
	const dir = tmpDir();
	openElevationCache(dir).add(37, -77, 100);
	const cache = openElevationCache(dir, { now: Date.now() + ELEVATION_CACHE_MAX_AGE_MS + 60_000 });
	assert.equal(cache.size, 0);
	assert.equal(fs.existsSync(path.join(dir, ELEVATION_CACHE_FILE)), false);
});
