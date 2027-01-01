import type { Locator, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * A `ListRow` switch draws the same inside the shared `.editor-form` layer as
 * outside it (issue #1686). `.editor-form input[type='checkbox']` once beat
 * the switch's own width, so its track was 2px wide, and `.editor-form label`
 * pushed a short row's text sideways. Values and roles were all correct, so
 * only the rendered size shows it.
 *
 * Explore's Filters sheet holds both cases: the map layers are outside
 * `.editor-form`, the clubs switch is inside it.
 */

type Drawn = {
	width: number;
	height: number;
	padding: string;
	thumbWidth: string;
	thumbStart: string;
	textStart: number;
};

const drawn = (input: Locator): Promise<Drawn> =>
	input.evaluate((el) => {
		const row = el.closest('.list-row')!;
		const rowBox = row.getBoundingClientRect();
		const text = row.querySelector('.lr-texts')!.getBoundingClientRect();
		const box = el.getBoundingClientRect();
		const thumb = getComputedStyle(el, '::before');
		const rtl = getComputedStyle(el).direction === 'rtl';
		return {
			width: box.width,
			height: box.height,
			padding: getComputedStyle(el).padding,
			thumbWidth: thumb.width,
			thumbStart: thumb.insetInlineStart,
			textStart: Math.round(rtl ? rowBox.right - text.right : text.left - rowBox.left)
		};
	});

async function openFilters(page: Page, clubsOn: boolean) {
	await page.goto(`/explore?show=heat${clubsOn ? '&clubs=1' : ''}`);
	await page.getByTestId('explore-filters-toggle').click();
	// Compare settled sizes, not a frame of the thumb sliding.
	await page.addStyleTag({ content: '*, *::before { transition: none !important; }' });
}

test.describe('ListRow switch inside .editor-form', () => {
	for (const colorScheme of ['light', 'dark'] as const) {
		for (const on of [true, false]) {
			test(`draws at full size, ${on ? 'on' : 'off'}, ${colorScheme}`, async ({ page }) => {
				await page.emulateMedia({ colorScheme });
				await openFilters(page, on);

				const inside = page.getByTestId('explore-filter-clubs');
				const outside = page.getByTestId(on ? 'explore-layer-heat' : 'explore-layer-races');
				await expect(inside).toBeChecked({ checked: on });
				await expect(outside).toBeChecked({ checked: on });
				// The pair only means something while one is in the layer and one is not.
				expect(await inside.evaluate((el) => !!el.closest('.editor-form'))).toBe(true);
				expect(await outside.evaluate((el) => !!el.closest('.editor-form'))).toBe(false);

				for (const dir of ['ltr', 'rtl']) {
					await page.evaluate((d) => document.documentElement.setAttribute('dir', d), dir);
					const got = await drawn(inside);
					expect(got, dir).toEqual(await drawn(outside));
					expect(got.width, dir).toBeGreaterThanOrEqual(40);
				}
			});
		}
	}
});

test.describe('ListRow switch on a preferences page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('draws its track, not a 2 px line', async ({ page }) => {
		await page.goto('/settings/privacy');
		const switches = page.locator('.prefs-page input.lr-switch');
		await expect(switches.first()).toBeVisible({ timeout: 15_000 });
		for (const input of await switches.all()) {
			expect((await drawn(input)).width).toBeGreaterThanOrEqual(40);
		}
	});
});
