import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * Push on this device: the switch follows what was just stored, without asking
 * the server for it again, and the subscription never joins the overrides.
 */
test.describe('/settings/devices, push on this device', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the switch follows while the devices cannot be read, and adds no override', async ({ page, mockRoute }) => {
		await page.addInitScript(() => {
			let current: unknown = null;
			const subscription = {
				toJSON: () => ({ endpoint: 'https://push.example/e2e', keys: { p256dh: 'p', auth: 'a' } }),
				unsubscribe: async () => {
					current = null;
					return true;
				},
			};
			const registration = {
				pushManager: {
					getSubscription: async () => current,
					subscribe: async () => (current = subscription),
				},
			};
			Object.defineProperty(navigator.serviceWorker, 'getRegistration', { value: async () => registration });
			Object.defineProperty(navigator.serviceWorker, 'register', { value: async () => registration });
			Object.defineProperty(Notification, 'permission', { get: () => 'default' });
			Object.defineProperty(Notification, 'requestPermission', { value: async () => 'granted' });
		});
		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({ timeout: 15_000 });
		await page.goto('/settings/devices');
		const row = page.locator('.device.current');
		await expect(row).toBeVisible({ timeout: 15_000 });
		const button = row.locator('.override-link');
		await button.click();
		const list = row.locator('.overrides');
		await expect(list).toBeVisible();
		const before = { count: await button.innerText(), list: await list.innerText() };
		const unchanged = async () => {
			await expect(button).toHaveText(before.count, { useInnerText: true });
			await expect(list).toHaveText(before.list, { useInnerText: true });
		};

		await page.route('**/rest/v1/user_device_settings*', (route) =>
			route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback()
		);
		await mockRoute(page, '**/rest/v1/rpc/set_push_subscription*', (route) => route.fulfill({ status: 204 }));

		await row.getByRole('button', { name: 'Enable push' }).click();
		await expect(row.getByRole('button', { name: 'Disable push' })).toBeVisible();
		await unchanged();

		await row.getByRole('button', { name: 'Disable push' }).click();
		await expect(row.getByRole('button', { name: 'Enable push' })).toBeVisible();
		await unchanged();
	});
});
