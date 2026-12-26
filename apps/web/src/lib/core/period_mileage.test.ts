import { test } from 'node:test';
import assert from 'node:assert/strict';
import { bucketPeriodMileage } from './period_mileage';
import { DASHBOARD_RUNS_WINDOW_DAYS, dashboardRunsWindowStart } from './dashboard_runs';
import { en } from '../i18n/locales/en';

// Every instant here is built from local calendar components, so a bucket
// lands in the same month and year in the runner's zone and on UTC CI.

/// A run at `hour` on a local calendar day.
function run(y: number, m: number, d: number, distance_m: number, hour = 12) {
	return { started_at: new Date(y, m - 1, d, hour).toISOString(), distance_m };
}

/// Saturday 26 December 2026, the day the dashboard is opened.
const NOW = new Date(2026, 11, 26, 10, 54);
/// 730 days before: Thursday 26 December 2024, same time of day.
const COVERED_FROM = dashboardRunsWindowStart(NOW);

test('the window starts mid-month, 730 days back', () => {
	assert.equal(COVERED_FROM.getFullYear(), 2024);
	assert.equal(COVERED_FROM.getMonth(), 11);
	assert.equal(COVERED_FROM.getDate(), 26);
});

test('monthly: buckets by local month, oldest first, whatever order the runs arrive in', () => {
	const out = bucketPeriodMileage(
		[run(2026, 10, 3, 5000), run(2026, 2, 14, 8000), run(2026, 10, 20, 2500.4), run(2025, 10, 9, 1000)],
		'monthly',
		null,
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.axis, b.distance_m]),
		[
			['Oct 2025', 'Oct', 1000],
			['Feb 2026', 'Feb', 8000],
			['Oct 2026', 'Oct', 7500],
		],
	);
});

test('monthly: the first and last instants of a local month stay in it', () => {
	const out = bucketPeriodMileage(
		[
			{ started_at: new Date(2026, 2, 1, 0, 0).toISOString(), distance_m: 1000 },
			{ started_at: new Date(2026, 2, 31, 23, 59).toISOString(), distance_m: 2000 },
			{ started_at: new Date(2026, 3, 1, 0, 0).toISOString(), distance_m: 4000 },
		],
		'monthly',
		null,
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.distance_m]),
		[
			['Mar 2026', 3000],
			['Apr 2026', 4000],
		],
	);
});

test('yearly: buckets by local year, New Year at local midnight', () => {
	const out = bucketPeriodMileage(
		[
			{ started_at: new Date(2025, 11, 31, 23, 59).toISOString(), distance_m: 1000 },
			{ started_at: new Date(2026, 0, 1, 0, 0).toISOString(), distance_m: 2000 },
			run(2026, 6, 1, 3000),
		],
		'yearly',
		null,
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.axis, b.distance_m]),
		[
			['2025', '2025', 1000],
			['2026', '2026', 5000],
		],
	);
});

test('monthly: only the month the window cuts says where its total starts', () => {
	const out = bucketPeriodMileage(
		[run(2024, 12, 28, 6000), run(2025, 1, 2, 7000), run(2026, 12, 20, 8000)],
		'monthly',
		COVERED_FROM,
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.partialFrom]),
		[
			['Dec 2024', '26 Dec'],
			['Jan 2025', null],
			['Dec 2026', null],
		],
	);
});

test('yearly: only the year the window cuts says where its total starts', () => {
	const out = bucketPeriodMileage(
		[run(2024, 12, 28, 6000), run(2025, 1, 2, 7000), run(2026, 12, 20, 8000)],
		'yearly',
		COVERED_FROM,
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.partialFrom, b.distance_m]),
		[
			['2024', '26 Dec', 6000],
			['2025', null, 7000],
			['2026', null, 8000],
		],
	);
});

test('a window that starts exactly on the period boundary cuts nothing', () => {
	const runs = [run(2025, 1, 1, 5000, 0), run(2025, 1, 20, 5000)];
	const newYear = new Date(2025, 0, 1);
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage(runs, view, newYear, 'en-GB');
		assert.deepEqual(out.map((b) => b.partialFrom), [null], view);
	}
});

test('a window that starts one minute into the period cuts it', () => {
	const runs = [run(2025, 1, 20, 5000)];
	const justAfter = new Date(2025, 0, 1, 0, 1);
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage(runs, view, justAfter, 'en-GB');
		assert.deepEqual(out.map((b) => b.partialFrom), ['1 Jan'], view);
	}
});

test('a caller that holds the whole history marks nothing', () => {
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage([run(2019, 5, 4, 5000), run(2026, 5, 4, 5000)], view, null, 'en-GB');
		assert.deepEqual(out.map((b) => b.partialFrom), [null, null], view);
	}
});

test('no runs, no bars', () => {
	assert.deepEqual(bucketPeriodMileage([], 'monthly', COVERED_FROM, 'en-GB'), []);
	assert.deepEqual(bucketPeriodMileage([], 'yearly', COVERED_FROM, 'en-GB'), []);
});

test('the day the total starts is written in the reader\'s locale', () => {
	const out = bucketPeriodMileage([run(2024, 12, 28, 6000)], 'yearly', COVERED_FROM, 'ja');
	assert.equal(out[0].partialFrom, '12月26日');
});

test('the note under the chart names the window the read uses', () => {
	assert.equal(DASHBOARD_RUNS_WINDOW_DAYS, 730);
	assert.match(en['dash.mileagePartialNote'], /two years/);
});
