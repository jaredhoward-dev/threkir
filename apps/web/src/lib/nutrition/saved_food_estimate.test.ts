import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	estimatedFoodKeys,
	estimatedFoodKeysOrNone,
	foodKey,
	mealItemEstimates,
	recipeIsEstimate,
} from './saved_food_estimate';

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

test('a name with a comma, brackets and a double quote is matched like any other', async () => {
	const bagel = { item_name: 'Bagel (5" wide), toasted', calories: 290, protein_g: 11, carbs_g: 56, fat_g: 2 };
	const keys = await estimatedFoodKeysOrNone(async () => [bagel]);
	assert.deepEqual(mealItemEstimates([oats, bagel], keys), [false, true]);
	assert.equal(recipeIsEstimate([bagel], keys), true);
});

test('a diary entry stored with spaces around its name still marks the saved food', async () => {
	const keys = await estimatedFoodKeysOrNone(async () => [{ ...guess, item_name: '  Cafe muffin ' }]);
	assert.deepEqual(mealItemEstimates([guess], keys), [true]);
});

test('a failed lookup answers no estimates and warns, so the log goes ahead unmarked', async () => {
	const warn = console.warn;
	const warned: unknown[][] = [];
	console.warn = (...args: unknown[]) => void warned.push(args);
	try {
		const keys = await estimatedFoodKeysOrNone(async () => {
			throw new Error('offline');
		});
		assert.equal(keys.size, 0);
		assert.deepEqual(mealItemEstimates([guess], keys), [false]);
		assert.equal(recipeIsEstimate([guess], keys), false);
	} finally {
		console.warn = warn;
	}
	assert.equal(warned.length, 1, 'the failure is not swallowed silently');
});

const dataSrc = readFileSync(
	join(dirname(fileURLToPath(import.meta.url)), '..', 'core', 'data.ts'),
	'utf-8',
);

function dataBody(decl: string): string {
	const start = dataSrc.indexOf(decl);
	assert.ok(start >= 0, decl);
	return dataSrc.slice(start, dataSrc.indexOf('\n}\n', start));
}

test('the lookup sends no food name, reads every page and cannot fail the log', () => {
	const lookup = dataBody('function fetchEstimatedFoodKeys(');
	assert.doesNotMatch(lookup, /\.in\(|\.eq\('item_name'|\.ilike\(/, 'a name in the filter');
	assert.match(lookup, /\.eq\('user_id', userId\)/);
	assert.match(lookup, /\.eq\('is_estimate', true\)/);
	assert.match(lookup, /walkKeyset\(/, 'an unranged read stops at 1,000 rows');
	assert.match(lookup, /return estimatedFoodKeysOrNone\(/);
	for (const name of ['logMealTemplate', 'logRecipe']) {
		const body = dataBody(`export async function ${name}(`);
		assert.match(body, /await fetchEstimatedFoodKeys\(userId\)/, name);
		assert.ok(
			body.indexOf('fetchEstimatedFoodKeys(') < body.indexOf('.insert('),
			`${name} reads the marks before it writes`,
		);
	}
});

test('logging a saved meal and a recipe both write the mark', () => {
	const body = (name: string) => dataBody(`export async function ${name}(`);
	assert.match(body('logMealTemplate'), /is_estimate: estimates\[/);
	assert.match(body('logRecipe'), /is_estimate: recipeIsEstimate\(/);
});
