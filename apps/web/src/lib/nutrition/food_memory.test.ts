// A zone with DST, set before any Date is built: CI runs in UTC, where a
// window of fixed 24-hour days passes every case below.
process.env.TZ = 'America/New_York';

import assert from 'node:assert/strict';
import { test } from 'node:test';

import { caloriesByDay, recentFoods, usualFoods, type FoodMemoryRow } from './food_memory';
import type { MealSlot } from './nutrition_totals';

interface Row extends FoodMemoryRow {
	product_ref: string | null;
}

const now = new Date(2026, 10, 20, 12);

function food(
	id: string,
	item_name: string,
	at: Date,
	meal_slot: MealSlot | null = 'breakfast',
	calories: number | null = 100,
	product_ref: string | null = null,
): Row {
	return { id, item_name, started_at: at.toISOString(), meal_slot, calories, product_ref };
}

const day = (d: number, h = 8, mi = 0) => new Date(2026, 10, d, h, mi);
const ids = (rows: Row[]) => rows.map((r) => r.id);

test('usualFoods ranks by count, then by most recent, and needs two logs', () => {
	const rows = [
		food('a1', 'Oats', day(10)),
		food('a2', 'Oats', day(11)),
		food('a3', 'Oats', day(12)),
		food('b1', 'Toast', day(13)),
		food('b2', 'Toast', day(14)),
		food('c1', 'Eggs', day(15)),
		food('c2', 'Eggs', day(16)),
		food('d1', 'Waffles', day(19)),
	];
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', now)), ['a3', 'c2']);
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', now, { limit: 9 })), ['a3', 'c2', 'b2']);
});

test('usualFoods counts only its own meal and returns the latest entry there', () => {
	const rows = [
		food('b1', 'Banana', day(10), 'breakfast', 90),
		food('b2', 'Banana', day(11), 'breakfast', 120),
		food('l1', 'Banana', day(18), 'lunch', 200),
	];
	const usual = usualFoods(rows, 'breakfast', now);
	assert.deepEqual(ids(usual), ['b2']);
	assert.equal(usual[0].calories, 120);
	assert.deepEqual(usualFoods(rows, 'lunch', now), []);
});

test('usualFoods reads an entry with no meal as a snack', () => {
	const rows = [food('n', 'Nuts', day(10), null), food('s', 'Nuts', day(11), 'snack')];
	assert.deepEqual(ids(usualFoods(rows, 'snack', now)), ['s']);
	assert.deepEqual(usualFoods(rows, 'breakfast', now), []);
});

test('usualFoods keeps to whole local days ending today, across a clock change', () => {
	const at = new Date(2026, 10, 3, 12);
	const twice = (id: string, when: Date) => [
		food(`${id}1`, id, when),
		food(`${id}2`, id, when),
	];
	const rows = [
		...twice('first-day', new Date(2026, 9, 7, 0, 30)),
		...twice('day-before', new Date(2026, 9, 6, 23, 30)),
		...twice('tonight', new Date(2026, 10, 3, 23, 30)),
		...twice('tomorrow', new Date(2026, 10, 4, 0, 0)),
	];
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', at, { limit: 9 })), [
		'tonight1',
		'first-day1',
	]);
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', at, { limit: 9, windowDays: 1 })), [
		'tonight1',
	]);
	assert.deepEqual(usualFoods(rows, 'breakfast', at, { windowDays: 0 }), []);
});

test('names match across case, accents and any spacing, and the latest one wins', () => {
	const rows = [
		food('1', ' Café  Latte ', day(10)),
		food('2', 'cafe\u00a0latte', day(12)),
		food('3', 'CAFÉ\tLATTE', day(11)),
		food('4', 'Cafe Latte large', day(9)),
	];
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', now)), ['2']);
	assert.deepEqual(ids(recentFoods(rows)), ['2', '4']);
});

