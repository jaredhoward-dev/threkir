import type { Page } from '@playwright/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { MIN_MAIN_NODES, STATIC_ROUTES } from '../fixtures/reflow';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The routes of reflow-narrow-viewport.spec.ts at twice the text size on a
 * 320 px screen, and at 150 % on a 390 px one (WCAG 1.4.4, 1.4.10). A failure lists everything wider than the
 * screen on that route, so one run of this file is the whole list. What an
 * `overflow: hidden` box cuts off is attached as `cut-off` without failing: a
 * card's picture is cut on purpose, a word is not, and only a person can tell.
 */
test.use({ viewport: { width: 320, height: 640 } });

async function expectFits(page: Page, route: string, px = 32) {
	await page.route(
		(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
		(r) => r.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE })
	);
	await openAtTextSize(page, route, px);
	const main = page.locator('#main-content');
	await expect(main.locator('a, button, h1, h2').first()).toBeVisible({ timeout: 15_000 });
	expect(await main.locator('*').count()).toBeGreaterThanOrEqual(MIN_MAIN_NODES);

	const { wide, cut } = await itemsWiderThanScreen(page);
	if (cut.length > 0) {
		await test.info().attach('cut-off', { body: cut.join('\n'), contentType: 'text/plain' });
	}
	expect(wide, `${route} at ${px / 0.16} % text on ${page.viewportSize()?.width} px:\n${wide.join('\n')}`).toEqual([]);
	const { scrollWidth, clientWidth } = await page.evaluate(() => ({
		scrollWidth: document.documentElement.scrollWidth,
		clientWidth: document.documentElement.clientWidth
	}));
	expect(scrollWidth, `${route} scrolls sideways`).toBeLessThanOrEqual(clientWidth);
}

test.describe('nothing is wider than a 390 px screen at 150 % text', () => {
	test.use({ viewport: { width: 390, height: 844 }, storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const route of STATIC_ROUTES) {
		test(route, async ({ page }) => {
			await expectFits(page, route, 24);
		});
	}
});

test.describe('nothing is wider than a 320 px screen at 200 % text', () => {
	test('/cookie-notice', async ({ page }) => {
		await expectFits(page, '/cookie-notice');
	});

	test.describe('signed in', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test.beforeEach(async ({ context }) => {
			await acceptCookieConsent(context);
		});

		for (const route of STATIC_ROUTES) {
			test(route, async ({ page }) => {
				await expectFits(page, route);
			});
		}

		test('the sweep sees a wide box and a spilling word, and leaves a scroller alone', async ({
			page
		}) => {
			await openAtTextSize(page, '/challenges', 32);
			await page.locator('#main-content .page').evaluate((el) => {
				el.insertAdjacentHTML(
					'afterbegin',
					'<div class="planted-box" style="width:700px;height:20px"></div>' +
						'<div class="planted-word" style="white-space:nowrap">one line that is far too long for it</div>' +
						'<div style="overflow-x:auto"><div class="planted-scrolled" style="width:700px;height:20px"></div></div>' +
						'<div style="overflow:hidden"><div class="planted-cut" style="width:700px;height:20px"></div></div>'
				);
			});
			const { wide, cut } = await itemsWiderThanScreen(page);
			expect(wide.some((l) => l.includes('planted-box'))).toBe(true);
			expect(wide.some((l) => l.includes('planted-word') && l.includes('one line'))).toBe(true);
			expect([...wide, ...cut].some((l) => l.includes('planted-scrolled'))).toBe(false);
			expect(cut.some((l) => l.includes('planted-cut'))).toBe(true);
			expect(wide.some((l) => l.includes('planted-cut'))).toBe(false);
		});
	});
});
