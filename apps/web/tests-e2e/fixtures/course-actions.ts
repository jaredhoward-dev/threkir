import { expect, type Page } from '@playwright/test';

/**
 * "Report a problem with this course" is a row of the course page's menu. A
 * press before the page hydrates opens nothing, hence the retry.
 */
export async function openCourseReport(page: Page): Promise<void> {
	const trigger = page.getByTestId('park-course-actions-trigger');
	await expect(async () => {
		if ((await trigger.getAttribute('aria-expanded')) !== 'true') await trigger.click();
		await expect(page.getByRole('menu')).toBeVisible({ timeout: 1_000 });
	}).toPass({ timeout: 15_000 });
	await page.getByRole('menu').getByTestId('park-course-report').click();
}
