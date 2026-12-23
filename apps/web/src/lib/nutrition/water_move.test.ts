import { test } from 'node:test';
import assert from 'node:assert/strict';
import { deviceWaterFor, forgetDeviceWater, moveDeviceWater } from './water_move.ts';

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

function fakeStore(init: Record<string, string>) {
	const data = new Map(Object.entries(init));
	return {
		data,
		get length() {
			return data.size;
		},
		key: (i: number) => [...data.keys()][i] ?? null,
		getItem: (k: string) => data.get(k) ?? null,
		removeItem: (k: string) => void data.delete(k),
	};
}

test('counts an older tab writes after the first move are moved too', async () => {
	const store = fakeStore({ 'water_ml_u1_2026-12-20': '500', water_moved_u1: '1', theme: 'dark' });
	const sent: Record<string, number>[] = [];
	const importDays = async (days: Record<string, number>) => sent.push(days);
	await moveDeviceWater(store, 'u1', importDays);
	store.data.set('water_ml_u1_2026-12-21', '250');
	await moveDeviceWater(store, 'u1', importDays);
	await moveDeviceWater(store, 'u1', importDays);
	assert.deepEqual(sent, [{ '2026-12-20': 500 }, { '2026-12-21': 250 }]);
	assert.deepEqual([...store.data.keys()], ['water_moved_u1', 'theme']);
});

test('a failed import keeps every count for the next visit', async () => {
	const store = fakeStore({ 'water_ml_u1_2026-12-20': '500' });
	await assert.rejects(moveDeviceWater(store, 'u1', () => Promise.reject(new Error('offline'))), /offline/);
	assert.equal(store.getItem('water_ml_u1_2026-12-20'), '500');
});

test('a count rewritten while the import was out is kept', async () => {
	const store = fakeStore({ 'water_ml_u1_2026-12-20': '500', 'water_ml_u1_2026-12-21': '250' });
	await moveDeviceWater(store, 'u1', async () => store.data.set('water_ml_u1_2026-12-21', '500'));
	assert.deepEqual([...store.data], [['water_ml_u1_2026-12-21', '500']]);
});

test("a deleted account's water leaves this browser, another account's stays", () => {
	const store = fakeStore({
		'water_ml_u1_2026-12-20': '500',
		water_queue_u1: '[]',
		'water_ml_u2_2026-12-20': '250',
		water_queue_u2: '[]',
		theme: 'dark',
	});
	forgetDeviceWater(store, 'u1');
	assert.deepEqual([...store.data.keys()], ['water_ml_u2_2026-12-20', 'water_queue_u2', 'theme']);
});
