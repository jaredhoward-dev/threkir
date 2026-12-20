import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { ACWR_ELEVATED_MAX, ACWR_LOW_MAX, ACWR_OPTIMAL_MAX, type InjuryRiskBand } from './coach_load';
import { openWeekBands, planEditLoadCheck, PLAN_EDIT_CHRONIC_WEEKS } from './plan_edit/apply';
import { isOpenWeek, type PlanEditSnapshot } from './plan_edit/ops';
import { CHRONIC_WINDOW_WEEKS, MIN_ACTIVE_WEEKS } from './plan_ramp';

// Holds fixtures/plan_change_grade_cases.json to the app's own load rules, and
// generates the pgTAP file that holds private.grade_plan_change to the same
// cases (decisions § 3113):
//
//   PLAN_CHANGE_GRADE_WRITE=1 npx tsx --test src/lib/training/plan_change_grade.test.ts

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const FIXTURE = join(REPO, 'fixtures', 'plan_change_grade_cases.json');
const SUPABASE = join(REPO, 'apps', 'backend', 'supabase');
const PGTAP = join(SUPABASE, 'tests', 'plan_change_grade_vectors_test.sql');
const MIGRATION = join(SUPABASE, 'migrations', '20280309100000_plan_change_drafts.sql');

interface CaseWorkout {
	id: string;
	week_id: string;
	scheduled_date: string;
	kind: string;
	target_distance_m: number | null;
	target_duration_seconds: number | null;
	structure: unknown;
	skipped_at: string | null;
	done: boolean;
}
interface CasePlan {
	plan: { start_date: string; end_date: string };
	weeks: { id: string; week_index: number; phase: string; target_volume_m: number }[];
	workouts: CaseWorkout[];
}
interface Case {
	name: string;
	today: string;
	plan: string;
	recent: { weekly_m: number; active_weeks: number; sec_per_km: number };
	whole_plan?: boolean;
	edits?: { id: string; set: Partial<CaseWorkout> }[];
	expect: { verdict: string; codes: string[] };
	app_verdict?: string;
	why_stricter?: string;
}

const fixture: { plans: Record<string, CasePlan>; cases: Case[] } = JSON.parse(readFileSync(FIXTURE, 'utf-8'));

const EMPTY: CasePlan = { plan: { start_date: '2026-01-05', end_date: '2026-01-05' }, weeks: [], workouts: [] };

function snapshots(c: Case): { before: CasePlan; after: CasePlan } {
	const plan = fixture.plans[c.plan];
	if (c.whole_plan) return { before: EMPTY, after: plan };
	const edits = new Map((c.edits ?? []).map((e) => [e.id, e.set]));
	for (const id of edits.keys()) assert.ok(plan.workouts.some((w) => w.id === id), `${c.name}: no workout ${id}`);
	const marked = { ...plan, workouts: plan.workouts.map((w) => ({ ...w, done: w.done || w.scheduled_date < c.today })) };
	// The missed session of the swap case is the one past workout not done.
	for (const w of marked.workouts) if (edits.has(w.id) && w.scheduled_date < c.today) w.done = false;
	return {
		before: marked,
		after: { ...marked, workouts: marked.workouts.map((w) => ({ ...w, ...edits.get(w.id) })) },
	};
}

const DAY_MS = 86_400_000;

/// The plan as the app's check reads it, from the first week with a day left:
/// the app takes the runner's recent volume for weeks before the plan, and the
/// database also takes it for weeks of the plan already over.
function appSnapshot(p: CasePlan, today: string): PlanEditSnapshot {
	const plan = { ...p.plan, goal_distance_m: 10_000, goal_time_seconds: null };
	const open = p.weeks.filter((w) => isOpenWeek(plan, w, today)).sort((a, b) => a.week_index - b.week_index);
	const first = open[0]?.week_index ?? 0;
	return {
		plan: {
			...plan,
			start_date: new Date(Date.parse(plan.start_date) + first * 7 * DAY_MS).toISOString().slice(0, 10),
		},
		weeks: open.map((w) => ({ ...w, week_index: w.week_index - first })),
		workouts: p.workouts
			.filter((w) => open.some((o) => o.id === w.week_id))
			.map(({ done, ...w }) => ({ ...w, manually_completed: done })),
	};
}

const firstOpenWeek = (p: CasePlan, today: string) =>
	Math.min(...p.weeks.filter((w) => isOpenWeek({ ...p.plan, goal_distance_m: 0, goal_time_seconds: null }, w, today)).map((w) => w.week_index));

const recentOf = (c: Case) => ({ weeklyM: c.recent.weekly_m, activeWeeks: c.recent.active_weeks });

