import type { Page } from '@playwright/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { MIN_MAIN_NODES, STATIC_ROUTES } from '../fixtures/reflow';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The routes of reflow-narrow-viewport.spec.ts at twice the text size on a
 * 320 px screen (WCAG 1.4.4, 1.4.10). A failure lists everything wider than the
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
	expect(wide, `${route} at ${px} px text on ${page.viewportSize()?.width} px:\n${wide.join('\n')}`).toEqual([]);
	const { scrollWidth, clientWidth } = await page.evaluate(() => ({
		scrollWidth: document.documentElement.scrollWidth,
		clientWidth: document.documentElement.clientWidth
	}));
	expect(scrollWidth, `${route} scrolls sideways`).toBeLessThanOrEqual(clientWidth);
}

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

// 390 px at 150 % is 16.25rem wide, between the 15rem and 26rem breakpoints the
// 320 px sweep never lands on.
test.describe('nothing is wider than a 390 px screen at 150 % text', () => {
	test.use({ viewport: { width: 390, height: 844 }, storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const route of [
		'/settings/account/data',
		'/clubs/richmond-run-club',
		`/share/run/${RUNNER_PUBLIC_RUN_ID}`
	]) {
		test(route, async ({ page }) => {
			await expectFits(page, route, 24);
		});
	}

	test('/settings/account/data keeps its buttons and choices inside their cards', async ({ page }) => {
		await openAtTextSize(page, '/settings/account/data', 24);
		await expect(page.getByTestId('download-my-data-button')).toBeVisible({ timeout: 10_000 });
		const out = await page.locator('#main-content section.card').evaluateAll((cards) =>
			cards.flatMap((card) => {
				const edge = card.getBoundingClientRect().right;
				return [...card.querySelectorAll('.btn, .choices > *')]
					.filter((el) => el.getBoundingClientRect().right > edge - 1)
					.map((el) => (el.textContent ?? '').trim());
			})
		);
		expect(out).toEqual([]);
	});

	test('/clubs/richmond-run-club, Events tab', async ({ page }) => {
		await openAtTextSize(page, '/clubs/richmond-run-club', 24);
		await page.getByRole('tab', { name: /^Events/ }).click();
		await expect(page.locator('.event-row').first()).toBeVisible({ timeout: 10_000 });
		const { wide } = await itemsWiderThanScreen(page);
		expect(wide, wide.join('\n')).toEqual([]);
	});
});
