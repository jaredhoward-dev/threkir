import { test } from 'node:test';
import assert from 'node:assert/strict';
import { deviceWaterFor, readWaterSeen, rememberWater, waterMovedKey, waterSeenKey } from './water_move.ts';

test("deviceWaterFor reads only this account's counts and pads their days", () => {
	const got = deviceWaterFor('u1', [
		['water_ml_u1_2026-1-5', '750'],
		['water_ml_u1_2026-12-21', '2000'],
		['water_ml_u2_2026-1-5', '500'],
		['water_ml_anon_2026-1-5', '250'],
		['theme', 'dark'],
	]);
	assert.deepEqual(got.days, { '2026-01-05': 750, '2026-12-21': 2000 });
	assert.deepEqual(got.keys, ['water_ml_u1_2026-1-5', 'water_ml_u1_2026-12-21']);
});

test('deviceWaterFor drops zero, unreadable and impossible days but still clears their keys', () => {
	const got = deviceWaterFor('u1', [
		['water_ml_u1_2026-1-6', '0'],
		['water_ml_u1_2026-1-7', 'NaN'],
		['water_ml_u1_2026-2-30', '500'],
		['water_ml_u1_2026-1-8', null],
		['water_ml_u1_2026-1-9', '99999'],
	]);
	assert.deepEqual(got.days, { '2026-01-09': 20000 });
	assert.equal(got.keys.length, 5);
});

test('waterMovedKey is per account', () => {
	assert.notEqual(waterMovedKey('u1'), waterMovedKey('u2'));
});

test('remembered counts read back, drop junk and keep only the newest days', () => {
	assert.deepEqual(readWaterSeen(null), {});
	assert.deepEqual(readWaterSeen('not json'), {});
	assert.deepEqual(readWaterSeen('[1]'), {});
	assert.deepEqual(readWaterSeen('{"2026-12-20":750,"2026-12-21":"x","2026-12-19":-1}'), { '2026-12-20': 750 });
	let seen = rememberWater({}, '2026-12-20', 500, 2);
	seen = rememberWater(seen, '2026-12-21', 250, 2);
	seen = rememberWater(seen, '2026-12-19', 1000, 2);
	assert.deepEqual(seen, { '2026-12-21': 250, '2026-12-20': 500 });
	assert.notEqual(waterSeenKey('u1'), waterSeenKey('u2'));
});
