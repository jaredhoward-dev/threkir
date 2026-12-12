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

	test('club verification: a slow read that fails after a tab switch does not replace the newer read', async ({
		page,
		mockRoute,
	}) => {
		const RPC = '/rest/v1/rpc/club_verification_queue';
		let hold = false;
		let caught!: () => void;
		const held = new Promise<void>((resolve) => (caught = resolve));
		let release!: () => void;
		const released = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, `**${RPC}*`, async (route) => {
			if (!hold) return route.continue();
			hold = false;
			caught();
			await released;
			await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
		});
		await page.goto('/admin/club-verification');
		const pending = page.getByTestId('club-verification-tab-pending');
		await expect(pending).toBeVisible({ timeout: 15_000 });

		hold = true;
		await page.getByTestId('club-verification-tab-verified').click();
		await held;
		const newer = page.waitForResponse((r) => r.url().includes(RPC) && r.status() === 200);
		await pending.click();
		await newer;
		const late = page.waitForResponse((r) => r.url().includes(RPC) && r.status() === 500);
		release();
		await late;
		await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));

		await expect(pending).toHaveAttribute('aria-pressed', 'true');
		await expect(page.getByTestId('club-verification-load-error')).toHaveCount(0);
	});
});
