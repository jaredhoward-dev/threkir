// Source-grep guards on the /dashboard mount sequence. Run with
// `npx tsx --test apps/web/src/lib/core/dashboard_load.test.ts`.
//
// The mount is a Svelte onMount that issues ~15 Supabase reads; it can't be
// unit-tested without a stack. Pin the shape in the source instead, the same
// way coach/context.test.ts pins its no-duplicate-get_my_profile invariant.
//
// The dashboard is the app's highest-traffic page. It used to run six serial
// stages after its opening batch, two of which re-read something an earlier
// stage had already fetched: `loadSettings` (two selects) and `get_my_profile`
// (one) were each called twice. The reads have no dependency on each other, so
// they belong in the opening batch.
//
// The dependency that IS real: `loadTodaysNutrition` reads `runs` and
// `gymWorkouts`, and the fitness-snapshot write reads `runs`. Both must stay
// downstream of the batch that fills them.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const SRC = readFileSync(
	resolve(import.meta.dirname, '../../routes/dashboard/DashboardView.svelte'),
	'utf8',
);

/** Occurrences of `re` in the dashboard source. */
function count(re: RegExp): number {
	return SRC.match(new RegExp(re.source, re.flags.includes('g') ? re.flags : re.flags + 'g'))
		?.length ?? 0;
}