test('the product reference neither splits nor joins foods, and comes with the winner', () => {
	const rows = [
		food('1', 'Yogurt', day(10), 'breakfast', 100, 'off:1'),
		food('2', 'Yogurt', day(11), 'breakfast', 100, 'off:2'),
		food('3', 'Skyr', day(9), 'breakfast', 100, 'off:2'),
	];
	const recent = recentFoods(rows);
	assert.deepEqual(ids(recent), ['2', '3']);
	assert.equal(recent[0].product_ref, 'off:2');
	assert.deepEqual(ids(usualFoods(rows, 'breakfast', now)), ['2']);
});

test('recentFoods puts foods eaten at the meal first, each group newest first', () => {
	const rows = [
		food('soup', 'Soup', day(19), 'lunch'),
		food('oats', 'Oats', day(12), 'breakfast'),
		food('egg-b', 'Eggs', day(10), 'breakfast'),
		food('egg-d', 'Eggs', day(18), 'dinner'),
		food('nuts', 'Nuts', day(17), null),
	];
	assert.deepEqual(ids(recentFoods(rows, { slot: 'breakfast' })), [
		'egg-d',
		'oats',
		'soup',
		'nuts',
	]);
	assert.deepEqual(ids(recentFoods(rows, { slot: 'snack' }))[0], 'nuts');
	assert.deepEqual(ids(recentFoods(rows)), ['soup', 'egg-d', 'nuts', 'oats']);
});

test('limits hold, and a limit of zero or less gives nothing', () => {
	const rows = Array.from({ length: 15 }, (_, i) => food(`f${i}`, `Food ${i}`, day(1 + i)));
	assert.equal(recentFoods(rows).length, 12);
	assert.deepEqual(ids(recentFoods(rows, { limit: 2 })), ['f14', 'f13']);
	assert.deepEqual(recentFoods(rows, { limit: 0 }), []);
	assert.deepEqual(recentFoods(rows, { limit: -1 }), []);
	assert.deepEqual(usualFoods([...rows, ...rows], 'breakfast', now, { limit: -1 }), []);
});

test('blank names and unreadable times are skipped', () => {
	const rows = [
		food('1', '', day(10)),
		food('2', ' \t ', day(11)),
		{ ...food('3', 'Oats', day(12)), started_at: '' },
		food('4', 'Eggs', day(13)),
	];
	assert.deepEqual(ids(recentFoods(rows)), ['4']);
	assert.deepEqual(usualFoods([...rows.slice(0, 3), ...rows.slice(0, 3)], 'breakfast', now), []);
	assert.equal(caloriesByDay([rows[2]]).size, 0);
});

test('equal times give the same answer whatever order the entries come in', () => {
	const rows = [
		food('b', 'Rice', day(10), 'dinner', 200),
		food('a', 'Rice', day(10), 'dinner', 100),
		food('d', 'Beans', day(10), 'dinner'),
		food('c', 'Beans', day(10), 'dinner'),
	];
	for (const order of [rows, [...rows].reverse()]) {
		assert.deepEqual(ids(recentFoods(order)), ['a', 'c']);
		assert.deepEqual(ids(usualFoods(order, 'dinner', now)), ['a', 'c']);
	}
});

test('caloriesByDay sums by local day, then rounds', () => {
	const rows = [
		food('1', 'A', day(10, 0, 0), 'snack', 100.4),
		food('2', 'B', day(10, 23, 59), 'snack', 100.4),
		food('3', 'C', day(11, 0, 0), 'snack', 50),
		food('4', 'D', day(12), 'snack', null),
	];
	assert.deepEqual(
		[...caloriesByDay(rows)],
		[
			['2026-11-10', 201],
			['2026-11-11', 50],
			['2026-11-12', 0],
		],
	);
	assert.equal(caloriesByDay([]).size, 0);
});

test('caloriesByDay keeps both clock-change days whole', () => {
	const rows = [
		food('1', 'A', new Date(2026, 2, 8, 0, 30), 'snack', 1),
		food('2', 'B', new Date(2026, 2, 8, 23, 30), 'snack', 2),
		food('3', 'C', new Date(2026, 10, 1, 0, 30), 'snack', 4),
		food('4', 'D', new Date(2026, 10, 1, 23, 30), 'snack', 8),
	];
	assert.deepEqual(
		[...caloriesByDay(rows)],
		[
			['2026-03-08', 3],
			['2026-11-01', 12],
		],
	);
});
