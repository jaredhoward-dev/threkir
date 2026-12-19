import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { USER_A } from '../fixtures/users';

/**
 * Issue #1374, owner decision 1: the segment catalogue is no longer a
 * run-surface tab. Routes is Mine · Explore, Explore has Routes · Segments,
 * and `/segments` stays its own URL, the catalogue as a list, shown with
 * Routes marked in the strip, the same tab names and order as the mobile
 * Fitness hub. Explore's Routes is the Explore map (issue #1558).
 *
 * Issue #1642: on a wide screen Explore's Routes and Segments are one page,
 * the Explore map's list and map under this same header (`under=routes`), so
 * Mine is one click away from either. The catalogue is a link from Segments.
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
		// The catalogue is a page under Segments, not the Segments view itself.
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute('aria-current', 'true');
	});

	test('Routes on /segments opens the Explore map with Routes on, and ?view=list is the same list', async ({ page }) => {
		await page.goto('/segments?view=list');
		await expect(page).toHaveURL(/\/segments\?view=list$/);
		await expect(page.getByTestId('segment-catalogue-search')).toBeVisible({ timeout: 10_000 });

		await page
			.getByTestId('routes-explore-kind')
			.getByRole('link', { name: 'Routes', exact: true })
			.click();
		await page.waitForURL(/\/explore\?show=routes&under=routes$/, { timeout: 10_000 });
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
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute(
			'href',
			'/explore?show=segments&under=routes'
		);
		await expect(page.getByTestId('routes-explore-segments')).not.toHaveAttribute('aria-current', 'page');
	});

	test('Explore keeps the header: Mine is one click away, and Routes and Segments are one page', async ({ page }) => {
		await page.goto('/routes');
		const nav = page.getByTestId('routes-view-nav');
		await nav.getByRole('link', { name: 'Explore', exact: true }).click();
		await page.waitForURL(/\/explore\?show=routes&under=routes$/, { timeout: 10_000 });

		// The same strip and views as /routes stand above the list and the map.
		const head = page.getByTestId('explore-run-surface');
		await expect(head.locator('nav.surface-tabs').getByRole('link')).toHaveText(
			['Runs', 'Plans', 'Races & courses', 'Routes'],
			{ timeout: 10_000 }
		);
		await expect(page.getByTestId('routes-explore-routes')).toHaveAttribute('aria-current', 'page');
		await expect(page.getByRole('heading', { level: 1 })).toHaveCount(1);
		// The search is a toolbar row, not a bar over the map.
		await expect(page.getByTestId('explore-toolbar').getByTestId('explore-search')).toBeVisible();

		// Segments is the same page with the other layer on.
		await page.getByTestId('routes-explore-segments').click();
		await page.waitForURL(/\/explore\?show=segments&under=routes$/, { timeout: 10_000 });
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute('aria-current', 'page');
		await expect(page.getByTestId('explore-summary')).toHaveText('Segments');
		await expect(page.getByTestId('routes-segment-catalogue')).toHaveAttribute('href', '/segments');

		// A filter change keeps the header.
		await page.getByTestId('routes-explore-routes').click();
		await page.waitForURL(/\/explore\?show=routes&under=routes$/, { timeout: 10_000 });

		await page.getByTestId('routes-view-nav').getByRole('link', { name: 'Mine', exact: true }).click();
		await page.waitForURL(/\/routes$/, { timeout: 10_000 });
	});

	test('Explore opened as itself, or on a phone, has no run-surface header', async ({ page }) => {
		await page.goto('/explore?show=routes');
		await expect(page.getByTestId('explore-search')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('explore-run-surface')).toHaveCount(0);

		await page.setViewportSize({ width: 360, height: 740 });
		await page.goto('/explore?show=routes&under=routes');
		await expect(page.getByTestId('explore-search')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('explore-run-surface')).toHaveCount(0);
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
