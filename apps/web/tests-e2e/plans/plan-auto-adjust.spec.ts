import type { Browser, Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { readRow, readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import {
	MISSED_INTERVALS,
	MISSED_INTERVALS_EXPECTED,
	MISSED_INTERVALS_START,
	MISSED_LONG_EXPECTED,
	MISSED_LONG_START,
	STALE_RETRY_EXPECTED,
	SEED_WEEKS,
	SEED_WEEK_VOLUME_M,
	missedIntervalsWeek,
	missedLongRunWeek,
	PAUSE_RETURN_DAYS,
	PAUSE_RETURN_EXPECTED,
	PAUSE_RETURN_START,
	pauseReturnWeek,
	type SeedWorkout
} from '../fixtures/plan-auto-adjust-seed';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * The plan that adjusts itself (issue #1753). A Pro runner who opens a plan
 * with a missed long run gets the week adjusted once, a card saying what
 * changed and why, and Keep the original week, which puts it back for good.
 * `fixtures/plan-auto-adjust-seed.test.ts` runs the engine over the same seed,
 * so the change these tests read back is the one the engine returns.
 * A free runner's plan is not written: one line says what Pro would have
 * changed and links to the Pro page, and the missed-workout prompt stays.
 *
 * Each test mints its own runner, so no other plan or run shapes the week.
 */

/// A four-week build plan from `start` days from today, three sessions a
/// week on the days `week` gives (offsets inside the plan week).
async function seedPlan(
	userId: string,
	start: number,
	week: (index: number) => SeedWorkout[]
): Promise<{ planId: string; workoutIds: Map<string, string> }> {
	const admin = getAdminClient();
	const plan = await readRow(
		'the seeded plan',
		admin
			.from('training_plans')
			.insert({
				user_id: userId,
				name: 'e2e auto adjust',
				goal_event: 'distance_10k',
				goal_distance_m: 10000,
				start_date: browserDate(start),
				end_date: browserDate(start + 7 * SEED_WEEKS - 1),
				days_per_week: 3,
				status: 'active'
			})
			.select('id')
			.single()
	);
	const workoutIds = new Map<string, string>();
	for (let i = 0; i < SEED_WEEKS; i++) {
		const row = await readRow(
			`week ${i}`,
			admin
				.from('plan_weeks')
				.insert({ plan_id: plan.id, week_index: i, phase: 'build', target_volume_m: SEED_WEEK_VOLUME_M })
				.select('id')
				.single()
		);
		const inserted = await readRows(
			`week ${i} workouts`,
			admin
				.from('plan_workouts')
				.insert(
					week(i).map((w) => ({
						week_id: row.id,
						scheduled_date: browserDate(start + 7 * i + w.day),
						kind: w.kind,
						target_distance_m: w.metres,
						structure: w.steps ?? null,
						manually_completed: w.done ?? false
					}))
				)
				.select('id, scheduled_date')
		);
		for (const w of inserted) workoutIds.set(w.scheduled_date, w.id);
	}
	return { planId: plan.id, workoutIds };
}

/// The day a seeded workout of the missed-long-run plan falls on.
function seedDay(at: { week: number; day: number }): string {
	return browserDate(MISSED_LONG_START + 7 * at.week + at.day);
}

/// The plan of a runner who resumed it today after a pause.
async function seedPauseReturn(userId: string) {
	const seeded = await seedPlan(userId, PAUSE_RETURN_START, pauseReturnWeek);
	const { error } = await getAdminClient()
		.from('training_plans')
		.update({
			last_pause_started_at: `${browserDate(-PAUSE_RETURN_DAYS)}T00:00:00Z`,
			last_pause_ended_at: `${browserDate(0)}T00:00:00Z`
		})
		.eq('id', seeded.planId);
	if (error) throw error;
	return seeded;
}

async function makePro(userId: string): Promise<void> {
	const { error } = await getAdminClient()
		.from('user_profiles')
		.update({ subscription_tier: 'pro' })
		.eq('id', userId);
	if (error) throw error;
}

async function adjustments(planId: string) {
	return readRows(
		'the plan adjustments',
		getAdminClient()
			.from('plan_adjustments')
			.select('id, trigger, week_index, reverted_at')
			.eq('plan_id', planId)
			.order('created_at')
	);
}

async function workout(id: string) {
	return readRow(
		'the workout',
		getAdminClient()
			.from('plan_workouts')
			.select('scheduled_date, kind, target_distance_m')
			.eq('id', id)
			.single()
	);
}

async function openAs(browser: Browser, runner: SagaUser, path: string): Promise<Page> {
	const ctx = await browser.newContext({ storageState: runner.storageStatePath });
	const page = await ctx.newPage();
	await page.goto(path);
	return page;
}

test.describe('a plan that adjusts itself', () => {
	let runner: SagaUser;
	test.beforeEach(async () => {
		[runner] = await createSagaUsers(1, { displayNames: ['Adjust Runner'] });
	});
	test.afterEach(async () => {
		await deleteSagaUsers([runner]);
	});

	test('the card says what changed and Keep the original week puts it back', async ({ browser }) => {
		const { planId, workoutIds } = await seedPlan(runner.id, 0, () => [
			{ day: 1, kind: 'easy', metres: 6000 },
			{ day: 3, kind: 'easy', metres: 5000 },
			{ day: 5, kind: 'long', metres: 12000 }
		]);
		const changedId = workoutIds.get(browserDate(3));
		if (!changedId) throw new Error('the seeded workout is missing');
		const admin = getAdminClient();
		const { error } = await admin.from('plan_adjustments').insert({
			plan_id: planId,
			user_id: runner.id,
			trigger: 'missed_session',
			week_index: 0,
			occurrence_key: 'e2e-seeded',
			changes: [
				{
					workout_id: changedId,
					reason: 'drop_key_session',
					before: { scheduled_date: browserDate(3), kind: 'tempo', target_distance_m: 8000 },
					after: { scheduled_date: browserDate(3), kind: 'easy', target_distance_m: 5000 },
					restore: {
						target_duration_seconds: null,
						structure: null,
						pace_zone: null,
						target_pace_sec_per_km: null,
						target_pace_end_sec_per_km: null,
						target_pace_tolerance_sec: null,
						target_hr_min_bpm: null,
						target_hr_max_bpm: null,
						target_rpe_min: null,
						target_rpe_max: null
					}
				}
			]
		});
		if (error) throw error;

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByRole('heading', { name: 'Your plan changed' })).toBeVisible();
		await expect(card.getByTestId('plan-adjust-why')).toHaveText(
			'You missed a key session, so we moved it to an easy day.'
		);
		const lines = card.getByTestId('plan-adjust-line');
		await expect(lines).toHaveCount(1);
		await expect(lines.first()).toContainText(/8(\.0)? km/);
		await expect(lines.first()).toContainText(/5(\.0)? km/);
		await expect(lines.first()).toContainText('becomes');

		const keep = card.getByRole('button', { name: 'Keep the original week' });
		await keep.focus();
		await page.keyboard.press('Enter');
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		await expect(card).toHaveCount(0);

		expect(await workout(changedId)).toEqual({
			scheduled_date: browserDate(3),
			kind: 'tempo',
			target_distance_m: 8000
		});
		const rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].reverted_at).not.toBeNull();

		await page.reload();
		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		expect(await adjustments(planId)).toHaveLength(1);
	});

	test('a Pro runner who missed a long run gets the week adjusted once and can keep the original', async ({
		browser
	}) => {
		await makePro(runner.id);
		const { planId, workoutIds } = await seedPlan(runner.id, MISSED_LONG_START, missedLongRunWeek);
		const longId = workoutIds.get(seedDay(MISSED_LONG_EXPECTED.long));
		const easyId = workoutIds.get(seedDay(MISSED_LONG_EXPECTED.easy));
		if (!longId || !easyId) throw new Error('a seeded workout is missing');
		const before = await readRows(
			'the plan workouts',
			getAdminClient()
				.from('plan_workouts')
				.select('id, scheduled_date, kind, target_distance_m, plan_weeks!inner(plan_id)')
				.eq('plan_weeks.plan_id', planId)
				.order('id')
		);

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-adjust-why')).toHaveText(
			'You missed a long run, so we made your next long run longer and your easy runs shorter.'
		);
		const lines = card.getByTestId('plan-adjust-line');
		await expect(lines).toHaveCount(2);
		await expect(lines.nth(0)).toContainText(/6(\.0)? km/);
		await expect(lines.nth(0)).toContainText(/4\.2 km/);
		await expect(lines.nth(1)).toContainText(/12(\.0)? km/);
		await expect(lines.nth(1)).toContainText(/13\.8 km/);
		await expect(page.getByTestId('missed-prompt')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-pro-line')).toHaveCount(0);

		let rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].trigger).toBe(MISSED_LONG_EXPECTED.trigger);
		expect(rows[0].week_index).toBe(MISSED_LONG_EXPECTED.weekIndex);
		expect(rows[0].reverted_at).toBeNull();
		expect((await workout(longId)).target_distance_m).toBe(MISSED_LONG_EXPECTED.long.after);
		expect((await workout(easyId)).target_distance_m).toBe(MISSED_LONG_EXPECTED.easy.after);

		await page.reload();
		await expect(page.getByTestId('plan-adjust-card')).toBeVisible({ timeout: 10_000 });
		expect(await adjustments(planId)).toHaveLength(1);

		await page.getByTestId('plan-adjust-keep').click();
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);

		const after = await readRows(
			'the plan workouts',
			getAdminClient()
				.from('plan_workouts')
				.select('id, scheduled_date, kind, target_distance_m, plan_weeks!inner(plan_id)')
				.eq('plan_weeks.plan_id', planId)
				.order('id')
		);
		expect(after.map((w) => [w.id, w.scheduled_date, w.kind, w.target_distance_m])).toEqual(
			before.map((w) => [w.id, w.scheduled_date, w.kind, w.target_distance_m])
		);

		await page.reload();
		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].reverted_at).not.toBeNull();
	});

	test('missed intervals move to a shorter day with fewer repeats, and go back whole', async ({ browser }) => {
		await makePro(runner.id);
		const { planId, workoutIds } = await seedPlan(runner.id, MISSED_INTERVALS_START, missedIntervalsWeek);
		const dayId = workoutIds.get(browserDate(0));
		if (!dayId) throw new Error('the seeded workout is missing');
		const stored = () =>
			readRow(
				'the day',
				getAdminClient()
					.from('plan_workouts')
					.select('kind, target_distance_m, structure')
					.eq('id', dayId)
					.single()
			);
		const before = await stored();

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const line = page.getByTestId('plan-adjust-line');
		await expect(line).toHaveCount(1, { timeout: 10_000 });
		await expect(line).toContainText(/8(\.0)? km/);
		await expect(line).toContainText(/7\.2 km/);
		expect(await stored()).toEqual({
			kind: 'interval',
			target_distance_m: MISSED_INTERVALS_EXPECTED.after,
			structure: {
				...MISSED_INTERVALS,
				repeats: { ...MISSED_INTERVALS.repeats, count: MISSED_INTERVALS_EXPECTED.repeats }
			}
		});

		await page.getByTestId('plan-adjust-keep').click();
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		expect(await stored()).toEqual(before);
	});

	test('the week back from a pause keeps the intervals that fit, and goes back whole', async ({ browser }) => {
		await makePro(runner.id);
		const { planId, workoutIds } = await seedPauseReturn(runner.id);
		const ids = PAUSE_RETURN_EXPECTED.map((e) => workoutIds.get(browserDate(e.day)) ?? '');
		const stored = async () => {
			const rows = await readRows(
				'the week back',
				getAdminClient().from('plan_workouts').select('id, kind, target_distance_m, structure').in('id', ids)
			);
			return ids.map((id) => rows.find((r) => r.id === id));
		};
		const before = await stored();

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-adjust-why')).toHaveText(
			'You are back from a break, so we made your first week back lighter.'
		);
		const lines = card.getByTestId('plan-adjust-line');
		await expect(lines).toHaveCount(3);
		await expect(lines.nth(0)).toContainText(/10(\.0)? km/);
		await expect(lines.nth(0)).toContainText(/7\.2 km/);
		await expect(lines.nth(1).locator('.plan-adjust-after')).toContainText(/Easy.*4\.2 km/);

		const after = await stored();
		expect(
			after.map((w) => [
				w?.kind,
				w?.target_distance_m,
				(w?.structure as { repeats?: { count: number } } | null)?.repeats?.count ?? null
			])
		).toEqual(PAUSE_RETURN_EXPECTED.map((e) => [e.kind, e.metres, e.repeats]));

		await page.getByTestId('plan-adjust-keep').click();
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		expect(await stored()).toEqual(before);
	});

	test('a free runner back from a pause reads the same change and nothing is written', async ({ browser }) => {
		const { planId } = await seedPauseReturn(runner.id);
		const page = await openAs(browser, runner, `/plans/${planId}`);
		const line = page.getByTestId('plan-adjust-pro-line');
		await expect(line).toContainText(/10(\.0)? km to .*7\.2 km, and 2 more runs\./, { timeout: 10_000 });
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		expect(await adjustments(planId)).toHaveLength(0);
	});

	test('a check that fails says so, leaves the plan usable, and Try again adjusts it', async ({
		browser,
		mockRoute
	}) => {
		await makePro(runner.id);
		const { planId } = await seedPlan(runner.id, MISSED_LONG_START, missedLongRunWeek);
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		let down = true;
		await mockRoute(page, '**/rest/v1/plan_adjustments?*', async (route) => {
			if (down) await route.fulfill({ status: 500, json: { code: 'XX000', message: 'down' } });
			else await route.continue();
		});
		await page.goto(`/plans/${planId}`);

		const failed = page.getByTestId('plan-adjust-failed');
		await expect(failed).toContainText("Couldn't check your plan for changes.", { timeout: 15_000 });
		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		expect(await adjustments(planId)).toHaveLength(0);

		down = false;
		await failed.getByRole('button', { name: 'Try again' }).click();
		await expect(page.getByTestId('plan-adjust-card')).toBeVisible({ timeout: 10_000 });
		await expect(failed).toHaveCount(0);
		expect(await adjustments(planId)).toHaveLength(1);
	});

	test('a plan changed elsewhere between the read and the apply is read again and adjusted once', async ({
		browser,
		mockRoute
	}) => {
		await makePro(runner.id);
		const { planId, workoutIds } = await seedPlan(runner.id, MISSED_LONG_START, missedLongRunWeek);
		const longId = workoutIds.get(seedDay(MISSED_LONG_EXPECTED.long));
		const easyId = workoutIds.get(seedDay(MISSED_LONG_EXPECTED.easy));
		if (!longId || !easyId) throw new Error('a seeded workout is missing');

		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		// The first apply is held while the long run it names changes on the
		// server, as another device would change it, so the server answers
		// PADJ3; every later apply goes straight through.
		const statuses: number[] = [];
		let applies = 0;
		await mockRoute(page, '**/rest/v1/rpc/apply_plan_adjustment', async (route) => {
			applies++;
			if (applies === 1) {
				const { error } = await getAdminClient()
					.from('plan_workouts')
					.update({ target_distance_m: STALE_RETRY_EXPECTED.longChangedTo })
					.eq('id', longId);
				if (error) throw error;
			}
			const response = await route.fetch();
			statuses.push(response.status());
			await route.fulfill({ response });
		});
		await page.goto(`/plans/${planId}`);

		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('plan-adjust-failed')).toHaveCount(0);
		const lines = card.getByTestId('plan-adjust-line');
		await expect(lines).toHaveCount(2);
		await expect(lines.nth(0)).toContainText(/4\.5 km/);
		await expect(lines.nth(1)).toContainText(/12\.5 km/);
		await expect(lines.nth(1)).toContainText(/14(\.0)? km/);

		expect(applies).toBe(2);
		expect(statuses[0]).toBeGreaterThanOrEqual(400);
		expect(statuses[1]).toBe(200);
		expect(await adjustments(planId)).toHaveLength(1);
		expect((await workout(longId)).target_distance_m).toBe(STALE_RETRY_EXPECTED.longAfter);
		expect((await workout(easyId)).target_distance_m).toBe(STALE_RETRY_EXPECTED.easyAfter);
	});

	test('a change the server rules refuse is asked once, says nothing and leaves the plan as it was', async ({
		browser,
		mockRoute
	}) => {
		await makePro(runner.id);
		const { planId, workoutIds } = await seedPlan(runner.id, MISSED_LONG_START, missedLongRunWeek);
		const longId = workoutIds.get(seedDay(MISSED_LONG_EXPECTED.long));
		if (!longId) throw new Error('a seeded workout is missing');
		const before = await workout(longId);

		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		let applies = 0;
		await mockRoute(page, '**/rest/v1/rpc/apply_plan_adjustment', async (route) => {
			applies++;
			await route.fulfill({
				status: 400,
				json: { code: '22023', message: 'apply_plan_adjustment: the changes add distance', details: null, hint: null }
			});
		});
		const refused = page.waitForEvent('console', (m) =>
			m.text().includes('plan adjust: the server refused the change')
		);
		await page.goto(`/plans/${planId}`);
		await refused;

		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-failed')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-pro-line')).toHaveCount(0);
		expect(applies).toBe(1);
		expect(await adjustments(planId)).toHaveLength(0);
		expect(await workout(longId)).toEqual(before);
	});

	test('a free runner keeps the plan and reads what Pro would have changed', async ({ browser }) => {
		const { planId } = await seedPlan(runner.id, MISSED_LONG_START, missedLongRunWeek);

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const line = page.getByTestId('plan-adjust-pro-line');
		await expect(line).toBeVisible({ timeout: 10_000 });
		await expect(line).toContainText('With Pro, your plan would have changed');
		await expect(line).toContainText(/12(\.0)? km to .*13\.8 km, and 1 more run\./);
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		await expect(page.getByTestId('missed-prompt')).toBeVisible();
		expect(await adjustments(planId)).toHaveLength(0);

		await line.getByTestId('pro-upsell-link').click();
		await expect(page).toHaveURL(/\/settings\/upgrade/);
		expect(await adjustments(planId)).toHaveLength(0);
	});
});
