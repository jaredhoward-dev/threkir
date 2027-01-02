import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expectStackOnVisibleMap } from '../fixtures/map-stack';
import { STATIC_ROUTES } from '../fixtures/reflow';
import { USER_A } from '../fixtures/users';

/**
 * Explore's map buttons stay clear of the search card and the sheet at the
 * browser's large text sizes (issue #1631, decisions § 3673). Both cards grow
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
				await openAtTextSize(page, '/explore', px, STATIC_ROUTES['/explore']);
				await expect(page.getByTestId('explore-zoom-in')).toBeVisible({ timeout: 10_000 });
				await expect(page.getByTestId('explore-locate')).toBeVisible();
				await expectStackOnVisibleMap(page, STACK, what);
			});
		}
	}

	// Which buttons lie on the search card or the sheet, drawn or not hit.
	const overCards = (page: Page) =>
		page.evaluate(() => {
			const cards = ['.map-search-bar', '[data-testid="explore-sheet"]'].map((s) => document.querySelector(s)!.getBoundingClientRect());
			return Array.from(document.querySelectorAll('[data-testid="explore-controls"] button'))
				.filter((el) => el.checkVisibility({ visibilityProperty: true }))
				.filter((el) => {
					const r = el.getBoundingClientRect();
					return cards.some((c) => r.left < c.right && r.right > c.left && r.top < c.bottom && r.bottom > c.top);
				})
				.map((el) => el.getAttribute('aria-label'));
		});

	// From a map with no room for a button to one with room for the stack; at
	// 690 to 740 px what is left is a button's height and less than the pair's.
	for (const [width, height, px] of [
		[320, 568, 16],
		[390, 690, 16],
		[390, 720, 16],
		[360, 740, 16],
		[390, 844, 16],
		[390, 844, 24],
		[390, 844, 32],
	] as const) {
		const what = `${width}x${height} at ${(px / 16) * 100}% browser text`;

		test(`${what}: with the list open no button covers the search or the list`, async ({ page }) => {
			await page.setViewportSize({ width, height });
			await openAtTextSize(page, '/explore?view=list', px, page.locator('[data-testid^="explore-row-"]').nth(3));
			await expect.poll(() => overCards(page), { message: what }).toEqual([]);

			await page.getByTestId('explore-peek').click();
			await expectStackOnVisibleMap(page, STACK, `${what}, list closed again`);
		});
	}

	test('a zoom button the open list leaves no room for hands its focus to the map', async ({ page }) => {
		await page.setViewportSize({ width: 390, height: 1000 });
		await page.goto('/explore?view=list');
		await expect(page.locator('[data-testid^="explore-row-"]').nth(3)).toBeVisible({ timeout: 15_000 });
		const zoomIn = page.getByTestId('explore-zoom-in');
		await zoomIn.focus();
		await expect(zoomIn).toBeFocused();

		await page.setViewportSize({ width: 390, height: 700 });
		await expect(zoomIn).toBeHidden();
		await expect(page.locator('.map-pane .maplibregl-canvas')).toBeFocused();
	});
});
