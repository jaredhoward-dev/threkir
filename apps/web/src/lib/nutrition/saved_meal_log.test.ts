import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { entriesFromTemplate, type MealSlot, type TemplateLogInput } from './meal_template';
import { logInputFromRecipe } from './recipe';

// Holds fixtures/saved_meal_log_cases.json to the helpers the nutrition page
// logs a saved meal or recipe with, and generates the pgTAP file that holds
// private.saved_meal_entries, which a connected app's log goes through, to the
// same cases (decisions § 3228).
//
//   SAVED_MEAL_LOG_WRITE=1 npx tsx --test src/lib/nutrition/saved_meal_log.test.ts

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const FIXTURE = join(REPO, 'fixtures', 'saved_meal_log_cases.json');
const PGTAP = join(REPO, 'apps', 'backend', 'supabase', 'tests', 'saved_meal_log_vectors_test.sql');

interface CaseItem {
	item_name: string;
	meal_slot?: MealSlot | null;
	quantity: number;
	calories: number | null;
	protein_g: number | null;
	carbs_g: number | null;
	fat_g: number | null;
	external_id: string | null;
}
interface Entry {
	item_name: string;
	meal_slot: MealSlot | null;
	calories: number | null;
	protein_g: number | null;
	carbs_g: number | null;
	fat_g: number | null;
	product_ref: string | null;
}
interface Case {
	name: string;
	saved: { kind: 'meal' | 'recipe'; name: string; servings: number; meal_slot: MealSlot | null; items: CaseItem[] };
	servings: number;
	meal_slot: MealSlot | null;
	expect: Entry[];
}

const fixture: { cases: Case[] } = JSON.parse(readFileSync(FIXTURE, 'utf-8'));

/// One tap of "Log" (decisions § 3353).
function oneTap(c: Case): TemplateLogInput[] {
	const items = c.saved.items.map((it, position) => ({
		position,
		itemName: it.item_name,
		mealSlot: it.meal_slot ?? null,
		quantity: it.quantity,
		calories: it.calories,
		proteinG: it.protein_g,
		carbsG: it.carbs_g,
		fatG: it.fat_g,
		externalId: it.external_id,
	}));
	const plan = { name: c.saved.name, mealSlot: c.saved.meal_slot };
	if (c.saved.kind === 'meal') return entriesFromTemplate({ ...plan, items }, c.meal_slot);
	const one = logInputFromRecipe({ ...plan, servings: c.saved.servings, ingredients: items }, c.meal_slot);
	return one ? [one] : [];
}

function entries(c: Case, scale: (v: number) => number): Entry[] {
	const amount = (v: number | null) => (v === null ? null : scale(v));
	return oneTap(c).map((e) => ({
		item_name: e.itemName,
		meal_slot: e.mealSlot,
		calories: amount(e.calories),
		protein_g: amount(e.proteinG),
		carbs_g: amount(e.carbsG),
		fat_g: amount(e.fatG),
		product_ref: e.productRef,
	}));
}

const round1 = (v: number) => Math.round(v * 10) / 10;
const sql = (s: string) => `'${s.replaceAll("'", "''")}'`;

function renderPgtap(): string {
	const lines = [
		'-- GENERATED from fixtures/saved_meal_log_cases.json by',
		'-- apps/web/src/lib/nutrition/saved_meal_log.test.ts — never hand-edit.',
		'-- Regenerate: cd apps/web && SAVED_MEAL_LOG_WRITE=1 npx tsx --test src/lib/nutrition/saved_meal_log.test.ts',
		'--',
		'-- private.saved_meal_entries (migration 20280503100000, decisions § 3228) on',
		'-- the cases the web suite and the Dart suite hold the apps\' own log to.',
		'',
		'begin;',
		`select plan(${fixture.cases.length});`,
		'',
	];
	for (const c of fixture.cases) {
		const want = JSON.stringify(c.expect.map((e) => ({ ...e, is_estimate: false })));
		lines.push(
			`select is(private.saved_meal_entries(${sql(JSON.stringify(c.saved))}::jsonb, ${c.servings}, ${c.meal_slot === null ? 'null' : sql(c.meal_slot)}), ${sql(want)}::jsonb, ${sql(c.name)});`,
		);
	}
	lines.push('', 'select * from finish();', 'rollback;', '');
	return lines.join('\n');
}

if (process.env.SAVED_MEAL_LOG_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

for (const c of fixture.cases) {
	test(`logging a saved meal agrees with the database: ${c.name}`, () => {
		if (c.servings === 1) assert.deepEqual(entries(c, (v) => v), c.expect);
		assert.deepEqual(entries(c, (v) => round1(v * c.servings)), c.expect);
	});
}

test('the cases cover a meal, a recipe, a meal chosen over the saved one, a part serving, a missing nutrient and an empty one', () => {
	const has = (p: (c: Case) => boolean) => fixture.cases.some(p);
	assert.ok(has((c) => c.saved.kind === 'meal' && c.servings === 1));
	assert.ok(has((c) => c.saved.kind === 'recipe' && c.servings === 1 && c.saved.servings > 1));
	for (const kind of ['meal', 'recipe']) {
		assert.ok(
			has((c) => c.saved.kind === kind && !!c.saved.meal_slot && !!c.meal_slot && c.saved.meal_slot !== c.meal_slot),
			kind,
		);
	}
	assert.ok(has((c) => c.saved.kind === 'meal' && c.servings % 1 !== 0));
	assert.ok(has((c) => c.saved.kind === 'recipe' && c.servings % 1 !== 0));
	assert.ok(has((c) => c.expect.some((e) => e.carbs_g === null || e.fat_g === null)));
	assert.ok(has((c) => c.expect.length === 0));
});

test('the pgTAP file is generated from the current cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap(), 'regenerate it with SAVED_MEAL_LOG_WRITE=1');
});
