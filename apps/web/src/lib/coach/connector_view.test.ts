import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { RUN_SOURCES } from '../runs/source_badge';
import {
	CONNECTOR_HIDDEN_RUN_SOURCES,
	coachWeeklyTotals,
	hiddenFromConnector,
	runnerDate,
	runnerZone,
	weekStartOf,
} from './connector_view';

test('the hidden sources are the connector\'s, in TS and in SQL', () => {
	const lib = readFileSync(
		new URL('../../../../backend/supabase/functions/mcp/lib.ts', import.meta.url),
		'utf8',
	);
	const m = lib.match(/EXCLUDED_RUN_SOURCES = \[([^\]]*)\]/);
	assert.ok(m, 'EXCLUDED_RUN_SOURCES not found in mcp/lib.ts');
	const listed = [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1]).sort();
	assert.deepEqual([...CONNECTOR_HIDDEN_RUN_SOURCES].sort(), listed);
	assert.equal(hiddenFromConnector('strava'), true);
	assert.equal(hiddenFromConnector('app'), false);
	assert.equal(hiddenFromConnector(null), false);
});

test('a run is placed on the runner\'s day, and an unknown zone reads as UTC', () => {
	assert.equal(runnerDate('2026-06-10T02:30:00.000Z', 'America/New_York'), '2026-06-09');
	assert.equal(runnerDate('2026-06-10T02:30:00.000Z', 'UTC'), '2026-06-10');
	assert.equal(runnerDate('not a date', 'UTC'), null);
	assert.equal(runnerZone('Not/AZone'), 'UTC');
	assert.equal(runnerZone(undefined), 'UTC');
	assert.equal(runnerZone('Europe/Berlin'), 'Europe/Berlin');
});

test('the week starts on the runner\'s day, Monday by default', () => {
	// 2026-06-17 is a Wednesday.
	assert.equal(weekStartOf('2026-06-17', 'monday'), '2026-06-15');
	assert.equal(weekStartOf('2026-06-17', undefined), '2026-06-15');
	assert.equal(weekStartOf('2026-06-17', 'sunday'), '2026-06-14');
	assert.equal(weekStartOf('2026-06-14', 'monday'), '2026-06-08');
});

test('weekly totals: newest first, empty weeks kept, a late evening run on its local day, hidden runs counted apart', () => {
	const runs = [
		// Sunday 2026-06-14 21:30 in New York is Monday 01:30 UTC.
		{ started_at: '2026-06-15T01:30:00.000Z', distance_m: 8_000, source: 'app' },
		{ started_at: '2026-06-16T12:00:00.000Z', distance_m: 5_000, source: 'garmin' },
		{ started_at: '2026-06-02T12:00:00.000Z', distance_m: 4_000, source: 'healthkit' },
		// After today: left out, as the connector leaves it out.
		{ started_at: '2026-06-19T12:00:00.000Z', distance_m: 9_000, source: 'app' },
	];
	const weeks = coachWeeklyTotals(runs, '2026-06-17', 'America/New_York', 'monday', 3);
	assert.deepEqual(
		weeks.map((w) => [w.week_start, w.in_progress, w.activities, w.distance_m, w.connector_cannot_see_activities, w.connector_cannot_see_m]),
		[
			['2026-06-15', true, 1, 5_000, 1, 5_000],
			['2026-06-08', false, 1, 8_000, 0, 0],
			['2026-06-01', false, 1, 4_000, 1, 4_000],
		],
	);
	const utc = coachWeeklyTotals(runs, '2026-06-17', 'UTC', 'monday', 3);
	assert.equal(utc[0].distance_m, 13_000, 'in UTC the same run falls on Monday');
});

test('weekly totals count every activity type and every source, as the connector\'s activity_count and distance_km do', () => {
	const at = '2026-06-16T12:00:00.000Z';
	const byType = [
		{ started_at: at, distance_m: 10_000, source: 'app', activity_type: 'run' },
		{ started_at: at, distance_m: 40_000, source: 'app', activity_type: 'cycle' },
		{ started_at: at, distance_m: 3_000, source: 'app', activity_type: 'walk' },
		{ started_at: at, distance_m: 7_000, source: 'app', activity_type: 'hike' },
		{ started_at: at, distance_m: 2_000, source: 'app', activity_type: 'stroller' },
	];
	assert.equal(RUN_SOURCES.length, 8);
	const bySource = RUN_SOURCES.map((source) => ({
		started_at: at,
		distance_m: 5_000,
		source,
		activity_type: 'run',
	}));
	const [week] = coachWeeklyTotals([...byType, ...bySource], '2026-06-17', 'UTC', 'monday', 1);
	assert.deepEqual(week, {
		week_start: '2026-06-15',
		in_progress: true,
		activities: 13,
		distance_m: 102_000,
		connector_cannot_see_activities: 4,
		connector_cannot_see_m: 20_000,
	});

	const strava = { started_at: at, distance_m: 30_000, source: 'strava', activity_type: 'cycle' };
	const [withRide] = coachWeeklyTotals([...byType, strava], '2026-06-17', 'UTC', 'monday', 1);
	assert.equal(withRide.distance_m, 92_000, 'an imported ride adds its distance too');
	assert.equal(withRide.connector_cannot_see_m, 30_000);
});
