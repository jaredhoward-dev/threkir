import { expect, test } from '../fixtures/test';

import { browserYear } from '../fixtures/dates';
import { USER_A } from '../fixtures/users';

/**
 * A recap is totals and streaks over the whole history, so a read that failed
 * part-way must not draw one from the runs it did reach, nor the "no runs yet"
 * card. The year and the month share the read.
 */
test.describe('/recap — a failed run read is not a smaller year', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const path of [`/recap/${browserYear()}`, `/recap/${browserYear()}/1`]) {
		test(`${path} says so and offers a retry that works`, async ({ page }) => {
			let failing = true;
			await page.route('**/rest/v1/runs?*', async (route) => {
				if (!failing || route.request().method() !== 'GET') return route.fallback();
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated recap run read failure' }),
				});
			});

			await page.goto(path);
			const banner = page.getByTestId('recap-load-error');
			await expect(banner).toBeVisible({ timeout: 15_000 });
			await expect(banner).toHaveAttribute('role', 'alert');

			failing = false;
			await page.getByTestId('recap-load-retry').click();
			await expect(banner).toHaveCount(0, { timeout: 15_000 });
		});
	}
});
