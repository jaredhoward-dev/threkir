import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	kindTakesSteps,
	readWorkoutStructure,
	structureAfterTargetEdit,
	unknownPaceWord,
	workoutStructureError
} from './workout_structure.ts';
import { generatePlan } from './training.ts';
import { instantiateStarter, STARTER_PLANS } from './starter_plans.ts';

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const PGTAP = join(REPO, 'apps/backend/supabase/tests/workout_structure_error_test.sql');

interface Case {
	name: string;
	structure: unknown;
	error?: string;
	stored_error?: string | null;
}
const cases = JSON.parse(
	readFileSync(join(REPO, 'fixtures/workout_structure_cases.json'), 'utf-8')
) as { valid: Case[]; invalid: Case[] };

const q = (s: string) => `'${s.replaceAll("'", "''")}'`;

/// The pgTAP leg of the fixture. Regenerate with
///   cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
function renderPgtap(): string {
	const all = [...cases.valid, ...cases.invalid];
	const rows = all
		.map((c) => `  (${q(c.name)}, ${q(JSON.stringify(c.structure))}, ${c.error == null ? 'null' : q(c.error)})`)
		.join(',\n');
	return `-- GENERATED from fixtures/workout_structure_cases.json by
-- apps/web/src/lib/training/workout_structure.test.ts — never hand-edit.
-- Regenerate: cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
--
-- private.workout_structure_error (migration 20280307100000, decisions § 3111)
-- gives every case the answer the web and phone validators give.

begin;
select plan(${all.length});

create temp table wse_cases (name text, structure text, error text);
insert into wse_cases values
${rows};

select is(private.workout_structure_error(structure::jsonb), error, name) from wse_cases;

select * from finish();
rollback;
`;
}

if (process.env.WORKOUT_STRUCTURE_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

test('every shape in use is accepted, by the write rule and the read rule', () => {
	for (const c of cases.valid) {
		assert.equal(workoutStructureError(c.structure), null, c.name);
		assert.equal(workoutStructureError(c.structure, { stored: true }), null, c.name);
	}
});

test('every broken shape is refused with its reason', () => {
	for (const c of cases.invalid) {
		assert.equal(workoutStructureError(c.structure), c.error, c.name);
		const stored = 'stored_error' in c ? c.stored_error : c.error;
		assert.equal(workoutStructureError(c.structure, { stored: true }), stored, c.name);
		assert.equal(readWorkoutStructure(c.structure) === null, stored !== null, c.name);
	}
});

test('the pgTAP file carries the same cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap());
});

test('the migration keeps the name and signature other functions call', () => {
	const sql = readFileSync(
		join(REPO, 'apps/backend/supabase/migrations/20280307100000_workout_structure_validator.sql'),
		'utf-8'
	);
	assert.match(sql, /create function private\.workout_structure_error\(structure jsonb\)\s+returns text/);
	assert.match(sql, /before insert or update of structure on public\.plan_workouts/);
});

test('every generated plan and starter plan passes', () => {
	let seen = 0;
	const check = (plan: ReturnType<typeof generatePlan>) => {
		for (const week of plan.weeks) {
			for (const wo of week.workouts) {
				if (wo.structure != null) seen++;
				assert.equal(workoutStructureError(wo.structure), null, `${wo.scheduled_date} ${wo.kind}`);
			}
		}
	};
	for (const goalEvent of ['distance_5k', 'distance_10k', 'distance_half', 'distance_full'] as const) {
		for (const recent5kSec of [780, 1500, 2700]) {
			check(generatePlan({ goalEvent, recent5kSec, startDate: '2026-06-07', daysPerWeek: 5 }));
		}
	}
	for (const starter of STARTER_PLANS) check(instantiateStarter(starter.id, '2026-06-07')!);
	assert.ok(seen > 50);
});

test('every catalogue plan passes', () => {
	const plan = JSON.parse(
		readFileSync(join(REPO, 'scripts/official/catalogue/plans/walk-run-to-5k.json'), 'utf-8')
	) as { weeks: { workouts: { structure?: unknown }[] }[] };
	const structures = plan.weeks.flatMap((w) => w.workouts.map((wo) => wo.structure)).filter((s) => s != null);
	assert.ok(structures.length >= 27);
	for (const s of structures) assert.equal(workoutStructureError(s), null);
});

test('unknownPaceWord names only a word no client can pace', () => {
	assert.deepEqual(['easy', 'jog', 'walk', 'zippy', null, 360].map(unknownPaceWord), [
		null, null, null, 'zippy', null, null
	]);
});

const tempo = {
	warmup: { distance_m: 1500, pace: 'easy' },
	steady: { distance_m: 5000, pace_sec_per_km: 270 },
	cooldown: { distance_m: 1500, pace: 'easy' }
};
const reps = { repeats: { count: 6, duration_s: 180, recovery_duration_s: 120, recovery_pace: 'jog' } };

test('an edit that leaves kind and distance alone keeps the steps', () => {
	const at = { kind: 'interval', distanceM: 9000 };
	assert.deepEqual(structureAfterTargetEdit(reps, at, at), reps);
	assert.deepEqual(structureAfterTargetEdit(reps, at, { kind: 'interval', distanceM: null }), reps);
});

test('a new distance moves the steady part, and clears steps it cannot fit', () => {
	const from = { kind: 'tempo', distanceM: 8000 };
	assert.deepEqual(structureAfterTargetEdit(tempo, from, { kind: 'tempo', distanceM: 10000 }), {
		...tempo,
		steady: { distance_m: 7000, pace_sec_per_km: 270 }
	});
	assert.equal(structureAfterTargetEdit(tempo, from, { kind: 'tempo', distanceM: 3000 }), null);
	assert.equal(
		structureAfterTargetEdit(reps, { kind: 'interval', distanceM: 9000 }, { kind: 'interval', distanceM: 10000 }),
		null
	);
	assert.equal(
		structureAfterTargetEdit(
			{ ...tempo, warmup: { duration_s: 600, pace: 'easy' } },
			from,
			{ kind: 'tempo', distanceM: 10000 }
		),
		null
	);
});

test('a new kind clears the steps, and broken steps are never kept', () => {
	const from = { kind: 'tempo', distanceM: 8000 };
	for (const kind of ['easy', 'interval', 'race', 'rest']) {
		assert.equal(structureAfterTargetEdit(tempo, from, { kind, distanceM: 8000 }), null);
	}
	assert.equal(structureAfterTargetEdit([1], from, from), null);
	assert.deepEqual(['tempo', 'walk_run', 'race', 'easy', 'rest'].map(kindTakesSteps), [true, true, true, false, false]);
});