function appVerdict(c: Case): string {
	const { before, after } = snapshots(c);
	const { verdict } = planEditLoadCheck(appSnapshot(before, c.today), appSnapshot(after, c.today), recentOf(c), c.today);
	return verdict === 'reject' ? 'refused' : verdict;
}

function appBands(c: Case): Record<string, InjuryRiskBand> {
	const { after } = snapshots(c);
	const first = firstOpenWeek(after, c.today);
	return Object.fromEntries(
		[...openWeekBands(appSnapshot(after, c.today), recentOf(c), c.today)].map(([i, band]) => [String(i + first), band]),
	);
}

const sql = (s: string) => `'${s.replaceAll("'", "''")}'`;
const json = (v: unknown) => `${sql(JSON.stringify(v))}::jsonb`;

function renderPgtap(): string {
	const lines = [
		'-- GENERATED from fixtures/plan_change_grade_cases.json by',
		'-- apps/web/src/lib/training/plan_change_grade.test.ts — never hand-edit.',
		'-- Regenerate: cd apps/web && PLAN_CHANGE_GRADE_WRITE=1 npx tsx --test src/lib/training/plan_change_grade.test.ts',
		'--',
		'-- private.grade_plan_change (migration 20280309100000, decisions § 3113) on',
		'-- the cases the web suite holds the app\'s load rules to. The bands are the',
		'-- ones openWeekBands (plan_edit/apply.ts) computes for the same plan.',
		'',
		'begin;',
		`select plan(${fixture.cases.length * 3});`,
		'',
	];
	for (const c of fixture.cases) {
		const { before, after } = snapshots(c);
		const was = c.whole_plan ? `'{}'::jsonb` : json(before);
		lines.push(
			`create temporary table g on commit drop as select private.grade_plan_change(${was}, ${json(after)}, ${json(c.recent)}, '${c.today}') as r;`,
			`select is((select r ->> 'verdict' from g), '${c.expect.verdict}', ${sql(`${c.name}: verdict`)});`,
			`select is((select coalesce(array_agg(distinct e ->> 'code' order by e ->> 'code'), '{}') from g, jsonb_array_elements(r -> 'reasons') e), ${sql(`{${c.expect.codes.join(',')}}`)}::text[], ${sql(`${c.name}: reasons`)});`,
			`select is((select jsonb_object_agg(week_index::text, band) from private.plan_open_week_bands(${json(after)}, ${json(c.recent)}, '${c.today}')), ${json(appBands(c))}, ${sql(`${c.name}: the app's bands`)});`,
			'drop table g;',
			'',
		);
	}
	lines.push('select * from finish();', 'rollback;', '');
	return lines.join('\n');
}

if (process.env.PLAN_CHANGE_GRADE_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

const STRICTNESS = ['ok', 'unknown', 'confirm', 'refused'];

for (const c of fixture.cases) {
	test(`plan change grade: ${c.name}`, () => {
		const app = appVerdict(c);
		if (c.app_verdict !== undefined) {
			assert.equal(app, c.app_verdict);
			assert.ok(c.why_stricter, 'a case graded apart from the app says why');
			assert.ok(STRICTNESS.indexOf(c.expect.verdict) > STRICTNESS.indexOf(app), 'the database may only be stricter');
		} else if (c.recent.active_weeks < MIN_ACTIVE_WEEKS && app === 'ok') {
			assert.equal(c.expect.verdict, 'unknown');
		} else {
			assert.equal(app, c.expect.verdict);
		}
		assert.deepEqual(c.expect.codes, [...c.expect.codes].sort());
		if (c.recent.active_weeks < MIN_ACTIVE_WEEKS) assert.ok(c.expect.codes.includes('history_too_short'));
	});
}

test('plan change grade: the pgTAP file is generated from these cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap());
});

test('plan change grade: the database spells the app\'s limits', () => {
	const migration = readFileSync(MIGRATION, 'utf-8');
	const bands = [...migration.matchAll(/p_chronic < ([\d.]+) then/g)].map((m) => Number(m[1]));
	assert.deepEqual(bands, [ACWR_LOW_MAX, ACWR_OPTIMAL_MAX, ACWR_ELEVATED_MAX]);
	assert.match(migration, new RegExp(`'active_weeks'\\)::integer, 0\\) >= ${MIN_ACTIVE_WEEKS}\\b`));
	assert.match(migration, new RegExp(`generate_series\\(1, ${PLAN_EDIT_CHRONIC_WEEKS}\\)`));
	assert.match(migration, new RegExp(`::double precision / ${CHRONIC_WINDOW_WEEKS},`));
});
