import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { FoodEntry } from '#lib/core/data.ts';
import { foodEntryPatch, isValidAmount, repeatEntry, scaleNutrients } from './food_entry_edit';

const entry: FoodEntry = {
	id: 'e1',
	user_id: 'u1',
	started_at: '2026-12-22T08:00:00Z',
	item_name: 'Porridge',
	meal_slot: 'breakfast',
	calories: 333,
	protein_g: 12.5,
	carbs_g: 68,
	fat_g: null,
	fiber_g: 7,
	sugar_g: null,
	sodium_mg: 91,
	saturated_fat_g: 0,
	cholesterol_mg: null,
	is_estimate: true,
	is_public: false,
	product_ref: 'off:123',
	external_id: 'claude:abc',
	last_modified_at: '2026-12-22T08:00:00Z',
	created_at: '2026-12-22T08:00:00Z',
};

test('an amount scales calories, macros and nutrients together', () => {
	assert.deepEqual(scaleNutrients(entry, 0.5), {
		calories: 167,
		protein_g: 6.3,
		carbs_g: 34,
		fat_g: null,
		fiber_g: 3.5,
		sugar_g: null,
		sodium_mg: 45.5,
		saturated_fat_g: 0,
		cholesterol_mg: null,
	});
});

test('an amount of 1 leaves stored figures as they are, decimals included', () => {
	assert.equal(scaleNutrients({ ...entry, calories: 100.4 }, 1).calories, 100.4);
});

test('an unchanged edit writes nothing', () => {
	assert.deepEqual(foodEntryPatch(entry, { name: ' Porridge ', slot: 'breakfast', amount: 1 }), {});
});

test('a rename or a move leaves the figures out of the write', () => {
	assert.deepEqual(foodEntryPatch(entry, { name: 'Oats', slot: 'snack', amount: 1 }), {
		item_name: 'Oats',
		meal_slot: 'snack',
	});
});

test('an entry with no meal is a snack already', () => {
	const loose = { ...entry, meal_slot: null };
	assert.deepEqual(foodEntryPatch(loose, { name: 'Porridge', slot: 'snack', amount: 1 }), {});
	assert.deepEqual(foodEntryPatch(loose, { name: 'Porridge', slot: 'lunch', amount: 1 }), {
		meal_slot: 'lunch',
	});
});

test('a new amount writes every nutrient', () => {
	assert.deepEqual(
		foodEntryPatch(entry, { name: 'Porridge', slot: 'breakfast', amount: 2 }),
		scaleNutrients(entry, 2),
	);
});

test('a blank, zero, negative or absurd amount is refused', () => {
	for (const bad of [null, 0, -1, 21, Number.NaN]) assert.equal(isValidAmount(bad), false);
	for (const good of [0.05, 0.5, 1, 20]) assert.equal(isValidAmount(good), true);
});

test('eating it again keeps the product and the estimate, not the row it came from', () => {
	const again = repeatEntry(entry, 'dinner');
	assert.equal(again.meal_slot, 'dinner');
	assert.equal(again.product_ref, 'off:123');
	assert.equal(again.is_estimate, true);
	assert.equal(again.sodium_mg, 91);
	for (const key of ['id', 'external_id', 'started_at']) assert.ok(!(key in again), key);
});
