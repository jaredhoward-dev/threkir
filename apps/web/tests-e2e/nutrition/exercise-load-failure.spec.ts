import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import type { MockRoute } from '../fixtures/mock-route';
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
