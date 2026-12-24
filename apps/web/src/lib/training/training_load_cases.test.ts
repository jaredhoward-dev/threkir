import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { computeCalibration, computeTrainingLoadSeries } from './training_load';
import { computeReadiness } from './readiness';
import { formReadiness } from '../../../../backend/supabase/functions/mcp/form_readiness';

// Holds fixtures/training_load_cases.json to the helpers the dashboard uses and
// generates the pgTAP file that holds private.training_load_series to the same
// cases (decisions § 3203).
//
//   TRAINING_LOAD_CASES_WRITE=1 npx tsx --test src/lib/training/training_load_cases.test.ts

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
const FIXTURE = join(REPO, 'fixtures', 'training_load_cases.json');
const PGTAP = join(REPO, 'apps', 'backend', 'supabase', 'tests', 'training_load_vectors_test.sql');

interface CasePoint {
	date: string;
	fitness: number;
	fatigue: number;
	form: number;
}
interface Case {
	name: string;
	input: {
		time_zone: string;
		today: string;
		resting_hr_bpm: number | null;
		max_hr_bpm: number | null;
		runs: { started_at: string; duration_s: number; distance_m: number; avg_bpm: number | null }[];
		lifts: { started_at: string; sets: { reps: number | null; weight_kg: number | null; rpe: number | null }[] }[];
	};
	expect: { uses_heart_rate: boolean; now: CasePoint; weeks_before: CasePoint[]; readiness: { score: number; band: string } };
}

const fixture: { _doc: string; cases: Case[] } = JSON.parse(readFileSync(FIXTURE, 'utf-8'));

/// The dashboard's helpers in the case's zone: they read the process's own.
function appFigures(c: Case): Case['expect'] {
	const before = process.env.TZ;
	process.env.TZ = c.input.time_zone;
	try {
		const p = c.input;
		const runs = p.runs.map((r) => ({
			started_at: r.started_at,
			duration_s: r.duration_s,
			distance_m: r.distance_m,
			metadata: r.avg_bpm === null ? null : { avg_bpm: r.avg_bpm },
		}));
		const prefs = { resting_hr_bpm: p.resting_hr_bpm, max_hr_bpm: p.max_hr_bpm };
		const [y, m, d] = p.today.split('-').map(Number);
		const series = computeTrainingLoadSeries(runs, prefs, 90, new Date(y, m - 1, d, 12), p.lifts);
		const point = (i: number): CasePoint => ({
			date: series[i].date,
			fitness: series[i].ctl,
			fatigue: series[i].atl,
			form: series[i].tsb,
		});
		const { score, band } = computeReadiness({ tsb: series[89].tsb });
		return {
			uses_heart_rate: computeCalibration(runs, prefs).mode === 'trimp',
			now: point(89),
			weeks_before: Array.from({ length: 12 }, (_, i) => point(89 - 7 * (i + 1))),
			readiness: { score, band },
		};
	} finally {
		if (before === undefined) delete process.env.TZ;
		else process.env.TZ = before;
	}
}

const sql = (s: string) => `'${s.replaceAll("'", "''")}'`;

function renderPgtap(): string {
	const lines = [
		'-- GENERATED from fixtures/training_load_cases.json by',
		'-- apps/web/src/lib/training/training_load_cases.test.ts — never hand-edit.',
		'-- Regenerate: cd apps/web && TRAINING_LOAD_CASES_WRITE=1 npx tsx --test src/lib/training/training_load_cases.test.ts',
		'--',
		'-- private.training_load_series (migration 20280422130000, decisions § 3203)',
		"-- on the cases the web suite holds the dashboard's own helpers to.",
		'',
		'begin;',
		`select plan(${fixture.cases.length});`,
		'',
	];
	for (const c of fixture.cases) {
		const { uses_heart_rate, now, weeks_before } = c.expect;
		lines.push(
			`select is((select jsonb_build_object('uses_heart_rate', s -> 'uses_heart_rate', 'now', s -> 'points' -> 89, 'weeks_before', (select jsonb_agg(s -> 'points' -> (89 - 7 * n) order by n) from generate_series(1, 12) n)) from (select private.training_load_series(${sql(JSON.stringify(c.input))}::jsonb) as s) x), ${sql(JSON.stringify({ uses_heart_rate, now, weeks_before }))}::jsonb, ${sql(c.name)});`,
		);
	}
	lines.push('', 'select * from finish();', 'rollback;', '');
	return lines.join('\n');
}

if (process.env.TRAINING_LOAD_CASES_WRITE === '1') writeFileSync(PGTAP, renderPgtap());

for (const c of fixture.cases) {
	test(`training load figures agree with the connector: ${c.name}`, () => {
		assert.deepEqual(appFigures(c), c.expect);
	});
}

test('the pgTAP file is generated from the current cases', () => {
	assert.equal(readFileSync(PGTAP, 'utf-8'), renderPgtap(), 'regenerate it with TRAINING_LOAD_CASES_WRITE=1');
});

test("the connector's readiness is the dashboard's, across the whole range of form", () => {
	for (let form = -40; form <= 40; form += 0.25) {
		const app = computeReadiness({ tsb: form });
		assert.deepEqual(formReadiness(form), { score: app.score, band: app.band, reason: app.contributors[0].reason }, `form ${form}`);
	}
});
