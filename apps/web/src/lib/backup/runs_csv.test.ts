/// Twin of `apps/mobile_android/test/runs_csv_test.dart`: the same rows, the
/// same bytes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildRunsCsv, type RunsCsvRow } from './runs_csv.ts';
import { exportFileName } from './export_file_name.ts';

const HEADER =
	'date,distance_m,duration_s,pace_s_per_km,source,activity_type,' +
	'title,elevation_gain_m,avg_bpm,run_id,external_id';

const row = (over: RunsCsvRow = {}): RunsCsvRow => ({
	id: 'r1',
	started_at: '2026-06-01T06:00:00+00:00',
	distance_m: 5012.4,
	duration_s: 1500,
	source: 'app',
	activity_type: 'run',
	elevation_gain_m: null,
	external_id: null,
	metadata: null,
	...over,
});

test('writes every column, newest first', () => {
	const csv = buildRunsCsv(
		[
			row(),
			row({
				id: 'r2',
				started_at: '2026-06-02T06:00:00+00:00',
				activity_type: 'cycle',
				source: 'strava',
				elevation_gain_m: 120.4,
				external_id: 'strava:9',
				metadata: { title: 'Café loop', avg_bpm: 141.6 },
			}),
		],
		{ includeHeartRate: true },
	);
	assert.equal(
		csv,
		`${HEADER}\n` +
			'2026-06-02T06:00:00.000Z,5012,1500,299,strava,cycle,Café loop,120,142,r2,strava:9\n' +
			'2026-06-01T06:00:00.000Z,5012,1500,299,app,run,,,,r1,\n',
	);
});

test('leaves heart rate out without consent', () => {
	const csv = buildRunsCsv([row({ metadata: { avg_bpm: 141 } })], { includeHeartRate: false });
	assert.equal(csv.split('\n')[1], '2026-06-01T06:00:00.000Z,5012,1500,299,app,run,,,,r1,');
});

test('a title cannot run as a formula or break its row', () => {
	const csv = buildRunsCsv([row({ metadata: { title: '=HYPERLINK("x"),\nhi' } })], {
		includeHeartRate: false,
	});
	assert.ok(csv.includes(`"'=HYPERLINK(""x""),\nhi"`));
});

test('a run with no distance has no pace', () => {
	const csv = buildRunsCsv([row({ distance_m: 0 })], { includeHeartRate: false });
	assert.ok(csv.split('\n')[1].startsWith('2026-06-01T06:00:00.000Z,0,1500,0,'));
});

test('no runs is a header on its own', () => {
	assert.equal(buildRunsCsv([], { includeHeartRate: true }), `${HEADER}\n`);
});

test('export files are named for what they hold and the day', () => {
	assert.equal(
		exportFileName('runs', 'csv', new Date(2026, 2, 7, 23, 59)),
		'threkir-runs-2026-03-07.csv',
	);
});
