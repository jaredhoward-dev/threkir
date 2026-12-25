import { expect, type Page } from '@playwright/test';

/**
 * The route page's occasional actions (Share, Send, the audience, Compare,
 * the exports, Report, Delete) are rows of one menu in its heading. Picking a
 * row closes the menu, so a spec opens it before each row it reads or clicks.
 * A press before the page hydrates opens nothing, hence the retry.
 */
export async function openRouteActions(page: Page): Promise<void> {
	const trigger = page.getByTestId('route-actions-trigger');
	await expect(async () => {
		if ((await trigger.getAttribute('aria-expanded')) !== 'true') await trigger.click();
		await expect(page.getByRole('menu')).toBeVisible({ timeout: 1_000 });
	}).toPass({ timeout: 15_000 });
}
