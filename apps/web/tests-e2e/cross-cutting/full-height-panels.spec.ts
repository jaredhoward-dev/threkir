import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { RUNNER_PUBLIC_ROUTE_ID } from '../fixtures/seeded-data';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * A page one screen tall scrolls in its panel, never as a whole.
 *
 * `.visually-hidden` text is `position: absolute`. In a scrolling panel that is
 * not itself positioned it belongs to the page, so the elevation chart's
 * summary, below the fold of /runs/[id]'s panel, made the page scroll into an
 * empty strip.
 */

/** Page height past the viewport, with hidden text at the panel's far end. */
async function pageOverflow(page: Page, panel: string): Promise<number> {
	await expect(page.locator(panel)).toBeVisible({ timeout: 15_000 });
	return page.locator(panel).evaluate((el) => {
		const filler = document.createElement('div');
		filler.style.cssText = 'height: 3000px; flex-shrink: 0';
		const hidden = document.createElement('p');
		hidden.className = 'visually-hidden';
		hidden.textContent = 'hidden';
		el.append(filler, hidden);
		if (el.scrollHeight <= el.clientHeight) throw new Error('the panel does not scroll');
		return document.documentElement.scrollHeight - window.innerHeight;
	});
}

test.describe('full-height panels', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 1280, height: 720 } });

	test('a run page does not scroll past its panels', async ({ page }) => {
		const runId = await insertRun({
			user_id: USER_A.id,
			distance_m: 9_000,
			duration_s: 2_700,
			activity_type: 'run'
		});
		try {
			await page.goto(`/runs/${runId}`);
			expect(await pageOverflow(page, '.stats-panel')).toBe(0);
		} finally {
			await deleteRun(runId);
		}
	});

	test('a saved route page does not scroll past its panels', async ({ page }) => {
		await page.goto(`/routes/${RUNNER_PUBLIC_ROUTE_ID}`);
		expect(await pageOverflow(page, '.stats-panel')).toBe(0);
	});

	test('the route builder does not scroll past its panels', async ({ page }) => {
		await page.goto('/routes/new');
		expect(await pageOverflow(page, '.builder-layout .sidebar')).toBe(0);
	});
});
