import { expect, test } from '../fixtures/test';
import type { Page } from '@playwright/test';

import { USER_A } from '../fixtures/users';

/**
 * A location fix can take up to its 10 s timeout. Until it answers, Use my
 * location on /races is busy: disabled, with aria-busy, so a second tap
 * neither starts another request nor reads as ignored; the parks map's locate
 * button (Explore's, issue #1558) reads busy too. The browser's geolocation
 * is replaced by one that holds every request until the test answers it, and
 * counts them.
 */

declare global {
	interface Window {
		__geoCalls: number;
		__geoAnswer: () => void;
	}
}

async function holdGeolocation(page: Page) {
	await page.addInitScript(() => {
		const waiting: PositionCallback[] = [];
		window.__geoCalls = 0;
		window.__geoAnswer = () => {
			for (const ok of waiting.splice(0)) {
				ok({
					coords: { latitude: 37.5, longitude: -77.5, accuracy: 10 },
					timestamp: Date.now(),
				} as GeolocationPosition);
			}
		};
		Object.defineProperty(navigator, 'geolocation', {
			configurable: true,
			value: {
				getCurrentPosition(ok: PositionCallback) {
					window.__geoCalls += 1;
					waiting.push(ok);
				},
				watchPosition() {
					return 0;
				},
				clearWatch() {},
			},
		});
	});
}

test.use({ storageState: USER_A.storageStatePath });

test('Use my location on /races is busy until the fix answers', async ({ page }) => {
	await holdGeolocation(page);
	await page.goto('/races');
	await page.getByTestId('races-filters-toggle').click();
	const button = page.getByTestId('races-use-location').first();
	await button.click();
	await expect(button).toBeDisabled();
	await expect(button).toHaveAttribute('aria-busy', 'true');
	await button.click({ force: true });
	await expect.poll(() => page.evaluate(() => window.__geoCalls)).toBe(1);

	await page.evaluate(() => window.__geoAnswer());
	await expect(button).toBeEnabled();
	await expect(button).toBeFocused();
});

test("the parks map's locate button reads busy until the fix answers", async ({ page }) => {
	await holdGeolocation(page);
	await page.goto('/explore?show=parks');
	const button = page.getByTestId('explore-locate');
	await expect(button).toBeVisible({ timeout: 15_000 });
	await button.click();
	await expect(button).toHaveAttribute('aria-busy', 'true');
	await expect.poll(() => page.evaluate(() => window.__geoCalls)).toBe(1);

	await page.evaluate(() => window.__geoAnswer());
	await expect(button).toHaveAttribute('aria-busy', 'false');
});
