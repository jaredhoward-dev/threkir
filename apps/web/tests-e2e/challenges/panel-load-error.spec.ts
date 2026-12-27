import { expect, test } from '../fixtures/test';

import { USER_B } from '../fixtures/users';

/**
 * ChallengesPanel (/dashboard/progress) — a failed my_active_challenges fetch must
 * surface a distinct error, NOT silently coerce to the self-hiding
 * "not in any challenge" state.
 *
 * Before the fix the panel did `.catch(() => { challenges = []; })`, so a
 * real failure rendered nothing — identical to a genuinely un-joined user.
 * The component now tracks `loadError` and shows an alert with a retry.
 */

test.describe('ChallengesPanel — load failure', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('a failed my_active_challenges fetch shows the error strip with a retry', async ({
		page
	}) => {
		await page.route('**/rest/v1/rpc/my_active_challenges*', async (route) => {
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated my_active_challenges failure' })
			});
		});

		await page.goto('/dashboard/progress');

		const strip = page.locator('section.challenges-strip', { hasText: "Couldn't load challenges." });
		await expect(strip).toBeVisible({ timeout: 10_000 });
		await expect(strip.getByRole('button', { name: 'Retry' })).toBeVisible();
	});

	test('a retry that finds no challenge lands on a heading in view, not at the top of the page', async ({
		page,
		mockRoute
	}) => {
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/my_active_challenges*', (route) =>
			route.fulfill({
				status: fail ? 500 : 200,
				contentType: 'application/json',
				body: fail ? JSON.stringify({ message: 'simulated my_active_challenges failure' }) : '[]'
			})
		);
		await page.goto('/dashboard/progress');
		const retry = page.getByTestId('my-challenges-retry');
		await expect(retry).toBeVisible({ timeout: 10_000 });

		fail = false;
		await retry.press('Enter');

		await expect(page.locator('section.challenges-strip')).toHaveCount(0, { timeout: 10_000 });
		await expect(page.locator('#main-content :is(h1, h2, h3, h4):focus')).toBeInViewport();
	});
});
