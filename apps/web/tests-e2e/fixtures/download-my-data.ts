import type { Page } from '@playwright/test';

/**
 * The Download my data screen (/settings/account/data, decisions § 3083):
 * pick one of its two choices and press its one button, or open Other
 * formats for the older downloads.
 */

export async function chooseRunsList(page: Page): Promise<void> {
	await page.getByTestId('download-list').check();
	await page.getByTestId('download-my-data-button').click();
}

export async function chooseEverything(page: Page): Promise<void> {
	await page.getByTestId('download-everything').check();
	await page.getByTestId('download-my-data-button').click();
}

export async function openOtherFormats(page: Page): Promise<void> {
	const details = page.getByTestId('other-formats');
	if ((await details.getAttribute('open')) === null) await details.locator('summary').click();
}
