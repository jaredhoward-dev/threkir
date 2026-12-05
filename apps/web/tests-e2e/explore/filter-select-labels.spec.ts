import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * Accessible-name pins for Explore's filter and sort selects (UX-hunt web #4):
 * an unnamed `<select>` is announced as a bare combobox. The lens, distance
 * and surface live in the Filters sheet (issue #1558), and the sort in the
 * list; each is named by its label.
 */
test.describe("Explore's filter selects have accessible names", () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('lens, distance, surface and sort each expose an accessible name', async ({ page }) => {
		await page.goto('/explore?show=routes&view=list');
		await expect(page.getByRole('combobox', { name: 'Sort' })).toBeVisible({ timeout: 10_000 });

		await page.getByTestId('explore-filters-toggle').click();
		const sheet = page.getByTestId('explore-filters-panel');
		await expect(sheet.getByRole('combobox', { name: 'Which routes' })).toBeVisible();
		await expect(sheet.getByRole('combobox', { name: 'Filter by distance' })).toBeVisible();
		await expect(sheet.getByRole('combobox', { name: 'Filter by surface' })).toBeVisible();
	});

	test('no filter combobox is left without an accessible name', async ({ page }) => {
		await page.goto('/explore?show=routes%2Cheat');
		await page.getByTestId('explore-filters-toggle').click();
		const sheet = page.getByTestId('explore-filters-panel');
		// Lens, distance, surface, and Heat's source (signed in).
		await expect(sheet.getByRole('combobox')).toHaveCount(4, { timeout: 10_000 });
		for (const box of await sheet.getByRole('combobox').all()) {
			await expect(box).toHaveAccessibleName(/.+/);
		}
	});
});
