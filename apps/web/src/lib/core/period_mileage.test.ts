import { test } from 'node:test';
import assert from 'node:assert/strict';
import { bucketPeriodMileage } from './period_mileage';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DASHBOARD_RUNS_WINDOW_YEARS, dashboardRunsWindowStart } from './dashboard_runs';
import { interpolate } from '../i18n/interpolate';
import { SUPPORTED_LOCALES, type Locale } from '../i18n/locale';
import { readCatalogue } from '../i18n/vite_plugin';

const LOCALES_DIR = join(dirname(fileURLToPath(import.meta.url)), '..', 'i18n', 'locales');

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
/// The last day of January 2025, for a chart one month and one year long.
const JAN_2025 = new Date(2025, 0, 31, 12);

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
		NOW,
		'en-GB',
	);
	assert.deepEqual(
		out.filter((b) => b.distance_m > 0).map((b) => [b.week, b.axis, b.distance_m]),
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
		new Date(2026, 3, 30, 12),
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
		NOW,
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
		NOW,
		'en-GB',
	);
	assert.deepEqual(
		out.filter((b) => b.distance_m > 0).map((b) => [b.week, b.partialFrom]),
		[
			['Dec 2024', '26 Dec'],
			['Jan 2025', null],
			['Dec 2026', null],
		],
	);
	assert.deepEqual(
		out.filter((b) => b.partialFrom !== null).map((b) => b.week),
		['Dec 2024'],
	);
});

test('yearly: only the year the window cuts says where its total starts', () => {
	const out = bucketPeriodMileage(
		[run(2024, 12, 28, 6000), run(2025, 1, 2, 7000), run(2026, 12, 20, 8000)],
		'yearly',
		COVERED_FROM,
		NOW,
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
		const out = bucketPeriodMileage(runs, view, newYear, JAN_2025, 'en-GB');
		assert.deepEqual(out.map((b) => b.partialFrom), [null], view);
	}
});

test('a window that starts one minute into the period cuts it', () => {
	const runs = [run(2025, 1, 20, 5000)];
	const justAfter = new Date(2025, 0, 1, 0, 1);
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage(runs, view, justAfter, JAN_2025, 'en-GB');
		assert.deepEqual(out.map((b) => b.partialFrom), ['1 Jan'], view);
	}
});

test('a caller that holds the whole history marks nothing', () => {
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage([run(2019, 5, 4, 5000), run(2026, 5, 4, 5000)], view, null, NOW, 'en-GB');
		assert.ok(out.length > 2, view);
		assert.ok(out.every((b) => b.partialFrom === null), view);
	}
});

test('monthly: a month with no run keeps its slot, across the year boundary', () => {
	const out = bucketPeriodMileage(
		[run(2025, 11, 30, 5000), run(2026, 2, 1, 8000, 0)],
		'monthly',
		null,
		new Date(2026, 1, 28, 12),
		'en-GB',
	);
	assert.deepEqual(
		out.map((b) => [b.week, b.axis, b.distance_m, b.partialFrom]),
		[
			['Nov 2025', 'Nov', 5000, null],
			['Dec 2025', 'Dec', 0, null],
			['Jan 2026', 'Jan', 0, null],
			['Feb 2026', 'Feb', 8000, null],
		],
	);
});

test('yearly: a year with no run keeps its slot', () => {
	const out = bucketPeriodMileage([run(2024, 12, 28, 6000), run(2026, 1, 2, 7000)], 'yearly', COVERED_FROM, NOW, 'en-GB');
	assert.deepEqual(
		out.map((b) => [b.week, b.distance_m, b.partialFrom]),
		[
			['2024', 6000, '26 Dec'],
			['2025', 0, null],
			['2026', 7000, null],
		],
	);
});

test('the chart ends at the current period, run or no run', () => {
	const runs = [run(2025, 10, 3, 5000)];
	const now = new Date(2026, 0, 1, 0, 0);
	assert.deepEqual(
		bucketPeriodMileage(runs, 'monthly', null, now, 'en-GB').map((b) => [b.week, b.distance_m]),
		[
			['Oct 2025', 5000],
			['Nov 2025', 0],
			['Dec 2025', 0],
			['Jan 2026', 0],
		],
	);
	assert.deepEqual(
		bucketPeriodMileage(runs, 'yearly', null, now, 'en-GB').map((b) => [b.week, b.distance_m]),
		[
			['2025', 5000],
			['2026', 0],
		],
	);
});

test('nothing is drawn before the first run', () => {
	const out = bucketPeriodMileage([run(2026, 12, 2, 5000)], 'monthly', COVERED_FROM, NOW, 'en-GB');
	assert.deepEqual(out.map((b) => b.week), ['Dec 2026']);
});

test('a full window is 25 months, each named once', () => {
	const out = bucketPeriodMileage([run(2024, 12, 27, 5000)], 'monthly', COVERED_FROM, NOW, 'en-GB');
	assert.equal(out.length, 25);
	assert.equal(new Set(out.map((b) => b.week)).size, 25);
});

test('a run dated after the current period does not stretch the axis', () => {
	for (const view of ['monthly', 'yearly'] as const) {
		const out = bucketPeriodMileage([run(2026, 12, 2, 5000), run(2099, 1, 1, 9000)], view, null, NOW, 'en-GB');
		assert.deepEqual(out.map((b) => b.distance_m), [5000], view);
		assert.deepEqual(bucketPeriodMileage([run(2099, 1, 1, 9000)], view, null, NOW, 'en-GB'), [], view);
	}
});

test('no runs, no bars', () => {
	assert.deepEqual(bucketPeriodMileage([], 'monthly', COVERED_FROM, NOW, 'en-GB'), []);
	assert.deepEqual(bucketPeriodMileage([], 'yearly', COVERED_FROM, NOW, 'en-GB'), []);
});

test('the day the total starts is written in the reader\'s locale', () => {
	const out = bucketPeriodMileage([run(2024, 12, 28, 6000)], 'yearly', COVERED_FROM, NOW, 'ja');
	assert.equal(out[0].partialFrom, '12月26日');
});

test('the note under the chart counts the years the read goes back, in every locale', () => {
	assert.ok(
		Number.isInteger(DASHBOARD_RUNS_WINDOW_YEARS) && DASHBOARD_RUNS_WINDOW_YEARS >= 1,
		'dash.mileagePartialNote counts whole years: give it another unit for this window',
	);
	const note = (locale: Locale, years: number) =>
		interpolate(
			readCatalogue(join(LOCALES_DIR, `${locale}.ts`))['dash.mileagePartialNote'],
			{ years, period: '2024', date: 'DATE' },
			locale,
		);
	assert.equal(
		note('en', DASHBOARD_RUNS_WINDOW_YEARS),
		'This chart goes back 2 years, so 2024 is counted from DATE only.',
	);
	assert.match(note('en', 1), /goes back 1 year,/);
	for (const locale of SUPPORTED_LOCALES) {
		assert.match(note(locale, 3), /3/, locale);
		assert.doesNotMatch(note(locale, 3), /[{}#]/, locale);
		assert.match(note(locale, 3), /2024.*DATE|DATE.*2024/, locale);
		if (new Intl.PluralRules(locale).select(1) !== new Intl.PluralRules(locale).select(3)) {
			assert.notEqual(note(locale, 1).replace('1', ''), note(locale, 3).replace('3', ''), locale);
		}
	}
});
