import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { exerciseCaloriesForDay } from './exercise_calories';
import { activeAssignmentForDate, prescribedTargets } from './meal_plan';
import { computeNutritionTargets, type ActivityLevel, type WeightGoal } from './nutrition_targets';
import type { NutritionAssignmentStatus } from '../types';

// Holds fixtures/nutrition_day_targets_cases.json to the helpers the nutrition
// page uses, fed the inputs each case states, and generates the pgTAP file that
// holds private.nutrition_day_targets to the same cases (decisions § 3109).
// It checks the formulas agree, not that the connector's inputs are the page's:
// a hidden activity is only a count here, so its calories are left out where
// the page adds them, and the connector's reply says so.
//
//   NUTRITION_DAY_TARGETS_WRITE=1 npx tsx --test src/lib/nutrition/nutrition_day_targets.test.ts

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const FIXTURE = join(REPO, 'fixtures', 'nutrition_day_targets_cases.json');
const PGTAP = join(REPO, 'apps', 'backend', 'supabase', 'tests', 'nutrition_day_targets_vectors_test.sql');

interface CasePlan {
	id: string;
	start_date: string;
	end_date: string | null;
	status: NutritionAssignmentStatus;
	created_at: string;
	target_calories: number;
	target_protein_g: number | null;
	target_carbs_g: number | null;
	target_fat_g: number | null;
	training_calories: number | null;
	training_carbs_g: number | null;
}
interface Case {
	name: string;
	input: {
		day: string;
		weight_kg: number | null;
		height_cm: number | null;
		age_years: number | null;
		sex: string | null;
		activity_level: string | null;
		goal: string | null;
		run_distances_m: number[];
		gym_sessions: { duration_s: number | null; session_plan_id: string | null; session_discipline: string | null }[];
		hidden_activities: number;
		plans: CasePlan[];
	};
	expect: { source: string; calories: number; protein_g: number | null; carbs_g: number | null; fat_g: number | null } | null;
}

const fixture: { cases: Case[] } = JSON.parse(readFileSync(FIXTURE, 'utf-8'));

/// The page's helpers on the case's inputs, as routes/nutrition/+page.svelte
/// calls them.
function appTargets(c: Case): Case['expect'] {
	const p = c.input;
	const governing = activeAssignmentForDate(
		p.plans.map((a) => ({ id: a.id, planId: a.id, startDate: a.start_date, endDate: a.end_date, status: a.status, createdAt: a.created_at })),
		p.day,
	);
	if (governing) {
		const a = p.plans.find((x) => x.id === governing.id)!;
		const trained = p.run_distances_m.length + p.gym_sessions.length + p.hidden_activities > 0;
		const t = prescribedTargets({
			targetCalories: a.target_calories,
			targetProteinG: a.target_protein_g,
			targetCarbsG: a.target_carbs_g,
			targetFatG: a.target_fat_g,
			trainingCalories: a.training_calories,
			trainingCarbsG: a.training_carbs_g,
		}, trained);
		return t && { source: 'nutrition_plan', calories: t.calories, protein_g: t.proteinG, carbs_g: t.carbsG, fat_g: t.fatG };
	}
	const t = computeNutritionTargets({
		weightKg: p.weight_kg,
		heightCm: p.height_cm,
		ageYears: p.age_years,
		sex: p.sex,
		activityLevel: (p.activity_level ?? 'moderate') as ActivityLevel,
		goal: (p.goal ?? 'maintain') as WeightGoal,
		exerciseKcal: exerciseCaloriesForDay({
			runs: p.run_distances_m.map((distanceM) => ({ distanceM })),
			gymSessions: p.gym_sessions.map((g) => ({
				durationS: g.duration_s,
				metadata: { session_plan_id: g.session_plan_id, session_discipline: g.session_discipline },
			})),
			weightKg: p.weight_kg,
		}),
	});
	return t && { source: 'body_metrics', calories: t.calories, protein_g: t.proteinG, carbs_g: t.carbsG, fat_g: t.fatG };
}

const sql = (s: string) => `'${s.replaceAll("'", "''")}'`;

function renderPgtap(): string {
	const lines = [
		'-- GENERATED from fixtures/nutrition_day_targets_cases.json by',
		'-- apps/web/src/lib/nutrition/nutrition_day_targets.test.ts — never hand-edit.',
		'-- Regenerate: cd apps/web && NUTRITION_DAY_TARGETS_WRITE=1 npx tsx --test src/lib/nutrition/nutrition_day_targets.test.ts',
		'--',
		'-- private.nutrition_day_targets (migration 20280305100000, decisions § 3109)',
		'-- on the cases the web suite and the Dart suite hold the app\'s own helpers to.',
		'',
		'begin;',
		`select plan(${fixture.cases.length});`,
		'',
	];
	for (const c of fixture.cases) {
		const want = c.expect === null ? 'null' : `${sql(JSON.stringify(c.expect))}::jsonb`;
		lines.push(
			`select is((select case when r ->> 'source' is null then null else r end from (select private.nutrition_day_targets(${sql(JSON.stringify(c.input))}::jsonb) as r) x), ${want}, ${sql(c.name)});`,
		);
	}
	lines.push('', 'select * from finish();', 'rollback;', '');
	return lines.join('\n');
}

if (process.env.NUTRITION_DAY_TARGETS_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

for (const c of fixture.cases) {
	test(`nutrition target formulas agree with the database: ${c.name}`, () => {
		assert.deepEqual(appTargets(c), c.expect);
	});
}

test('the pgTAP file is generated from the current cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap(), 'regenerate it with NUTRITION_DAY_TARGETS_WRITE=1');
});
