import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { FoodEntry } from '#lib/core/data.ts';
import {
	figureAt,
	figureBase,
	foodEntryPatch,
	isValidAmount,
	isValidFigure,
	repeatEntry,
	type FigureBases,
} from './food_entry_edit';
import { foodKey } from './food_memory';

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

const figures: FigureBases = { calories: 333, protein_g: 12.5, carbs_g: 68, fat_g: null };
const same = { name: 'Porridge', slot: 'breakfast', amount: 1, figures } as const;

test('an unchanged edit writes nothing, stored decimals included', () => {
	assert.deepEqual(foodEntryPatch(entry, { ...same, name: ' Porridge ' }), {});
	const odd = { ...entry, calories: 100.44 };
	assert.deepEqual(foodEntryPatch(odd, { ...same, figures: { ...figures, calories: 100.44 } }), {});
});

test('a rename or a move leaves the figures out of the write', () => {
	assert.deepEqual(foodEntryPatch(entry, { ...same, name: 'Oats', slot: 'snack' }), {
		item_name: 'Oats',
		meal_slot: 'snack',
	});
});

test('an entry with no meal is a snack already', () => {
	const loose = { ...entry, meal_slot: null };
	assert.deepEqual(foodEntryPatch(loose, { ...same, slot: 'snack' }), {});
	assert.deepEqual(foodEntryPatch(loose, { ...same, slot: 'lunch' }), { meal_slot: 'lunch' });
});

test('an amount scales every known nutrient and leaves unknown ones unknown', () => {
	assert.deepEqual(foodEntryPatch(entry, { ...same, amount: 0.5 }), {
		calories: 166.5,
		protein_g: 6.3,
		carbs_g: 34,
		fiber_g: 3.5,
		sodium_mg: 45.5,
		saturated_fat_g: 0,
	});
});

test('a corrected figure is written alone, and an emptied one as unknown', () => {
	assert.deepEqual(
		foodEntryPatch(entry, { ...same, figures: { ...figures, calories: 250, carbs_g: null } }),
		{ calories: 250, carbs_g: null },
	);
	assert.deepEqual(foodEntryPatch(entry, { ...same, figures: { ...figures, fat_g: 0 } }), {
		fat_g: 0,
	});
});

test('a figure typed at an amount survives a change of amount in either order', () => {
	assert.equal(figureAt(figureBase(300, 2), 2), 300);
	assert.equal(figureAt(figureBase(300, 2), 1), 150);
	assert.equal(figureAt(figureBase(10, 3), 3), 10);
	assert.equal(figureBase(null, 2), null);
});

test('a scaled nutrient nobody sees stops at what its column holds', () => {
	const salty = { ...entry, sodium_mg: 900000 };
	assert.equal(foodEntryPatch(salty, { ...same, amount: 2 }).sodium_mg, 999999);
});

test('an amount outside the range is refused', () => {
	for (const bad of [null, 0, -1, 0.001, 101, Number.NaN]) assert.equal(isValidAmount(bad), false);
	for (const good of [0.01, 0.5, 1, 25, 100]) assert.equal(isValidAmount(good), true);
});

test('a figure may be blank or 0, not negative or past its column', () => {
	for (const good of [null, 0, 999999]) assert.equal(isValidFigure('calories', good), true);
	assert.equal(isValidFigure('calories', -1), false);
	assert.equal(isValidFigure('protein_g', 100000), false);
});

test('one food is one key whatever the case, accents or spacing', () => {
	assert.equal(foodKey(' Crème  Brûlée '), foodKey('creme brulee'));
	assert.notEqual(foodKey('Oats'), foodKey('Oat milk'));
});

test('eating it again keeps the product and the estimate, not the row it came from', () => {
	const again = repeatEntry(entry, 'dinner');
	assert.equal(again.meal_slot, 'dinner');
	assert.equal(again.product_ref, 'off:123');
	assert.equal(again.is_estimate, true);
	assert.equal(again.sodium_mg, 91);
	for (const key of ['id', 'external_id', 'started_at']) assert.ok(!(key in again), key);
});