test('dashboard: get_my_profile is read once per mount', () => {
	assert.equal(
		count(/rpc\(\s*['"]get_my_profile['"]/),
		1,
		'the age-grade column and the nutrition targets share one self-read',
	);
});

test('dashboard: loadSettings is called once per mount', () => {
	assert.equal(
		count(/\bloadSettings\(/),
		1,
		'loadTodaysNutrition takes the settings the mount already loaded',
	);
});

test('dashboard: loadTodaysNutrition is handed the settings and takes the profile already read', () => {
	assert.match(SRC, /async function loadTodaysNutrition\(settings: LoadedSettings \| null\)/);
	assert.match(SRC, /heightCm: viewerProfile\?\.height_cm/);
});

test('dashboard: the reads with no dependency all share one batch', () => {
	// The opening Promise.all — everything from the runs read through the
	// profile read. A refactor that pulls one back out into its own await
	// costs a serial round trip on every dashboard load.
	const batch = SRC.match(/\]\s*=\s*await Promise\.all\(\[([\s\S]*?)\n\t\t\]\);/);
	assert.ok(batch, 'the mount must open with one Promise.all batch');
	for (const call of [
		'fetchRunsForDashboard(',
		"loadCard('totals'",
		'fetchActivePlanOverview(',
		'loadSettings(',
		'loadGym(',
		"loadCard('records'",
		"loadCard('event'",
		"loadCard('trend'",
		"loadCard('profile'",
	]) {
		assert.ok(batch![1].includes(call), `${call}) belongs in the opening batch`);
	}
});

test('dashboard: every additive read in the batch is individually guarded', () => {
	// A rejection anywhere in a Promise.all rejects the whole batch. The
	// settings / gym / profile reads are additive — a blip in one must not
	// take the run-derived cards down with it, which is what the per-read
	// try/catch blocks used to guarantee.
	const batch = SRC.match(/\]\s*=\s*await Promise\.all\(\[([\s\S]*?)\n\t\t\]\);/);
	assert.match(batch![1], /loadSettings\(uid\)\.catch\(/);
	assert.match(SRC, /async function loadGym\(\)[\s\S]*?\n\t\t\} catch \(e\) \{/);
	assert.match(SRC, /async function loadCard\([\s\S]*?catch \(e\) \{[\s\S]{0,90}cardFailed\[card\] = true;/);
});

test('dashboard: the runs-dependent work stays downstream of the batch', () => {
	const batchEnd = SRC.indexOf('] = await Promise.all([');
	assert.ok(batchEnd > 0);
	const nutrition = SRC.indexOf('loadTodaysNutrition(settingsRead)');
	const snapshot = SRC.indexOf('insertFitnessSnapshot(computeSnapshot(runs))');
	const runsAssign = SRC.indexOf('runs = runsRead.runs');
	assert.ok(runsAssign > batchEnd, 'runs is assigned from the batch');
	// loadTodaysNutrition filters `runs` and `gymWorkouts` by today; the
	// snapshot is computed from `runs`. Both must follow those assignments.
	// `loadGym` fills gymWorkouts inside the batch (pinned above).
	assert.ok(nutrition > runsAssign, 'loadTodaysNutrition reads runs — it must run after it');
	assert.ok(snapshot > runsAssign, 'the fitness snapshot is computed from runs');
});

test('dashboard: the weekly mileage chart is derived from the week_start_day it renders beside', () => {
	// The chart used to be FETCHED in the opening batch with the page's
	// `weekStartDay` as an argument. `weekStartDay` is filled by
	// `applyDashboardSettings` from the settings read in that same batch, so
	// the argument was always the 'monday' default: a Sunday-first runner's
	// tile said 22.50 km this week and the chart beside it said 7.50 km. A
	// derived chart re-buckets when the preference lands, and reads the same
	// source-filtered runs the tile does.
	assert.equal(count(/\bfetchWeeklyMileage\(/), 0, 'the weekly chart is not a separate read');
	assert.match(
		SRC,
		/let weeklyMileage = \$derived\(\s*bucketWeeklyMileage\(filteredRuns, 12, [^,]+, weekStartDay, now\)/,
	);
	// The page computes no week window of its own any more: the This Week
	// tile left the grid (§ 2283), and the week lead and the weekly summary
	// take theirs from weekStartLocal, which week_start_guard.test.ts pins.
	assert.doesNotMatch(SRC, /\bweekStartLocal\(/);
});

test('dashboard: a failed plan read shows a load error, not the create-a-plan promo', () => {
	// planOverviewFor used to drop the Supabase error, so a failed read came
	// back as "no plan" and the dashboard offered to create one over a plan
	// that exists. The read now reports the error and the plan slot says so.
	const data = readFileSync(resolve(import.meta.dirname, 'data.ts'), 'utf8');
	const reader = data.slice(data.indexOf('async function planOverviewFor('));
	const body = reader.slice(0, reader.indexOf('\n}\n'));
	assert.match(body, /error: rowsErr \} = await supabase/);
	assert.match(body, /if \(rowsErr\) return \{ overview: null, error: dbError\(rowsErr\) \}/);
	assert.match(body, /if \(planErr\) return \{ overview: null, error: planErr \}/);
	assert.match(SRC, /planLoadError = planRead\.error/);
	const errorBranch = SRC.indexOf('{:else if planLoadError}');
	const promoBranch = SRC.indexOf('{:else if !planOverview}');
	assert.ok(errorBranch > 0 && errorBranch < promoBranch, 'the error branch must precede the promo');
});

test('dashboard: a failed gym or food read is said on screen, not drawn as nothing logged', () => {
	// `fetchGymSetHistory` and `fetchFoodLog` answered [] on an error, so the
	// load curve lost its lifts and today's food card went, with no word
	// (decisions § 3230). The readers that hid it are gone.
	const data = readFileSync(resolve(import.meta.dirname, 'data.ts'), 'utf8');
	assert.doesNotMatch(data, /export async function (fetchGymSetHistory|fetchFoodLog)\(/);
	const gym = SRC.slice(SRC.indexOf('async function loadGym()'));
	assert.match(gym, /gymWorkoutsFailed = workouts\.error !== null/);
	assert.match(gym, /gymSetsFailed = sets\.error !== null/);
	assert.match(SRC, /foodFailed = food\.error !== null/);
	assert.equal(count(/\{@render gymReadFailed\(\)\}/), 2, 'both Today and Progress read the gym');
	assert.match(SRC, /'dash-food-load-error'/);
	// A failed read is not an empty account.
	assert.match(SRC, /let isNewAccount = \$derived\([^;]*!gymWorkoutsFailed\)/);
	// An exercise count needs the sets.
	assert.equal(count(/\{#if !gymSetsFailed\}/), 2);
});

test('dashboard: a failed run count does not turn a runner with runs into a new account', () => {
	// A runner whose runs are all older than the loaded window has only the
	// count to say they exist (decisions § 3441).
	assert.match(SRC, /let runsAtLeast = \$derived\(Math\.max\(allTimeStats\?\.totalRuns \?\? 0, runs\.length\)\);/);
	assert.match(SRC, /let hasRuns = \$derived\(runsAtLeast > 0\);/);
	assert.match(SRC, /let isNewAccount = \$derived\(!hasRuns && allTimeStats !== null && /);
	assert.equal(count(/\{@render readFailed\(m\('runs\.loadFailed'\), \(\) => loadCard\('totals'\)/), 2, 'Today and Progress');
	const cards = SRC.slice(SRC.indexOf('<div class="stat-grid">'));
	assert.match(cards, /^<div class="stat-grid">\s*\{#if allTimeStats\}/, 'no total is drawn before one is read');
});

test('dashboard: a failed profile read is told under the food rings, and Retry reads it again', () => {
	assert.match(SRC, /rpc\('get_my_profile'[^;]*;\s*if \(error\) throw dbError\(error\);/);
	assert.match(SRC, /if \(cardFailed\.profile\) \{\s*nutritionTargets = null;\s*return;/);
	assert.match(
		SRC,
		/async function retryBody\(\)[^{]*\{\s*if \(cardFailed\.profile\) await loadCard\('profile'\);\s*await loadTodaysNutrition\(/,
	);
});

test('dashboard: a record is graded by the activity that set it, and none is missed for one that takes no grade', () => {
	const grade = SRC.slice(SRC.indexOf('function ageGradeForPr('), SRC.indexOf('let prAgeGrades'));
	assert.match(grade, /if \(!recordTakesAgeGrade\(pr\.activityType\)\) return null;/);
	assert.match(grade, /activityType: pr\.activityType,/);
	assert.match(SRC, /pr\.key in PR_KEY_DISTANCE_M && recordTakesAgeGrade\(pr\.activityType\)/);
});
