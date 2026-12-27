import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { browserDate, noonOnBrowserDay } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import type { MockRoute } from '../fixtures/mock-route';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { USER_A } from '../fixtures/users';

/**
 * /nutrition and /nutrition/targets: a failed read of the day's runs or lifts
 * is "exercise unknown", never "no exercise" (decisions § 3322).
 *
 * Both pages add the day's exercise to the eat-to goal. They used to read it
 * through readers that answer a failure with an empty list, so an outage on
 * `runs` or `gym_workouts` showed the lower, no-exercise goal with nothing to
 * tell it from a rest day. Each spec fails both windowed reads, asserts the
 * page says so and offers a retry, then lets the reads through and retries.
 *
 * USER_A is seeded with body metrics, so the targets derivation renders.
 */

/// Fails the day-window reads of `runs` and `gym_workouts` while `failing` is
/// set. Only a read bounded on both sides of `started_at` is the page's day
/// read; every other read of either table passes through.
async function failDayExerciseReads(page: Page, mockRoute: MockRoute) {
	const state = { failing: true };
	for (const table of ['runs', 'gym_workouts']) {
		await mockRoute(page, `**/rest/v1/${table}**`, async (route) => {
			const url = route.request().url();
			const isDayWindow = url.includes('started_at=gte.') && url.includes('started_at=lt.');
			if (state.failing && route.request().method() === 'GET' && isDayWindow) {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: `simulated ${table} failure` }),
				});
				return;
			}
			await route.fallback();
		});
	}
	return state;
}

test.describe('nutrition: a failed read of the day exercise', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('/nutrition says so beside the goal, keeps the diary, and retries', async ({
		page,
		mockRoute,
	}) => {
		const reads = await failDayExerciseReads(page, mockRoute);

		await page.goto('/nutrition');

		const notice = page.getByTestId('exercise-load-failed');
		await expect(notice).toBeVisible({ timeout: 10_000 });
		await expect(notice).toContainText("Couldn't load this day's workouts");
		// The diary itself loaded: this is not the page-level failure.
		await expect(page.getByTestId('nutrition-load-error')).toHaveCount(0);
		await expect(page.getByTestId('macro-rings')).toBeVisible();
		// No "base + exercise" line is drawn from a read that never answered.
		await expect(page.getByTestId('goal-breakdown')).toHaveCount(0);

		reads.failing = false;
		await page.getByTestId('exercise-retry').click();
		await expect(notice).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByTestId('macro-rings')).toBeVisible();
	});

	test('/nutrition/targets shows the add-on and the total as unknown, and retries', async ({
		page,
		mockRoute,
	}) => {
		const reads = await failDayExerciseReads(page, mockRoute);

		await page.goto('/nutrition/targets');

		const notice = page.getByTestId('exercise-load-failed');
		await expect(notice).toBeVisible({ timeout: 10_000 });
		await expect(notice).toContainText("Couldn't load this day's workouts");
		await expect(page.getByTestId('targets-load-error')).toHaveCount(0);

		const goal = page.getByTestId('targets-goal');
		await expect(goal).toBeVisible();
		await expect(goal).toContainText('Base goal');
		await expect(page.getByTestId('targets-exercise-unknown')).toContainText('Unknown');
		await expect(page.getByTestId('targets-total-unknown')).toHaveText('Unknown');

		reads.failing = false;
		await page.getByTestId('exercise-retry').click();
		await expect(notice).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByTestId('targets-total-unknown')).toHaveCount(0);
		await expect(goal.locator('.goal-total')).toContainText('kcal');
	});
});

/**
 * A followed plan with its own training-day targets: with the day's workouts
 * unread the page cannot tell which calorie and carb figure is the day's, so
 * it draws neither and scores nothing. Protein and fat, which the plan does
 * not change on a training day, stay. Seeded as plan-day-adherence.spec.ts
 * seeds its follower, on a day that holds a lift.
 */
test.describe('nutrition: a failed read of the day exercise under a plan', () => {
	let user: SagaUser;

	test.beforeAll(async () => {
		[user] = await createSagaUsers(1, { healthConsent: true, displayNames: ['Plan Unread'] });
		const admin = getAdminClient();
		const { data: plan, error } = await admin
			.from('nutrition_plans')
			.insert({
				author_id: user.id,
				title: 'E2E Unread Workouts Plan',
				target_calories: 2000,
				target_protein_g: 150,
				target_carbs_g: 200,
				target_fat_g: 70,
				training_calories: 2600,
				training_carbs_g: 300,
			})
			.select('id')
			.single();
		if (error || !plan) throw new Error(`seed plan failed: ${error?.message}`);
		const { error: aErr } = await admin.from('nutrition_plan_assignments').insert({
			plan_id: plan.id,
			client_id: user.id,
			assigned_by: user.id,
			start_date: browserDate(-3),
		});
		if (aErr) throw new Error(`seed assignment failed: ${aErr.message}`);
		const { error: fErr } = await admin.from('food_log').insert({
			user_id: user.id,
			started_at: noonOnBrowserDay(-1),
			item_name: 'E2E unread training day',
			calories: 2500,
			protein_g: 160,
			carbs_g: 290,
			fat_g: 70,
			meal_slot: 'lunch',
		});
		if (fErr) throw new Error(`seed food failed: ${fErr.message}`);
		const { error: gErr } = await admin
			.from('gym_workouts')
			.insert({ user_id: user.id, started_at: noonOnBrowserDay(-1), title: 'E2E lift', duration_s: 1800 });
		if (gErr) throw new Error(`seed gym failed: ${gErr.message}`);
	});

	test.afterAll(async () => {
		await deleteSagaUsers([user]);
	});

	test('calories and carbs have no target and the day is not scored until the read succeeds', async ({
		browser,
		mockRoute,
	}) => {
		const ctx = await browser.newContext({ storageState: user.storageStatePath });
		const page = await ctx.newPage();
		try {
			const reads = await failDayExerciseReads(page, mockRoute);

			await page.goto(`/nutrition?date=${browserDate(-1)}`);

			const rings = page.getByTestId('macro-rings');
			await expect(page.getByTestId('exercise-load-failed')).toBeVisible({ timeout: 10_000 });
			await expect(page.getByTestId('plan-following')).toContainText('E2E Unread Workouts Plan');
			// Neither the rest-day nor the training-day figure is drawn.
			await expect(rings).not.toContainText('/ 2000');
			await expect(rings).not.toContainText('/ 2600');
			await expect(rings).not.toContainText('/ 200');
			await expect(rings).not.toContainText('/ 300');
			await expect(rings).toContainText('/ 150');
			await expect(rings).toContainText('/ 70');
			await expect(page.getByTestId('calorie-budget')).toHaveCount(0);
			await expect(page.getByTestId('plan-adherence')).toHaveCount(0);
			await expect(page.getByTestId('plan-training-day')).toHaveCount(0);

			reads.failing = false;
			await page.getByTestId('exercise-retry').click();
			await expect(page.getByTestId('exercise-load-failed')).toHaveCount(0, { timeout: 10_000 });
			await expect(rings).toContainText('2500 / 2600 kcal');
			await expect(page.getByTestId('plan-training-day')).toBeVisible();
			await expect(page.getByTestId('plan-adherence-verdict')).toHaveAttribute('data-verdict', 'on_target');
		} finally {
			await ctx.close();
		}
	});
});
