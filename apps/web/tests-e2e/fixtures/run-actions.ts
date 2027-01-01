import { expect, type Locator, type Page } from '@playwright/test';

type RunAction = 'run-edit' | 'run-share-btn' | 'run-audience-btn' | 'run-make-private' | 'run-share-image' | 'run-save-as-route' | 'run-download-gpx' | 'run-delete' | 'run-report';

/**
 * A run page's actions are rows of one menu in its heading (issue #1631
 * rule 5). Picking a row closes the menu, so a spec opens it before each row
 * it reads or clicks. A press before the page hydrates opens nothing, hence
 * the retry.
 */
export async function openRunActions(page: Page): Promise<Locator> {
	const trigger = page.getByTestId('run-actions-trigger');
	const menu = page.getByRole('menu', { name: 'Run actions' });
	await expect(async () => {
		if ((await trigger.getAttribute('aria-expanded')) !== 'true') await trigger.click();
		await expect(menu).toBeVisible({ timeout: 1_000 });
	}).toPass({ timeout: 15_000 });
	return menu;
}

export async function runAction(page: Page, action: RunAction): Promise<Locator> {
	return (await openRunActions(page)).getByTestId(action);
}

export async function pickRunAction(page: Page, action: RunAction): Promise<void> {
	const row = await runAction(page, action);
	await expect(row).not.toHaveAttribute('aria-disabled', 'true');
	await row.click();
}
