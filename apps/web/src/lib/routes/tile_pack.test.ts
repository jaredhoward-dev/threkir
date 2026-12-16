import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	MAX_TILES_PER_PACK,
	PACK_MAX_ZOOM,
	PACK_MIN_ZOOM,
	tilesForRoute,
	type TileCoord,
	type TilePoint,
} from './tile_pack';

/**
 * Twin of `apps/mobile_android/test/tile_pack_test.dart` — keep the cases in
 * lockstep. Pure slippy-map math, so both platforms must choose identical
 * tiles.
 */

/// A wavy loop of about `km` around a made-up centre.
function loop(km: number): TilePoint[] {
	const radius = km / (2 * Math.PI) / 1.07;
	return Array.from({ length: 721 }, (_, i) => {
		const a = (i / 720) * 2 * Math.PI;
		const r = radius * (1 + 0.15 * Math.sin(5 * a));
		return {
			lat: 40 + (r * Math.sin(a)) / 111.2,
			lng: -100 + (r * Math.cos(a)) / (111.2 * Math.cos((40 * Math.PI) / 180)),
		};
	});
}

const diagonal: TilePoint[] = [
	{ lat: 40, lng: -100 },
	{ lat: 40.2, lng: -99.75 },
];

const keys = (tiles: TileCoord[]) => new Set(tiles.map((t) => `${t.z}/${t.x}/${t.y}`));

function tileAt(p: TilePoint, z: number): string {
	const n = 2 ** z;
	const rad = (p.lat * Math.PI) / 180;
	const x = Math.floor(((p.lng + 180) / 360) * n);
	const y = Math.floor(((1 - Math.log(Math.tan(rad) + 1 / Math.cos(rad)) / Math.PI) / 2) * n);
	return `${z}/${x}/${y}`;
}

test('every point of the line is covered at every zoom, with no tile twice', () => {
	const line = loop(10);
	const tiles = tilesForRoute(line);
	const have = keys(tiles);
	assert.equal(have.size, tiles.length);
	for (let z = PACK_MIN_ZOOM; z <= PACK_MAX_ZOOM; z++) {
		for (const p of line) assert.ok(have.has(tileAt(p, z)), `${p.lat},${p.lng} at ${z}`);
	}
});

test('a stretch between two far-apart points is covered too', () => {
	const have = keys(tilesForRoute(diagonal));
	assert.ok(have.has(tileAt({ lat: 40.1, lng: -99.875 }, PACK_MAX_ZOOM)));
});

test('the tiles follow the line, not the box around it', () => {
	const have = keys(tilesForRoute(diagonal));
	assert.ok(!have.has(tileAt({ lat: 40.2, lng: -100 }, PACK_MAX_ZOOM)));
	assert.ok(!have.has(tileAt({ lat: 40, lng: -99.75 }, PACK_MAX_ZOOM)));
});

test('ground 100 m off the line is covered at street zoom', () => {
	const have = keys(tilesForRoute([{ lat: 40, lng: -100 }, { lat: 40, lng: -99.9 }]));
	for (let i = 0; i <= 100; i++) {
		const lng = -100 + i * 0.001;
		assert.ok(have.has(tileAt({ lat: 40 + 100 / 111_200, lng }, PACK_MAX_ZOOM)));
		assert.ok(have.has(tileAt({ lat: 40 - 100 / 111_200, lng }, PACK_MAX_ZOOM)));
	}
});

test('tiles come shallowest zoom first', () => {
	const zooms = tilesForRoute(loop(10)).map((t) => t.z);
	assert.deepEqual(zooms, [...zooms].sort((a, b) => a - b));
	assert.equal(zooms[0], PACK_MIN_ZOOM);
});

test('a route too long for the lowest zoom goes down to one that shows it all', () => {
	const tiles = tilesForRoute(loop(160));
	assert.equal(tiles[0].z, 9);
	assert.ok(tiles.filter((t) => t.z === 9).length <= 4);
});

test('tile counts for a 5 km, a marathon and a 100-mile route', () => {
	assert.deepEqual(
		[5, 42.2, 161].map((km) => tilesForRoute(loop(km)).length),
		[46, 408, 1550],
	);
	assert.ok(tilesForRoute(loop(161)).length < MAX_TILES_PER_PACK);
});

test('a pack over the cap is refused, and one exactly at it is not', () => {
	const line = loop(10);
	const count = tilesForRoute(line).length;
	assert.equal(tilesForRoute(line, count).length, count);
	assert.throws(() => tilesForRoute(line, count - 1), /cap/);
	assert.throws(() => tilesForRoute([{ lat: 0, lng: 0 }, { lat: 60, lng: 60 }]), /cap/);
});

test('one point is covered at each zoom, and no line is no tiles', () => {
	const have = keys(tilesForRoute([{ lat: 47.37, lng: 8.54 }]));
	for (let z = PACK_MIN_ZOOM; z <= PACK_MAX_ZOOM; z++) {
		assert.ok(have.has(tileAt({ lat: 47.37, lng: 8.54 }, z)));
	}
	assert.deepEqual(tilesForRoute([]), []);
});

test('a line over the antimeridian takes the short way', () => {
	const tiles = tilesForRoute([{ lat: -17, lng: 179.99 }, { lat: -17, lng: -179.99 }]);
	assert.ok(tiles.length < 60, `${tiles.length}`);
	const xs = new Set(tiles.filter((t) => t.z === 16).map((t) => t.x));
	assert.ok(xs.has(0) && xs.has(65535));
});

test('a point that is not finite is refused, not silently skipped', () => {
	for (const bad of [NaN, Infinity, -Infinity]) {
		assert.throws(() => tilesForRoute([{ lat: bad, lng: 8.53 }]), /not finite/);
		assert.throws(() => tilesForRoute([{ lat: 47.36, lng: bad }]), /not finite/);
	}
});
