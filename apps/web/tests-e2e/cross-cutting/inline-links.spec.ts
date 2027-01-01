import type { Locator } from '@playwright/test';
import { expect, test } from '../fixtures/test';

/**
 * WCAG 1.4.1: a link inside a sentence is told from the words by an underline,
 * not by colour alone. `inline_link_guard.test.ts` reads the rules out of the
 * source; this reads what the browser makes of them, on a page that relies on
 * the shared rule alone and on ones whose component colours the link itself.
 */

const line = (link: Locator) => link.evaluate((el) => getComputedStyle(el).textDecorationLine);

test.describe('links inside a sentence', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	for (const path of ['/privacy', '/terms', '/health-data-notice']) {
		test(`${path} underlines every link in its text`, async ({ page }) => {
			await page.goto(path);
			const links = page.locator('.legal-page').locator('p a, li a');
			await expect(links.first()).toBeVisible();
			const lines = await links.evaluateAll((els) =>
				els.map((el) => `${getComputedStyle(el).textDecorationLine} ${el.textContent?.trim()}`),
			);
			expect(lines.length).toBeGreaterThan(2);
			expect(lines.filter((l) => !l.startsWith('underline'))).toEqual([]);
		});
	}

	test('the comparison page underlines a link its own style colours, and leaves buttons alone', async ({
		page,
	}) => {
		await page.goto('/compare');
		const clubs = page.locator('.cmp-footer').getByRole('link', { name: 'Clubs' });
		await expect(clubs).toBeVisible();
		expect(await line(clubs)).toBe('underline');
		for (const button of await page.locator('main a.btn, main a.btn-primary').all()) {
			expect(await line(button)).toBe('none');
		}
	});
});
