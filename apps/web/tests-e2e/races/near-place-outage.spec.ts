import { expect, test } from '../fixtures/test';

import { geocoderFindsNothing, geocoderIsDown } from '../fixtures/geocoder';
import { USER_A } from '../fixtures/users';

/**
 * "Near a place" on the race list and on Discover: a lookup that fails says
 * so and offers another try, and a place that does not exist says that
 * instead (decisions § 3300).
 */

const OUTAGE = "Place lookup isn't working right now. Try again in a moment.";
const NO_MATCH = "Couldn't find that place.";

test.describe('Near a place during a lookup outage', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const { id, path } of [
		{ id: 'races', path: '/races' },
		{ id: 'discover', path: '/social?tab=events' },
	]) {
		test(`${id}: an outage offers Try again, which then reads as no match`, async ({ page }) => {
			await geocoderIsDown(page);
			await page.goto(path);
			await page.getByTestId(`${id}-filters-toggle`).click({ timeout: 10_000 });
			const sheet = page.getByRole('dialog');
			await sheet.getByTestId(`${id}-near`).fill('Zzyzx');

			const retry = sheet.getByTestId(`${id}-near-retry`);
			await expect(retry).toBeVisible({ timeout: 10_000 });
			await expect(sheet.getByText(OUTAGE)).toBeVisible();
			await expect(sheet.getByText(NO_MATCH)).toHaveCount(0);

			await geocoderFindsNothing(page);
			await retry.click();
			await expect(sheet.getByText(NO_MATCH)).toBeVisible({ timeout: 10_000 });
			await expect(retry).toHaveCount(0);
			await expect(sheet.getByTestId(`${id}-near`)).toBeFocused();
		});
	}
});
