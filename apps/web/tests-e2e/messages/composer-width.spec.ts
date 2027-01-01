import { openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * The message box beside the photo and Send buttons. On a phone the page kept a
 * desktop's side margins and the three stayed on one row, which left the box
 * 26 px wide at the usual text size.
 */
test.use({ storageState: USER_B.storageStatePath, viewport: { width: 390, height: 844 } });

for (const px of [16, 24, 32]) {
	test(`a message can be typed in on a phone at ${px} px text`, async ({ page }) => {
		await openAtTextSize(page, `/messages/${USER_A.id}`, px);
		const box = page.locator('.composer textarea');
		await expect(box).toBeVisible({ timeout: 15_000 });
		expect((await box.boundingBox())!.width).toBeGreaterThanOrEqual(8 * px);
		const send = (await page.locator('.composer .btn-primary').boundingBox())!;
		expect(send.x + send.width).toBeLessThanOrEqual(390);
	});
}
