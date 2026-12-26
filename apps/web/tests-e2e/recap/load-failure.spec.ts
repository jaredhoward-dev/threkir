import { expect, test } from '../fixtures/test';

import { browserYear } from '../fixtures/dates';
import { deleteRun, insertRun } from '../fixtures/simulate';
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
			await expect(page.getByRole('heading', { level: 1 })).toBeFocused();
		});
	}

	test('a photo count that could not be read is not a 0, is not published, and can be retried', async ({ page, mockRoute }) => {
		const runId = await insertRun({ user_id: USER_A.id, duration_s: 1800, distance_m: 5000 });
		try {
			let failing = true;
			await page.route('**/rest/v1/run_photos?*', async (route) => {
				if (!failing) return route.fallback();
				await route.fulfill({ status: 500, body: '' });
			});
			await mockRoute(page, '**/rest/v1/public_recaps*', (route) => route.abort(), {
				neverFires: 'a recap with an unread count is not published',
			});

			await page.goto(`/recap/${browserYear()}`);
			// One card, not two: the records count beside it did load.
			const card = page.getByTestId('recap-count-error');
			await expect(card).toHaveCount(1, { timeout: 15_000 });
			await expect(card).toContainText('Photos');
			await expect(card).toContainText('—');

			await page.getByRole('button', { name: 'Publish & copy link' }).click();
			await expect(page.getByText("Couldn't publish the recap. Try again.")).toBeVisible();

			failing = false;
			await card.getByRole('button', { name: 'Retry' }).click();
			await expect(card).toHaveCount(0);
			await expect(page.locator('#recap-photos-card')).toBeFocused();
		} finally {
			await deleteRun(runId);
		}
	});
});
