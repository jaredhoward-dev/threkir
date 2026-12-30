import { expect, type Page } from '@playwright/test';

/**
 * A club event's occasional actions (Add to calendar, Edit, the cancels,
 * Report, Delete) are rows of one menu in its hero. Picking a row closes the
 * menu, so a spec opens it before each row it reads or clicks. A press before
 * the page hydrates opens nothing, hence the retry.
 */
export async function openEventActions(page: Page): Promise<void> {
	const trigger = page.getByTestId('event-actions-trigger');
	await expect(async () => {
		if ((await trigger.getAttribute('aria-expanded')) !== 'true') await trigger.click();
		await expect(page.getByRole('menu')).toBeVisible({ timeout: 1_000 });
	}).toPass({ timeout: 15_000 });
}

/** Closes the menu after a spec has only read its rows. */
export async function closeEventActions(page: Page): Promise<void> {
	await page.keyboard.press('Escape');
	await expect(page.getByRole('menu')).toHaveCount(0);
}
