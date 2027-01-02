import type { Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { COOKIE_CARD, expectNoSidewaysScroll, MIN_MAIN_NODES, RESERVED_GUTTER, STATIC_ROUTES } from '../fixtures/reflow';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

test.use({ launchOptions: RESERVED_GUTTER });

/**
 * The routes of reflow-narrow-viewport.spec.ts at twice the text size on a
 * 320 px screen, and at 150 % on a 390 px one (WCAG 1.4.4, 1.4.10). A failure lists everything wider than the
 * screen on that route, so one run of this file is the whole list. What an
 * `overflow: hidden` box cuts off is attached as `cut-off` without failing: a
 * card's picture is cut on purpose, a word is not, and only a person can tell.
 */
test.use({ viewport: { width: 320, height: 640 } });

async function expectFits(page: Page, route: string, shows: string, px = 32) {
	await page.route(
		(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
		(r) => r.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE })
	);
	await openAtTextSize(page, route, px, shows);
	const main = page.locator('#main-content');
	await expect(main.locator('a, button, h1, h2').first()).toBeVisible({ timeout: 15_000 });
	expect(await main.locator('*').count()).toBeGreaterThanOrEqual(MIN_MAIN_NODES);

	const { wide, cut } = await itemsWiderThanScreen(page);
	if (cut.length > 0) {
		await test.info().attach('cut-off', { body: cut.join('\n'), contentType: 'text/plain' });
	}
	expect(wide, `${route} at ${px / 0.16} % text on ${page.viewportSize()?.width} px:\n${wide.join('\n')}`).toEqual([]);
	await expectNoSidewaysScroll(page, route);
}

test.describe('nothing is wider than a 390 px screen at 150 % text', () => {
	test.use({ viewport: { width: 390, height: 844 }, storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const [route, shows] of Object.entries(STATIC_ROUTES)) {
		test(route, async ({ page }) => {
			await expectFits(page, route, shows, 24);
		});
	}
});

test.describe('nothing is wider than a 320 px screen at 200 % text', () => {
	test('/cookie-notice', async ({ page }) => {
		await expectFits(page, '/cookie-notice', COOKIE_CARD);
	});

	test.describe('signed in', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test.beforeEach(async ({ context }) => {
			await acceptCookieConsent(context);
		});

		for (const [route, shows] of Object.entries(STATIC_ROUTES)) {
			test(route, async ({ page }) => {
				await expectFits(page, route, shows);
			});
		}

		test('the sweep sees a wide box and a spilling word, and leaves a scroller alone', async ({
			page
		}) => {
			await openAtTextSize(page, '/challenges', 32, STATIC_ROUTES['/challenges']);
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

test.describe('the Coach page on a narrow screen', () => {
	test.use({ storageState: USER_A.storageStatePath });

	// Measured before anything scrolls: a box that hides its overflow still
	// scrolls to what a script or a Tab asks for, and a finger cannot.
	const outsidePane = (page: Page, part: string) =>
		page.locator('.conversation').evaluate((pane, selector) => {
			const box = pane.getBoundingClientRect();
			const right = Math.min(box.right, document.documentElement.getBoundingClientRect().right);
			return Array.from(pane.querySelectorAll(`${selector}, ${selector} *`))
				.filter((el) => {
					const r = el.getBoundingClientRect();
					return r.width > 1 && (r.left < Math.max(box.left, 0) - 1 || r.right > right + 1);
				})
				.map((el) => `${el.className} "${el.textContent?.trim().slice(0, 30)}"`);
		}, part);

	for (const locale of ['en', 'de']) {
		for (const [width, px] of [[320, 32], [320, 16], [390, 16]]) {
			test(`the header and Guided runs fit ${width} px at ${px / 0.16} % text, in ${locale}`, async ({
				page,
				context
			}) => {
				await acceptCookieConsent(context);
				await setStorageOnLoad(page, { local: { locale } });
				await page.setViewportSize({ width, height: 640 });
				await openAtTextSize(page, '/messages/coach', px, '.primer, .bubble');
				await expect(page.locator('.guided-all')).toBeVisible({ timeout: 15_000 });
				await expect(page.locator('.conv-head .ai-tag')).toBeVisible();
				expect.soft(await outsidePane(page, '.conv-head')).toEqual([]);
				expect.soft(await outsidePane(page, '.guided-head')).toEqual([]);
				// An icon is a word drawn as one glyph; squeezed, the glyph is cut.
				const squeezed = await page
					.locator('.guided-all .material-symbols')
					.evaluate((el) => el.getBoundingClientRect().width < parseFloat(getComputedStyle(el).fontSize) - 1);
				expect.soft(squeezed).toBe(false);
				// The cards scroll sideways, one at a time, so each has to fit whole.
				expect.soft(await outsidePane(page, '.guided-list > li:first-child')).toEqual([]);
			});
		}

		test(`every chip and its menu is inside the chat, in ${locale}`, async ({ page, context }) => {
			await acceptCookieConsent(context);
			await setStorageOnLoad(page, { local: { locale } });
			await openAtTextSize(page, '/messages/coach', 32, '.context-strip a.chip');
			const strip = page.locator('.context-strip');
			await expect(strip.locator('a.chip').first()).toBeVisible({ timeout: 15_000 });
			const outside = () => outsidePane(page, '.header-row');
			expect(await strip.locator('.chip').count()).toBeGreaterThanOrEqual(2);
			expect(await outside()).toEqual([]);

			// A wheel, like a finger, does not move a box that hides its overflow.
			await strip.hover({ position: { x: 20, y: 5 } });
			await page.mouse.wheel(0, 300);
			await expect(strip.locator('.chip').last()).toBeInViewport({ ratio: 1 });

			for (const chip of await strip.locator('button.chip').all()) {
				await chip.focus();
				await page.keyboard.press('Enter');
				await expect(strip.getByRole('listbox')).toBeVisible();
				expect(await outside()).toEqual([]);
				await page.keyboard.press('Escape');
				await expect(strip.getByRole('listbox')).toHaveCount(0);
			}
		});
	}
});

// 390 px at 150 % is 16.25rem wide, between the 15rem and 26rem breakpoints the
// 320 px sweep never lands on.
test.describe('nothing is wider than a 390 px screen at 150 % text', () => {
	test.use({ viewport: { width: 390, height: 844 }, storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const [route, shows] of [
		['/settings/account/data', '[data-testid="download-my-data-button"]'],
		['/clubs/richmond-run-club', '[data-testid="club-invite-card"]'],
		[`/share/run/${RUNNER_PUBLIC_RUN_ID}`, '[data-testid="run-share-meta"]']
	]) {
		test(route, async ({ page }) => {
			await expectFits(page, route, shows, 24);
		});
	}

	test('/settings/account/data keeps its buttons and choices inside their cards', async ({ page }) => {
		await openAtTextSize(page, '/settings/account/data', 24, page.getByTestId('download-my-data-button'));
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
		await openAtTextSize(page, '/clubs/richmond-run-club', 24, page.getByTestId('club-invite-card'));
		await page.getByRole('tab', { name: /^Events/ }).click();
		await expect(page.locator('.event-row').first()).toBeVisible({ timeout: 10_000 });
		const { wide } = await itemsWiderThanScreen(page);
		expect(wide, wide.join('\n')).toEqual([]);
	});
});
