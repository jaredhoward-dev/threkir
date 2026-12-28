import type { Page } from '@playwright/test';

/// Longer than the band's `DOUBLE_TAP_MS`: a second press sooner than that is
/// the second half of a double tap and is refused (decisions § 3444).
const BETWEEN_SETS_MS = 320;

/// Press Complete or Skip the way a person does, one set at a time.
export async function pressStep(page: Page, step: 'complete' | 'skip'): Promise<void> {
	await page.getByTestId(`gym-step-${step}`).click();
	const pressed = await page.evaluate(() => performance.now());
	await page.waitForFunction(
		([at, gap]) => performance.now() - at > gap,
		[pressed, BETWEEN_SETS_MS] as const
	);
}
