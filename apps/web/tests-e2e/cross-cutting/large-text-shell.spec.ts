import type { Page } from '@playwright/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { MIN_TAP_TARGET_PX } from '../fixtures/tap-targets';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The app shell at twice the text size on a 320 px screen (WCAG 1.4.4, 1.4.10,
 * decisions § 3500). The rail and the page gutters are in rem, so they doubled
 * and left 112 px, narrower than one German button word.
 *
 * The size is set where a reader sets it, in the browser: a font size put on
 * <html> scales the rems but not the media query the shell answers with.
 */
async function setBrowserTextSize(page: Page, px: number) {
	const client = await page.context().newCDPSession(page);
	await client.send('Page.setFontSizes', { fontSizes: { standard: px } });
}

const rootFontSize = (page: Page) =>
	page.evaluate(() => parseFloat(getComputedStyle(document.documentElement).fontSize));

/** The page's own box and the space inside its gutters, in px. */
const pageBox = (page: Page) =>
	page.locator('#main-content .page').evaluate((el) => {
		const r = el.getBoundingClientRect();
		const cs = getComputedStyle(el);
		return {
			left: r.left,
			width: r.width,
			start: r.left + parseFloat(cs.paddingLeft),
			end: r.right - parseFloat(cs.paddingRight),
			screen: document.documentElement.clientWidth
		};
	});

test.describe('the app shell at a large text size', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 320, height: 640 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	async function openLarge(page: Page) {
		await setBrowserTextSize(page, 32);
		await page.goto('/challenges');
		await expect(page.locator('#main-content .page')).toBeVisible();
		// Gym and Nutrition join the navigation once their reads land.
		await page.waitForLoadState('networkidle');
		expect(await rootFontSize(page), 'the browser text size did not take').toBe(32);
	}

	test('the page has the whole width, and a German button word fits it', async ({ page }) => {
		await openLarge(page);
		const box = await pageBox(page);
		expect(box.left).toBe(0);
		expect(box.width).toBe(box.screen);

		const word = await page.locator('#main-content .page').evaluate((el) => {
			const button = document.createElement('button');
			button.className = 'btn btn-secondary btn-sm';
			button.textContent = 'Abbrechen';
			el.prepend(button);
			const { left, right } = button.getBoundingClientRect();
			const scrolls = button.scrollWidth > button.clientWidth;
			button.remove();
			return { left, right, scrolls };
		});
		expect(word.left).toBeGreaterThanOrEqual(box.start);
		expect(word.right).toBeLessThanOrEqual(box.end);
		expect(word.scrolls).toBe(false);
	});

	test('the navigation is a row above the page, every control on screen and full size', async ({
		page
	}) => {
		await openLarge(page);
		const nav = page.locator('nav.sidebar');
		const navBox = (await nav.boundingBox())!;
		const main = (await page.locator('#main-content').boundingBox())!;
		expect(navBox.y).toBe(0);
		expect(main.y).toBeGreaterThanOrEqual(navBox.y + navBox.height);

		const controls = nav.locator('.logo, .nav-link, .profile-btn');
		const count = await controls.count();
		expect(count).toBeGreaterThanOrEqual(6);
		for (let i = 0; i < count; i++) {
			const box = (await controls.nth(i).boundingBox())!;
			expect(box.width).toBeGreaterThanOrEqual(MIN_TAP_TARGET_PX);
			expect(box.height).toBeGreaterThanOrEqual(MIN_TAP_TARGET_PX);
			expect(box.x).toBeGreaterThanOrEqual(0);
			expect(box.x + box.width).toBeLessThanOrEqual(navBox.x + navBox.width);
			expect(box.y + box.height).toBeLessThanOrEqual(navBox.y + navBox.height);
		}

		await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
		const scrolled = await page.evaluate(() => window.scrollY);
		expect((await nav.boundingBox())!.y).toBeCloseTo(-scrolled, 0);
	});

	test('a sidebar left collapsed on a wide screen makes the same row', async ({ page }) => {
		await openLarge(page);
		const before = (await page.locator('nav.sidebar').boundingBox())!;
		await page.evaluate(() => localStorage.setItem('sidebar_collapsed', '1'));
		await page.reload();
		await expect(page.locator('nav.sidebar')).toHaveClass(/collapsed/);
		const after = (await page.locator('nav.sidebar').boundingBox())!;
		expect(after.width).toBe(before.width);
		expect((await pageBox(page)).left).toBe(0);
	});

	test('the account menu opens inside the screen and its last item can be reached', async ({
		page
	}) => {
		await openLarge(page);
		await page.locator('.profile-btn').click();
		const menu = (await page.locator('.popover').boundingBox())!;
		expect(menu.x).toBeGreaterThanOrEqual(0);
		expect(menu.y).toBeGreaterThanOrEqual(0);
		expect(menu.x + menu.width).toBeLessThanOrEqual(320);
		expect(menu.y + menu.height).toBeLessThanOrEqual(640);
		const signOut = page.getByRole('menuitem', { name: 'Sign out' });
		await signOut.scrollIntoViewIfNeeded();
		await expect(signOut).toBeInViewport({ ratio: 1 });
	});

	test('the offline notice stands above the navigation, not over it', async ({ page }) => {
		await openLarge(page);
		await page.evaluate(() => {
			Object.defineProperty(navigator, 'onLine', { configurable: true, get: () => false });
			window.dispatchEvent(new Event('offline'));
		});
		const notice = page.getByTestId('offline-banner');
		await expect(notice).toBeVisible();
		const box = (await notice.boundingBox())!;
		const nav = (await page.locator('nav.sidebar').boundingBox())!;
		expect(nav.y).toBeGreaterThanOrEqual(box.y + box.height);
	});

	test('at the ordinary text size the rail stays beside the page', async ({ page }) => {
		await page.goto('/challenges');
		await expect(page.locator('#main-content .page')).toBeVisible();
		const nav = (await page.locator('nav.sidebar').boundingBox())!;
		expect(nav.width).toBe(72);
		expect(nav.height).toBe(640);
		const box = await pageBox(page);
		expect(box.left).toBe(72);
		expect(box.start - box.left).toBe(16);
	});
});
