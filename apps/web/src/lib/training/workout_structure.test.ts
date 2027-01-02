import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	kindTakesSteps,
	readWorkoutStructure,
	resizedEasyRun,
	shorterSession,
	structureAfterTargetEdit,
	targetEditCutsExtra,
	unknownPaceWord,
	workoutStructureError
} from './workout_structure.ts';
import { generatePlan, type WorkoutStructure } from './training.ts';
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

interface Side {
	kind: string;
	distance_m: number | null;
	pace_sec_per_km: number | null;
}
const edits = (
	JSON.parse(readFileSync(join(REPO, 'fixtures/workout_structure_cases.json'), 'utf-8')) as {
		target_edits: { name: string; structure: unknown; from: Side; to: Side; expect: unknown; cuts?: boolean }[];
	}
).target_edits;
const side = (x: Side) => ({ kind: x.kind, distanceM: x.distance_m, paceSecPerKm: x.pace_sec_per_km });

test('structureAfterTargetEdit gives every shared case its answer', () => {
	assert.ok(edits.length >= 15);
	for (const c of edits) {
		assert.deepEqual(structureAfterTargetEdit(c.structure, side(c.from), side(c.to)), c.expect, c.name);
		assert.equal(targetEditCutsExtra(c.structure, side(c.from), side(c.to)), c.cuts ?? false, c.name);
	}
});

test('a form with no pace field leaves the step paces alone', () => {
	const tempo = { steady: { distance_m: 5000, pace_sec_per_km: 270 } };
	assert.deepEqual(
		structureAfterTargetEdit(tempo, { kind: 'tempo', distanceM: 8000 }, { kind: 'tempo', distanceM: 8000 }),
		tempo
	);
	assert.deepEqual(['tempo', 'walk_run', 'race', 'easy', 'rest'].map(kindTakesSteps), [true, true, true, false, false]);
});

interface ShorterCase {
	name: string;
	structure: unknown;
	full_m: number | null;
	room_m: number;
	expect: { distance_m: number; structure: unknown } | null;
}
const shorter = (
	JSON.parse(readFileSync(join(REPO, 'fixtures/workout_structure_cases.json'), 'utf-8')) as {
		shorter_sessions: ShorterCase[];
	}
).shorter_sessions;
const SHORTER_PGTAP = join(REPO, 'apps/backend/supabase/tests/workout_shorter_session_test.sql');

test('shorterSession gives every shared case its answer', () => {
	assert.ok(shorter.length >= 25);
	for (const c of shorter) {
		const got = shorterSession(c.structure, c.full_m, c.room_m);
		assert.deepEqual(got && { distance_m: got.distanceM, structure: got.structure }, c.expect, c.name);
	}
});

test('shorterSession never lengthens a generated session or changes its pace', () => {
	const plan = generatePlan({ goalEvent: 'distance_half', recent5kSec: 1500, startDate: '2026-06-07', daysPerWeek: 5 });
	const sessions = plan.weeks
		.flatMap((w) => w.workouts)
		.filter((wo) => ['tempo', 'interval', 'marathon_pace'].includes(wo.kind));
	assert.deepEqual([...new Set(sessions.map((wo) => wo.kind))].sort(), ['interval', 'marathon_pace', 'tempo']);
	let shortened = 0;
	for (const wo of sessions) {
		const full = wo.target_distance_m ?? 0;
		for (let room = 100; room <= full + 1000; room += 100) {
			const got = shorterSession(wo.structure, full, room);
			if (!got) continue;
			assert.ok(got.distanceM <= Math.min(room, full));
			if (got.distanceM === full) continue;
			shortened++;
			assert.equal(workoutStructureError(got.structure), null);
			const { warmup, cooldown, repeats, steady } = got.structure ?? {};
			assert.deepEqual([warmup, cooldown], [wo.structure?.warmup, wo.structure?.cooldown]);
			const reps = repeats ? repeats.count * ((repeats.distance_m ?? 0) + (repeats.recovery_distance_m ?? 0)) : 0;
			const total = (warmup?.distance_m ?? 0) + (cooldown?.distance_m ?? 0) + reps + (steady?.distance_m ?? 0);
			assert.equal(total, got.distanceM);
			assert.equal((repeats ?? steady)?.pace_sec_per_km, wo.target_pace_sec_per_km);
		}
	}
	assert.ok(shortened > 20);
});

