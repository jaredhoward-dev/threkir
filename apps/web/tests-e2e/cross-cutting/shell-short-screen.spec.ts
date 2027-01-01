import type { Locator, Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import type { MockRoute } from '../fixtures/mock-route';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The signed-in shell on a phone held on its side. The side menu is taller
 * than that screen, so it scrolls, and the two popovers it opens must still
 * land whole on the screen.
 */

const CONTROLS = '.logo, .bell-btn, .nav-link, .profile-btn, .collapse-toggle';

async function openShell(page: Page) {
	await page.goto('/challenges');
	for (const href of ['/gym', '/nutrition', '/messages']) {
		await expect(page.locator(`nav.sidebar .nav-link[href="${href}"]`)).toBeAttached({
			timeout: 15_000
		});
	}
	await expect(page.locator('nav.sidebar .profile-btn')).toBeAttached();
}

async function expectOnScreen(page: Page, target: Locator) {
	const box = (await target.boundingBox())!;
	const { width, height } = page.viewportSize()!;
	expect(box.x).toBeGreaterThanOrEqual(0);
	expect(box.y).toBeGreaterThanOrEqual(0);
	expect(box.x + box.width).toBeLessThanOrEqual(width);
	expect(box.y + box.height).toBeLessThanOrEqual(height);
	return box;
}

/** Fifteen rows, the most the popover asks for, so the list is its tallest. */
async function openBell(page: Page, mockRoute: MockRoute) {
	const rows = Array.from({ length: 15 }, (_, i) => ({
		id: `00000000-0000-4000-8000-0000000000${String(i + 10)}`,
		user_id: USER_A.id,
		kind: 'workout_reminder',
		actor_id: null,
		run_id: null,
		comment_id: null,
		event_id: null,
		club_id: null,
		park_course_id: null,
		read_at: null,
		created_at: new Date(Date.now() - (i + 1) * 3_600_000).toISOString()
	}));
	await mockRoute(page, '**/rest/v1/notifications?*', (route) =>
		route.request().method() === 'GET' ? route.fulfill({ json: rows }) : route.fallback()
	);
	await openShell(page);
	await page.locator('.bell-btn').click();
	const popover = page.getByRole('dialog', { name: 'Notifications' });
	await expect(popover.locator('.item')).toHaveCount(15);
	return popover;
}

test.describe('the side menu on a phone on its side', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 640, height: 360 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const shape of [
		{ name: 'the rail at 640 x 360', width: 640, height: 360, collapsed: '0' },
		{ name: 'the full menu at 844 x 390', width: 844, height: 390, collapsed: '0' },
		{ name: 'the collapsed menu at 844 x 390', width: 844, height: 390, collapsed: '1' }
	]) {
		test(`${shape.name}: Tab shows every control, and scrolling reaches the last`, async ({
			page
		}) => {
			await page.setViewportSize({ width: shape.width, height: shape.height });
			await setStorageOnLoad(page, { local: { sidebar_collapsed: shape.collapsed } });
			await openShell(page);
			const nav = page.locator('nav.sidebar');
			const controls = nav.locator(CONTROLS).filter({ visible: true });
			const count = await controls.count();
			expect(count).toBeGreaterThanOrEqual(8);

			await controls.first().focus();
			for (let i = 0; i < count; i++) {
				if (i > 0) await page.keyboard.press('Tab');
				const control = controls.nth(i);
				await expect(control).toBeFocused();
				await expectOnScreen(page, control);
				expect(
					await control.evaluate((el) => getComputedStyle(el).outlineStyle),
					'the focused control has no ring'
				).not.toBe('none');
			}

			await nav.evaluate((el) => el.scrollTo(0, 0));
			await nav.hover({ position: { x: 20, y: 100 } });
			await page.mouse.wheel(0, 2000);
			await expect(controls.last()).toBeInViewport({ ratio: 1 });
			await expect
				.poll(
					() =>
						controls.last().evaluate((el) => {
							const nav = el.closest('nav')!;
							const room = nav.getBoundingClientRect().bottom - el.getBoundingClientRect().bottom;
							return Math.round(room - parseFloat(getComputedStyle(nav).paddingBottom));
						}),
					{ message: 'empty space under the last control' }
				)
				.toBeLessThanOrEqual(1);
			expect(
				await nav.evaluate((el) => el.scrollWidth - el.clientWidth),
				'the menu scrolls sideways'
			).toBe(0);
		});
	}

	test('the account menu opens whole on the screen from the last control', async ({ page }) => {
		await openShell(page);
		await page.locator('.profile-btn').click();
		const menu = page.locator('.popover');
		await expect(menu).toBeVisible();
		await expectOnScreen(page, menu);
		for (const item of await page.getByRole('menuitem').all()) {
			await item.focus();
			await expect(item).toBeInViewport({ ratio: 1 });
		}
		await page.keyboard.press('Escape');
		await expect(menu).toBeHidden();
		await expect(page.locator('.profile-btn')).toBeFocused();
	});

	for (const dir of ['ltr', 'rtl'] as const) {
		for (const [width, height] of [
			[667, 375],
			[844, 390],
			[1280, 800]
		]) {
			test(`notifications open whole beside the bell, ${dir} ${width} x ${height}`, async ({
				page,
				mockRoute
			}) => {
				await page.setViewportSize({ width, height });
				const popover = await openBell(page, mockRoute);
				await page.evaluate((d) => (document.documentElement.dir = d), dir);

				const bell = (await page.locator('.bell-btn').boundingBox())!;
				await expect
					.poll(async () => {
						const box = (await popover.boundingBox())!;
						return dir === 'ltr'
							? box.x - (bell.x + bell.width)
							: (await page.locator('.bell-btn').boundingBox())!.x - (box.x + box.width);
					})
					.toBeGreaterThanOrEqual(0);
				const box = await expectOnScreen(page, popover);
				expect(box.width).toBeGreaterThan(300);
				expect(Math.abs(box.y - bell.y)).toBeLessThanOrEqual(8);

				await expect(popover.getByRole('link', { name: /see all/i })).toBeInViewport({ ratio: 1 });
				await popover.locator('.item').last().focus();
				await expect(popover.locator('.item').last()).toBeInViewport({ ratio: 1 });
				expect(
					await popover.evaluate((el) => {
						const r = el.getBoundingClientRect();
						return [r.left + 20, r.right - 20].every((x) =>
							el.contains(document.elementFromPoint(x, r.top + r.height / 2))
						);
					}),
					'part of the popover is cut or covered'
				).toBe(true);

				await page.keyboard.press('Escape');
				await expect(popover).toBeHidden();
				await expect(page.locator('.bell-btn')).toBeFocused();

				await page.locator('.bell-btn').click();
				await expect(popover).toBeVisible();
				await page.mouse.click(width / 2, height - 4);
				await expect(popover).toBeHidden();
			});
		}
	}
});
