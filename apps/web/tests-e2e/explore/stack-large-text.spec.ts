import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expectStackOnVisibleMap } from '../fixtures/map-stack';
import { USER_A } from '../fixtures/users';

/**
 * Explore's map buttons stay clear of the search card and the sheet at the
 * browser's large text sizes (issue #1631, decisions § 3647). Both cards grow
 * with the text and the buttons do not: the buttons stand side by side, the
 * search card drops its layer line, and then the page grows taller than the
 * screen rather than let them meet.
 */

const STACK = {
	map: '.map-pane',
	idPrefix: 'explore',
	clearOf: ['.map-search-bar', '[data-testid="explore-sheet"]'],
	scrolls: true,
};
const SCREENS = [
	{ width: 320, height: 568 },
	{ width: 360, height: 640 },
	{ width: 390, height: 844 },
	{ width: 844, height: 390 },
	{ width: 640, height: 360 },
	{ width: 568, height: 320 },
];

test.describe('Explore: the map buttons at large browser text', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const screen of SCREENS) {
		for (const px of [16, 24, 32]) {
			const what = `${screen.width}x${screen.height} at ${(px / 16) * 100}% browser text`;

			test(`${what}: every map button is on the visible map`, async ({ page }) => {
				await page.setViewportSize(screen);
				await openAtTextSize(page, '/explore', px);
				await expect(page.getByTestId('explore-zoom-in')).toBeVisible({ timeout: 10_000 });
				await expect(page.getByTestId('explore-locate')).toBeVisible();
				await expectStackOnVisibleMap(page, STACK, what);
			});
		}
	}

	test('320x568: with the list open the buttons do not cover the search', async ({ page }) => {
		await page.setViewportSize({ width: 320, height: 568 });
		await page.goto('/explore?view=list');
		await expect(page.locator('[data-testid^="explore-row-"]').nth(3)).toBeVisible({ timeout: 15_000 });
		const over = () =>
			page.evaluate(() => {
				const bar = document.querySelector('.map-search-bar')!.getBoundingClientRect();
				return Array.from(document.querySelectorAll('[data-testid="explore-controls"] button'))
					.filter((el) => {
						const r = el.getBoundingClientRect();
						return r.width > 0 && r.left < bar.right && r.right > bar.left && r.top < bar.bottom && r.bottom > bar.top;
					})
					.map((el) => el.getAttribute('aria-label'));
			});
		await expect.poll(over).toEqual([]);
	});
});
