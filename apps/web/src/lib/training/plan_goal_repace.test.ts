import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { goalTimeRepacePatches, type RepaceWorkout } from './plan_repace.ts';
import { vdotFromRace } from './training.ts';

// Generates the pgTAP file that holds a goal time changed from a connected app
// to what the app itself works out for the same change (decisions § 3229):
//
//   PLAN_GOAL_REPACE_WRITE=1 npx tsx --test src/lib/training/plan_goal_repace.test.ts

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const PGTAP = join(REPO, 'apps', 'backend', 'supabase', 'tests', 'plan_goal_repace_vectors_test.sql');
const EDITOR = join(REPO, 'apps', 'web', 'src', 'lib', 'components', 'PlanMetaEditor.svelte');

type CaseWorkout = Omit<RepaceWorkout, 'completed_run_id' | 'manually_completed'> & { done: boolean };
interface Case {
	name: string;
	today: string;
	distance_m: number;
	old_goal_s: number | null;
	new_goal_s: number | null;
	recent_5k_s: number | null;
}
const fixture: { workouts: CaseWorkout[]; cases: Case[] } = JSON.parse(
	readFileSync(join(REPO, 'fixtures', 'plan_goal_repace_cases.json'), 'utf-8'),
);

function appAnswer(c: Case): CaseWorkout[] {
	const patches = new Map(
		goalTimeRepacePatches({
			goalDistanceM: c.distance_m,
			oldGoalTimeSec: c.old_goal_s,
			newGoalTimeSec: c.new_goal_s,
			recent5kSec: c.recent_5k_s,
			todayIso: c.today,
			workouts: fixture.workouts.map(({ done, ...w }) => ({ ...w, manually_completed: done })),
		}).map((p) => [p.id, p]),
	);
	return fixture.workouts.map((w) => ({ ...w, ...patches.get(w.id) }));
}

const appVdot = (c: Case) => Math.round(vdotFromRace(c.distance_m, c.new_goal_s!) * 100) / 100;

const sql = (s: string) => `'${s.replaceAll("'", "''")}'`;
const json = (v: unknown) => `${sql(JSON.stringify(v))}::jsonb`;

function renderPgtap(): string {
	const timed = fixture.cases.filter((c) => c.new_goal_s !== null);
	const lines = [
		'-- GENERATED from fixtures/plan_goal_repace_cases.json by',
		'-- apps/web/src/lib/training/plan_goal_repace.test.ts — never hand-edit.',
		'-- Regenerate: cd apps/web && PLAN_GOAL_REPACE_WRITE=1 npx tsx --test src/lib/training/plan_goal_repace.test.ts',
		'--',
		'-- private.repace_plan_workout and private.vdot_from_race (migration',
		'-- 20280504100000, decisions § 3229) against goalTimeRepacePatches and',
		'-- vdotFromRace, which the plan editor uses for the same change.',
		'',
		'begin;',
		`select plan(${fixture.cases.length + timed.length});`,
		'',
	];
	for (const c of fixture.cases) {
		const args = [c.distance_m, c.old_goal_s ?? 'null', c.new_goal_s ?? 'null', c.recent_5k_s ?? 'null', `'${c.today}'`];
		lines.push(
			`select is((select jsonb_agg(private.repace_plan_workout(w, ${args.join(', ')}) order by o) from jsonb_array_elements(${json(fixture.workouts)}) with ordinality x(w, o)), ${json(appAnswer(c))}, ${sql(`${c.name}: the app's paces`)});`,
		);
	}
	for (const c of timed) {
		lines.push(`select is(private.vdot_from_race(${c.distance_m}, ${c.new_goal_s}), ${appVdot(c)}::numeric(5, 2), ${sql(`${c.name}: the app's VDOT`)});`);
	}
	lines.push('', 'select * from finish();', 'rollback;', '');
	return lines.join('\n');
}

if (process.env.PLAN_GOAL_REPACE_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

const changed = (c: Case) => {
	const answer = appAnswer(c);
	return fixture.workouts.filter((w, i) => JSON.stringify(w) !== JSON.stringify(answer[i])).map((w) => w.id);
};
const named = (name: string) => fixture.cases.find((c) => c.name === name)!;

test('plan goal repace: the cases reach every rule', () => {
	assert.deepEqual(changed(named('a faster 10k goal')), ['today', 'interval', 'nested', 'tune-up', 'goal-race']);
	assert.deepEqual(changed(named('a plan built from a recent 5K keeps its paces')), ['goal-race']);
	assert.deepEqual(changed(named('a recent 5K and a cleared goal time')), []);
});

test('plan goal repace: the pgTAP file is generated from these cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap());
});

test('plan goal repace: the editor works a goal time out the way these cases do', () => {
	const editor = readFileSync(EDITOR, 'utf-8');
	assert.match(editor, /goalTimeRepacePatches\(\{\s*goalDistanceM: plan\.goal_distance_m,\s*oldGoalTimeSec: plan\.goal_time_seconds,\s*newGoalTimeSec: goalSeconds,\s*recent5kSec: plan\.current_5k_seconds,/);
	assert.match(editor, /goalSeconds && !plan\.current_5k_seconds\s*\? Math\.round\(vdotFromRace\(plan\.goal_distance_m, goalSeconds\) \* 100\) \/ 100\s*: null/);
});
