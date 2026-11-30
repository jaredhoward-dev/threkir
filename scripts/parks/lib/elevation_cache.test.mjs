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

/**
 * A batch fetcher from a per-point one, recording each batch's size.
 *
 * @param {(lat: number) => Promise<number>} perPoint
 * @param {number[]} [sizes]
 */
function batched(perPoint, sizes = []) {
	return async (/** @type {Array<{ lat: number, lon: number }>} */ points) => {
		sizes.push(points.length);
		/** @type {number[]} */
		const out = [];
		for (const p of points) out.push(await perPoint(p.lat));
		return out;
	};
}

test('points are fetched in batches of batchSize, the last one short', async () => {
	/** @type {number[]} */
	const sizes = [];
	const all = nodes(12);
	const result = await fillElevations(all, { cache: openElevationCache(tmpDir()), batchSize: 5, concurrency: 2, fetchElevations: batched(async (lat) => eleFor(lat), sizes) });
	assert.deepEqual(result, { fetched: 12, resumed: 0 });
	assert.deepEqual(sizes, [5, 5, 2]);
	assert.deepEqual(all.map((n) => n.ele), all.map((n) => eleFor(n.lat)));
});

test('a run that fails part way keeps the batches it fetched, and a re-run fetches only the rest', async () => {
	const dir = tmpDir();
	const first = nodes(10);
	let calls = 0;
	await assert.rejects(
		fillElevations(first, {
			cache: openElevationCache(dir),
			batchSize: 3,
			concurrency: 1,
			fetchElevations: async (points) => {
				if (++calls === 3) throw new Error('POST getSamples -> gave up after 8 attempts; last: HTTP 500');
				return points.map((p) => eleFor(p.lat));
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
		batchSize: 3,
		concurrency: 4,
		fetchElevations: async (points) => {
			fetchedLats.push(...points.map((p) => p.lat));
			return points.map((p) => eleFor(p.lat));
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

test('after a failure no new batch is started; batches already in flight are saved', async () => {
	const dir = tmpDir();
	/** @type {Array<() => void>} */
	const release = [];
	let started = 0;
	const run = fillElevations(nodes(10), {
		cache: openElevationCache(dir),
		batchSize: 2,
		concurrency: 3,
		fetchElevations: (points) => {
			started++;
			if (started === 1) return Promise.reject(new Error('boom'));
			return new Promise((resolve) => release.push(() => resolve(points.map((p) => eleFor(p.lat)))));
		},
	});
	await new Promise((r) => setImmediate(r));
	for (const r of release) r();
	await assert.rejects(run, /boom/);
	assert.equal(started, 3);
	assert.equal(openElevationCache(dir).size, 4);
});

test('a batch answered with the wrong number of elevations fails, and saves nothing', async () => {
	const dir = tmpDir();
	await assert.rejects(
		fillElevations(nodes(3), { cache: openElevationCache(dir), batchSize: 3, concurrency: 1, fetchElevations: async () => [1, 2] }),
		/asked for 3 elevations, got 2/,
	);
	assert.equal(openElevationCache(dir).size, 0);
});

test('a node that moved is fetched again: entries are keyed on the point', async () => {
	const dir = tmpDir();
	openElevationCache(dir).add(37, -77, 100);
	const moved = [{ lat: 37.00001, lon: -77 }];
	const result = await fillElevations(moved, { cache: openElevationCache(dir), batchSize: 500, concurrency: 1, fetchElevations: batched(async () => 101) });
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
