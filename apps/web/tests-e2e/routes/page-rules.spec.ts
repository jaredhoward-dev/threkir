import { expect, test } from '../fixtures/test';

import { RUNNER_PUBLIC_ROUTE_ID } from '../fixtures/seeded-data';
import { USER_A, USER_B } from '../fixtures/users';
import { openRouteActions } from '../fixtures/route-actions';

/**
 * /routes/[id] against the map page layout rules (issue #1631), on the
 * rendered page: its actions are rows of one menu in the heading, Report
 * among them (rule 5), and it fills one button whichever form is open
 * (rule 6). The recorded track keeps the map library's own controls, so the
 * page has no control stack to seat; the 3D preview's is measured in
 * course-preview-3d.spec.ts. The page has no sheet and nothing fixed to the
 * viewport's foot.
 *
 * A reader who has not accepted map tiles also sees the map's filled Load map
 * (an open owner choice), so the count allows for that card.
 */

const WIDTH = 390;

test.describe('/routes/[id] — page actions and the one filled button', () => {
	test.use({ viewport: { width: WIDTH, height: 844 } });

	test('the owner sees one filled button at rest and with the details editor open', async ({ browser }) => {
		const ctx = await browser.newContext({
			storageState: USER_A.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/routes/${RUNNER_PUBLIC_ROUTE_ID}`);
			const preview = page.getByTestId('course-preview-open');
			await expect(preview).toBeVisible({ timeout: 15_000 });
			const filled = page.locator('main .btn-primary:visible');
			const consent = await page.getByRole('button', { name: 'Load map', exact: true }).count();

			await expect(preview).toHaveClass(/btn-primary/);
			await expect(filled).toHaveCount(1 + consent);

			const heading = page.locator('header .actions');
			await expect(heading.getByTestId('route-actions-trigger')).toBeVisible();
			await expect(heading.getByRole('link')).toHaveCount(0);
			for (const id of ['route-share-btn', 'route-report-btn']) {
				await expect(page.getByTestId(id)).toHaveCount(0);
			}

			await openRouteActions(page);
			const panel = await page.getByRole('menu').boundingBox();
			expect(panel).toBeTruthy();
			if (panel) {
				expect(panel.x).toBeGreaterThanOrEqual(0);
				expect(panel.x + panel.width).toBeLessThanOrEqual(WIDTH);
			}
			await expect(page.getByRole('menu').getByTestId('route-share-btn')).toBeVisible();
			await page.keyboard.press('Escape');
			await expect(page.getByRole('menu')).toHaveCount(0);

			await page.getByTestId('route-edit-details').click();
			const form = page.getByTestId('route-details-form');
			await expect(form).toBeVisible();
			await expect(preview).not.toHaveClass(/btn-primary/);
			await expect(form.locator('button[type="submit"]')).toHaveClass(/btn-primary/);
			await expect(filled).toHaveCount(1 + consent);
		} finally {
			await ctx.close();
		}
	});

	test('a signed-in reader finds Report in the menu, and the review Submit takes the fill while its form is open', async ({
		browser,
	}) => {
		const ctx = await browser.newContext({
			storageState: USER_B.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/routes/${RUNNER_PUBLIC_ROUTE_ID}`);
			const preview = page.getByTestId('course-preview-open');
			await expect(preview).toBeVisible({ timeout: 15_000 });
			const filled = page.locator('main .btn-primary:visible');
			const consent = await page.getByRole('button', { name: 'Load map', exact: true }).count();

			await expect(page.getByTestId('route-report-btn')).toHaveCount(0);
			await expect(page.getByRole('button', { name: 'Report this route', exact: true })).toHaveCount(0);
			await expect(filled).toHaveCount(1 + consent);

			await page.getByTestId('route-review-toggle').click();
			const submit = page.getByTestId('route-review-submit');
			await expect(submit).toHaveClass(/btn-primary/);
			await expect(preview).not.toHaveClass(/btn-primary/);
			await expect(filled).toHaveCount(1 + consent);
			await page.getByTestId('route-review-toggle').click();
			await expect(preview).toHaveClass(/btn-primary/);

			await openRouteActions(page);
			await page.getByRole('menu').getByTestId('route-report-btn').click();
			await expect(page.locator('.modal', { hasText: /Report/ })).toBeVisible({ timeout: 5_000 });
		} finally {
			await ctx.close();
		}
	});
});
