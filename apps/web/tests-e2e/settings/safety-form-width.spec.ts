import { openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/** The add-a-contact fields once shared a phone's row with the button and were 20 px wide. */
test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

for (const px of [16, 32]) {
	test(`a safety contact can be typed in on a phone at ${px} px text`, async ({ page }) => {
		await openAtTextSize(page, '/settings/safety', px, page.getByTestId('safety-contact-list'));
		for (const id of ['safety-email-input', 'safety-phone-input']) {
			const input = page.getByTestId(id);
			await expect(input).toBeVisible({ timeout: 15_000 });
			expect((await input.boundingBox())!.width, id).toBeGreaterThanOrEqual(9 * px);
		}
		const button = (await page.getByTestId('safety-add-button').boundingBox())!;
		expect(button.x + button.width).toBeLessThanOrEqual(390);
	});
}
