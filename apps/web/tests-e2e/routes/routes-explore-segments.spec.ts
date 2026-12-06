import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { USER_A } from '../fixtures/users';

/**
 * Issue #1374, owner decision 1: the segment catalogue is no longer a
 * run-surface tab. Routes is Mine · Explore, Explore has Routes · Segments,
 * and `/segments` stays its own URL, the catalogue as a list, shown with
 * Routes marked in the strip, the same tab names and order as the mobile
 * Fitness hub. Explore's Routes is the Explore map (issue #1558).
 */
test.describe('Routes → Explore → Segments', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('the strip has no Segments tab and marks Routes on /segments', async ({ page }) => {
		await page.goto('/segments');
		const strip = page.locator('nav.surface-tabs');
		await expect(strip).toBeVisible({ timeout: 10_000 });
		await expect(strip.getByRole('link')).toHaveText(['Runs', 'Plans', 'Races & courses', 'Routes']);
		await expect(strip.getByRole('link', { name: 'Routes', exact: true })).toHaveAttribute(
			'aria-current',
			'page'
		);
		const nav = page.getByTestId('routes-view-nav');
		await expect(nav.getByRole('link', { name: 'Explore', exact: true })).toHaveAttribute(
			'aria-current',
			'true'
		);
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute('aria-current', 'page');
	});

	test('Routes on /segments opens the Explore map with Routes on, and ?view=list is the same list', async ({ page }) => {
		await page.goto('/segments?view=list');
		await expect(page).toHaveURL(/\/segments\?view=list$/);
		await expect(page.getByTestId('segment-catalogue-search')).toBeVisible({ timeout: 10_000 });

		await page
			.getByTestId('routes-explore-kind')
			.getByRole('link', { name: 'Routes', exact: true })
			.click();
		await page.waitForURL(/\/explore\?show=routes$/, { timeout: 10_000 });
		await expect(page.getByTestId('explore-summary')).toHaveText('Routes', { timeout: 10_000 });
	});

	test('Mine from /segments returns to the route library', async ({ page }) => {
		await page.goto('/segments');
		await page
			.getByTestId('routes-view-nav')
			.getByRole('link', { name: 'Mine', exact: true })
			.click();
		await page.waitForURL(/\/routes$/, { timeout: 10_000 });
		await expect(
			page.getByTestId('routes-view-nav').getByRole('link', { name: 'Mine', exact: true })
		).toHaveAttribute('aria-current', 'page');
		// The catalogue keeps its door under Mine: Explore's map has no copy of this nav.
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute('href', '/segments');
		await expect(page.getByTestId('routes-explore-segments')).not.toHaveAttribute('aria-current', 'page');
	});

	test('at a phone width the view menu and the strip stay inside the page', async ({ page }) => {
		await page.setViewportSize({ width: 360, height: 740 });
		await page.goto('/segments');
		// The two view rows give way to one menu (decisions § 2611).
		await expect(page.getByTestId('routes-view-menu-button')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('routes-explore-kind')).toBeHidden();
		await page.getByTestId('routes-view-menu-button').click();
		await expect(page.getByTestId('routes-view-menu-routes')).toHaveAttribute('href', '/explore?show=routes');
		await expect(page.getByTestId('routes-view-menu-segments')).toHaveAttribute('aria-current', 'page');
		const overflow = await page.evaluate(
			() => document.documentElement.scrollWidth - document.documentElement.clientWidth
		);
		expect(overflow, 'the page scrolls sideways').toBeLessThanOrEqual(0);
	});
});
