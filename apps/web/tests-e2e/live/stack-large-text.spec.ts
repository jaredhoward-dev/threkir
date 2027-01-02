import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expectStackOnVisibleMap } from '../fixtures/map-stack';
import { deleteRun, insertLivePings, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * The spectator map's buttons stay on the map at the browser's large text
 * sizes (issue #1631, decisions § 3673). The stats sheet and the header grow
 * with the text and the buttons do not: on a phone on its side whose screen is
 * short for its text the stats stand beside the map, and a map shorter than
 * its stack stands the buttons side by side.
 */

const STACK = { map: '.live-map-wrap', idPrefix: 'live', clearOf: ['[data-testid="live-sheet"]', '.live-header'] };
const SCREENS = [
	{ width: 844, height: 390 },
	{ width: 667, height: 375 },
	{ width: 640, height: 360 },
	{ width: 568, height: 320 },
	{ width: 320, height: 568 },
	{ width: 390, height: 844 },
];

test.describe('/live/[id]: the map buttons at large browser text', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	let runId = '';

	test.beforeAll(async () => {
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: new Date(Date.now() - 5 * 60 * 1000).toISOString(),
			distance_m: 5_000,
			duration_s: 3_600,
			is_public: true,
		});
		await insertLivePings({
			run_id: runId,
			user_id: USER_A.id,
			points: [{ lat: -37.816, lng: 144.97, distance_m: 1_000, elapsed_s: 300 }],
		});
	});

	test.afterAll(async () => {
		if (runId) await deleteRun(runId);
	});

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const screen of SCREENS) {
		for (const px of [16, 24, 32]) {
			const what = `${screen.width}x${screen.height} at ${(px / 16) * 100}% browser text`;

			test(`${what}: every map button is on the visible map, before and after a drag`, async ({ page }) => {
				await page.setViewportSize(screen);
				await openAtTextSize(page, `/live/${runId}`, px, '[data-testid="live-sheet"][data-state="live"]');
				await expect(page.getByTestId('live-zoom-in')).toBeVisible({ timeout: 10_000 });
				await expect(page.getByTestId('live-locate')).toBeVisible();
				await expectStackOnVisibleMap(page, STACK, what);

				const header = await page.locator('.live-header').evaluate((el) => {
					const [logo, badge] = ['.live-logo', '.live-badge'].map((name) => {
						const words = document.createRange();
						words.selectNodeContents(el.querySelector(name)!);
						return words.getBoundingClientRect();
					});
					return {
						apart: badge.left >= logo.right || badge.top >= logo.bottom,
						right: Math.max(logo.right, badge.right),
					};
				});
				expect(header.apart, `${what}: the badge does not cover the name in the header`).toBe(true);
				expect(header.right, `${what}: the header fits the screen`).toBeLessThanOrEqual(screen.width);

				// Dragged, so Re-centre joins the stack: its tallest.
				const map = (await page.locator('.live-map-wrap').boundingBox())!;
				await page.mouse.move(map.x + 40, map.y + 30);
				await page.mouse.down();
				await page.mouse.move(map.x + 90, map.y + 60, { steps: 10 });
				await page.mouse.up();
				await expect(page.getByTestId('live-whole')).toBeAttached();
				await expectStackOnVisibleMap(page, STACK, `${what}, dragged`);

				const sheet = page.getByTestId('live-sheet');
				expect(
					await sheet.evaluate((el) => el.scrollWidth - el.clientWidth),
					`${what}: the stats fit the sheet's width`,
				).toBeLessThanOrEqual(1);
				await page.getByTestId('live-distance').scrollIntoViewIfNeeded();
				await expect(page.getByTestId('live-distance')).toBeInViewport({ ratio: 0.95 });
			});
		}
	}

	test('a locate button the map has no room for hands its focus to the zoom pair', async ({ page }) => {
		await page.setViewportSize({ width: 390, height: 844 });
		await page.goto(`/live/${runId}`);
		const locate = page.getByTestId('live-locate');
		await locate.focus();
		await expect(locate).toBeFocused();

		// A map one button wide and shorter than the column.
		await page.locator('.live-map-wrap').evaluate((el) => {
			el.style.setProperty('--bar-clear', `${el.clientHeight - parseFloat(getComputedStyle(el).getPropertyValue('--sheet-cover') || '0') - 200}px`);
			el.style.width = '100px';
		});
		await expect(locate).toBeHidden();
		await expect(page.getByTestId('live-zoom-in')).toBeFocused();
	});
});