test('the database suite for shorter sessions is this fixture', () => {
	const json = (v: unknown) => (v == null ? 'null' : `${q(JSON.stringify(v))}`);
	const rows = shorter
		.map((c) => {
			const want = [c.expect?.distance_m ?? 'null', json(c.expect?.structure)].join(', ');
			return `  (${q(c.name)}, ${json(c.structure)}, ${c.full_m ?? 'null'}, ${c.room_m}, ${want})`;
		})
		.join(',\n');
	const expected = `-- GENERATED from fixtures/workout_structure_cases.json by
-- apps/web/src/lib/training/workout_structure.test.ts — never hand-edit.
-- Regenerate: cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
--
-- private.shorter_session (migration 20280806100000, decisions § 3660) gives
-- every case the answer the web and phone engines give.

begin;
select plan(${shorter.length * 2 + 1});

create temp table wss_cases (
  name text, steps jsonb, full_m numeric, room_m numeric, want_m numeric, want_steps jsonb);
insert into wss_cases values
${rows};

select is(f.distance_m, c.want_m, c.name || ': distance')
from wss_cases c, private.shorter_session(c.steps, c.full_m, c.room_m) f;
select is(f.structure, c.want_steps, c.name || ': steps')
from wss_cases c, private.shorter_session(c.steps, c.full_m, c.room_m) f;
select ok(
  not has_function_privilege('authenticated', 'private.shorter_session(jsonb, numeric, numeric)', 'execute'),
  'a client cannot call it');

select * from finish();
rollback;
`;
	if (process.env.WORKOUT_STRUCTURE_WRITE) writeFileSync(SHORTER_PGTAP, expected);
	assert.equal(readFileSync(SHORTER_PGTAP, 'utf-8'), expected);
});

interface EasyCase {
	name: string;
	structure: unknown;
	full_m: number | null;
	new_m: number;
	pace_sec_per_km: number | null;
	expect: WorkoutStructure | null;
}
const easyRuns = (
	JSON.parse(readFileSync(join(REPO, 'fixtures/workout_structure_cases.json'), 'utf-8')) as {
		easy_runs: EasyCase[];
	}
).easy_runs;
const EASY_PGTAP = join(REPO, 'apps/backend/supabase/tests/workout_resized_easy_run_test.sql');

test('resizedEasyRun gives every shared case its answer', () => {
	assert.ok(easyRuns.length >= 35);
	for (const c of easyRuns) {
		assert.deepEqual(resizedEasyRun(c.structure, c.full_m, c.new_m, c.pace_sec_per_km), c.expect, c.name);
		const again = resizedEasyRun(c.expect, c.new_m, c.new_m, c.pace_sec_per_km);
		assert.deepEqual(again, c.expect, `${c.name}: a second resize changes nothing`);
	}
});

test('a resized run adds up to its new distance and is never a harder share than a fifth or its own', () => {
	let kept = 0;
	for (const warmup of [3000, 6300.5, 16093.44]) {
		for (const count of [0, 2, 6, 10]) {
			for (const finish of [0, 1609.34, 5000]) {
				for (const cooldown of [0, 500, 4000]) {
					const sum = (s: WorkoutStructure) => {
						const r = s.repeats;
						const extra = (r ? r.count * ((r.distance_m ?? 0) + (r.recovery_distance_m ?? 0)) : 0) + (s.steady?.distance_m ?? 0);
						const total = (s.warmup?.distance_m ?? 0) + extra + (s.cooldown?.distance_m ?? 0);
						return { extra, total: Math.round(total * 100) / 100 };
					};
					const run: WorkoutStructure = { warmup: { distance_m: warmup, pace: 'easy' } };
					if (count) run.repeats = { count, distance_m: 100, recovery_distance_m: 100, recovery_pace: 'jog' };
					if (finish) run.steady = { distance_m: finish, pace_sec_per_km: 290 };
					if (cooldown) run.cooldown = { distance_m: cooldown, pace: 'easy' };
					const was = sum(run);
					for (let scale = 30; scale <= 130; scale += 5) {
						const to = Math.round(was.total * scale) / 100;
						const got = resizedEasyRun(run, was.total, to, 330);
						if (!got) continue;
						kept++;
						assert.equal(workoutStructureError(got), null);
						const now = sum(got);
						assert.equal(now.total, to);
						assert.ok(now.extra <= was.extra);
						assert.ok(now.extra / to <= Math.max(was.extra / was.total, 0.2) + 1e-9);
					}
				}
			}
		}
	}
	assert.ok(kept > 1000);
});

test('the database suite for resized easy runs is this fixture', () => {
	const json = (v: unknown) => (v == null ? 'null' : `${q(JSON.stringify(v))}`);
	const rows = easyRuns
		.map(
			(c) =>
				`  (${q(c.name)}, ${json(c.structure)}, ${c.full_m ?? 'null'}, ${c.new_m}, ${c.pace_sec_per_km ?? 'null'}, ${json(c.expect)})`
		)
		.join(',\n');
	const expected = `-- GENERATED from fixtures/workout_structure_cases.json by
-- apps/web/src/lib/training/workout_structure.test.ts — never hand-edit.
-- Regenerate: cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
--
-- private.resized_easy_run (migration 20280902100000, decisions § 3758) gives
-- every case the answer the web and phone engines give.

begin;
select plan(${easyRuns.length + 1});

create temp table wer_cases (
  name text, steps jsonb, full_m numeric, new_m numeric, pace integer, want_steps jsonb);
insert into wer_cases values
${rows};

select is(private.resized_easy_run(c.steps, c.full_m, c.new_m, c.pace), c.want_steps, c.name)
from wer_cases c;
select ok(
  not has_function_privilege('authenticated', 'private.resized_easy_run(jsonb, numeric, numeric, integer)', 'execute'),
  'a client cannot call it');

select * from finish();
rollback;
`;
	if (process.env.WORKOUT_STRUCTURE_WRITE) writeFileSync(EASY_PGTAP, expected);
	assert.equal(readFileSync(EASY_PGTAP, 'utf-8'), expected);
});
