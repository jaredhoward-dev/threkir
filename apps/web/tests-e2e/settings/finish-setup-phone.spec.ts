import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expectNoSidewaysScroll } from '../fixtures/reflow';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The "Finish setting up" card sits above every settings page while body weight
 * or default visibility is unset, so a card too wide for a phone pushes them all.
 */
test.describe('the setup card on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const locale of ['en', 'de']) {
		for (const text of [16, 24, 32]) {
			test(`the page does not scroll sideways, ${locale} at ${text} px text`, async ({ page, mockRoute }) => {
				await acceptCookieConsent(page);
				await setStorageOnLoad(page, { local: { locale } });
				await mockRoute(page, '**/rest/v1/user_settings*', (route) =>
					route.request().method() === 'GET'
						? route.fulfill({ contentType: 'application/json', body: '[{"prefs":{}}]' })
						: route.fallback()
				);
				for (const width of [320, 390, 412]) {
					await page.setViewportSize({ width, height: 800 });
					await openAtTextSize(page, '/settings/licenses', text);
					await expect(page.locator('.finish-setup')).toBeVisible({ timeout: 15_000 });
					await expectNoSidewaysScroll(page, `${locale}, ${width} px, ${text} px text`);
				}
			});
		}
	}
});
