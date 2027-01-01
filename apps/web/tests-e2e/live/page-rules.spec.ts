import type { Page } from '@playwright/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { expectHeadingRowAboveMap } from '../fixtures/map-page-rules';
import { deleteRun, insertLivePings, insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * /live/[id] against the map page layout rules (issue #1631) on a phone: only
 * the control stack stands on the map (rule 3), the page has no actions of
 * its own to put in a menu (rule 5), and it fills at most one button, the
 * next thing its reader came to do (rule 6). Its seat and its sheet's foot
 * are measured in recenter.spec.ts.
 */

const PHONE = { width: 390, height: 844 };

async function plantLiveRun() {
	const runId = await insertRun({
		user_id: USER_A.id,
		started_at: new Date(Date.now() - 5 * 60 * 1000).toISOString(),
		distance_m: 5_000,
		duration_s: 3_600,
		is_public: true,
	});
	await insertLivePings({
		run_id: runId,
		user_id: USER_A.id,
		points: [{ lat: -37.816, lng: 144.97, distance_m: 1_000, elapsed_s: 300 }],
	});
	return runId;
}

async function openLive(page: Page, runId: string) {
	await page.goto(`/live/${runId}`);
	await expect(page.locator('.live-badge')).toHaveClass(/active/, { timeout: 15_000 });
	await expect(page.locator('.live-map .maplibregl-canvas')).toBeVisible({ timeout: 15_000 });
}

test.beforeEach(async ({ context }) => {
	await acceptCookieConsent(context);
});

test.describe('/live/[id] page rules, a viewer', () => {
	test.use({ storageState: { cookies: [], origins: [] }, viewport: PHONE });

	test('only the stack is on the map, and a run being watched fills nothing and has no page actions', async ({ page }) => {
		const runId = await plantLiveRun();
		try {
			await openLive(page, runId);
			const stack = page.getByTestId('live-controls');
			await expect(stack).toBeVisible();
			await expect(page.locator('.live-map-wrap').locator('button:visible, a.btn:visible')).toHaveCount(
				await stack.locator('button:visible').count(),
			);
			await expect(page.locator('.btn-primary:visible')).toHaveCount(0);
			await expect(page.locator('.live-header').locator('button, a:not(.live-logo)')).toHaveCount(0);
			await expectHeadingRowAboveMap(page.locator('.live-map-wrap'));
		} finally {
			await deleteRun(runId);
		}
	});

	test('a finished run fills View full run alone', async ({ page }) => {
		const runId = await insertRun({
			user_id: USER_A.id,
			started_at: new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString(),
			distance_m: 5_000,
			duration_s: 1_800,
			is_public: true,
			concluded_at: new Date(Date.now() - 60 * 60 * 1000).toISOString(),
		});
		try {
			await page.goto(`/live/${runId}`);
			await expect(page.getByTestId('conclusion-card')).toBeVisible({ timeout: 15_000 });
			const filled = page.locator('.btn-primary:visible');
			await expect(filled).toHaveCount(1);
			await expect(filled).toHaveAttribute('href', `/share/run/${runId}`);
		} finally {
			await deleteRun(runId);
		}
	});
});

test.describe('/live/[id] page rules, the runner', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: PHONE });

	test('the runner sees one filled button, the expected return', async ({ page }) => {
		const runId = await plantLiveRun();
		try {
			await openLive(page, runId);
			await expect(page.getByTestId('expected-return-set')).toBeAttached({ timeout: 15_000 });
			const filled = page.locator('.btn-primary');
			await expect(filled).toHaveCount(1);
			await expect(filled).toHaveAttribute('data-testid', 'expected-return-set');
		} finally {
			await deleteRun(runId);
		}
	});
});
