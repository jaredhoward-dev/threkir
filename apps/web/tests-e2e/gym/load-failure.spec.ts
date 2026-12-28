import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * /gym — a rejected read must not leave the page on its skeleton.
 *
 * `load()` puts its reads in one Promise.all, and `fetchSessionPlans` rethrows
 * rather than returning an error field. Its rejection once left the page on its
 * skeleton, and later put the retry banner in place of the workouts, for a
 * read that only decides whether one link is drawn.
 */
test.describe('/gym — a throwing read still resolves the page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a failed session-plan read costs its card nothing and never the workout list', async ({ page }) => {
		await page.route('**/rest/v1/session_plans*', (route) => route.fulfill({ status: 500, body: 'boom' }));

		await page.goto('/gym');

		// Unread is not none: the link stays, and /sessions says what failed.
		await expect(page.getByTestId('gym-sessions-link')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('gym-load-error')).toHaveCount(0);
	});
});
