import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { estimatedFoodKeys, foodKey, mealItemEstimates, recipeIsEstimate } from './saved_food_estimate';

const oats = { item_name: 'Oats', calories: 150, protein_g: 5, carbs_g: 27, fat_g: 3 };
const guess = { item_name: 'Cafe muffin', calories: 420, protein_g: 6, carbs_g: 55.5, fat_g: null };

test('a saved food with the name and amounts of an estimated entry is that estimate', () => {
	const keys = estimatedFoodKeys([guess]);
	assert.deepEqual(mealItemEstimates([oats, guess], keys), [false, true]);
});

test('the name is trimmed and the amounts compared to 0.1', () => {
	const keys = estimatedFoodKeys([guess]);
	assert.ok(keys.has(foodKey({ ...guess, item_name: '  Cafe muffin ', carbs_g: 55.5000001 })));
	assert.ok(!keys.has(foodKey({ ...guess, carbs_g: 55.6 })));
	assert.ok(!keys.has(foodKey({ ...guess, fat_g: 0 })), 'a missing amount is not zero');
	assert.ok(!keys.has(foodKey({ ...guess, item_name: 'cafe muffin' })));
});

test('a recipe is an estimate when any ingredient is', () => {
	const keys = estimatedFoodKeys([guess]);
	assert.equal(recipeIsEstimate([oats, guess], keys), true);
	assert.equal(recipeIsEstimate([oats], keys), false);
	assert.equal(recipeIsEstimate([], keys), false);
});

test('logging a saved meal and a recipe both write the mark', () => {
	const src = readFileSync(
		join(dirname(fileURLToPath(import.meta.url)), '..', 'core', 'data.ts'),
		'utf-8',
	);
	const body = (name: string) => {
		const start = src.indexOf(`export async function ${name}(`);
		assert.ok(start >= 0, name);
		return src.slice(start, src.indexOf('\n}\n', start));
	};
	assert.match(body('logMealTemplate'), /is_estimate: estimates\[/);
	assert.match(body('logRecipe'), /is_estimate: recipeIsEstimate\(/);
});
