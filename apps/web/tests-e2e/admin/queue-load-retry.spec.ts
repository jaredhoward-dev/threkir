import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * The two admin queues (/admin/club-verification, /admin/park-alerts) offer
 * Retry on a failed read. Their rows and actions are pinned by
 * clubs/verification-request.spec.ts and parks/park-nps-alerts.spec.ts; this
 * spec plants nothing and only follows a read that fails, then answers.
 */

const QUEUES = [
	{ name: 'club verification', path: '/admin/club-verification', rpc: 'club_verification_queue', id: 'club-verification' },
	{ name: 'park alerts', path: '/admin/park-alerts', rpc: 'admin_park_nps_alerts', id: 'park-alerts' },
];

test.describe('admin queues: a failed read', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const queue of QUEUES) {
		test(`${queue.name}: Retry reads the queue again and lands on the selected tab`, async ({ page, mockRoute }) => {
			let fail = true;
			await mockRoute(page, `**/rest/v1/rpc/${queue.rpc}*`, (route) =>
				fail
					? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
					: route.continue(),
			);
			await page.goto(queue.path);
			const retry = page.getByTestId(`${queue.id}-load-retry`);
			await expect(retry).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId(`${queue.id}-load-error`)).toBeVisible();

			fail = false;
			await retry.click();
			await expect(page.getByTestId(`${queue.id}-load-error`)).toHaveCount(0, { timeout: 15_000 });
			await expect(retry).toHaveCount(0);
			await expect(page.getByTestId(`${queue.id}-tab-pending`)).toBeFocused();
		});
	}
});
