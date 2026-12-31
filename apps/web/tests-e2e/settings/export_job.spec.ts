import type { Page, Route } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { USER_C_PRO } from '../fixtures/users';
import { chooseEverything, chooseRunsList } from '../fixtures/download-my-data';

/**
 * /settings/account/data — the QUEUED Art 20 export rail, end to end against
 * a real Go worker and a real Storage stack (decisions.md § 717 / § 724).
 *
 * Every other export spec runs against the `export-data` Edge Function
 * fallback, because PUBLIC_EXPORT_HUB_URL is unset in the main config's
 * dev server. This one is the opposite: playwright.exporthub.config.ts
 * boots the worker and points a dev server at it, so what runs here is
 * the enqueue, the worker's own claim off the `jobs` queue, the tus
 * upload into the `exports` bucket, and the signed URL minted at the
 * moment the subject asks for it. § 717 shipped with none of that
 * observed against a live stack; this is that observation.
 *
 * Signed in as the PRO seed user, and that is about quota rather than
 * about tier: an export costs a `check_rate_limit_tiered` token, free
 * allows 2/h and pro 8/h, and this lane retries once on CI. Two runs of
 * a one-token journey would sit exactly on the free ceiling with no
 * headroom, and a 429 would read as a broken rail rather than as an
 * exhausted quota. Nothing here depends on the tier otherwise.
 */

const HUB_URL = `http://127.0.0.1:${process.env.EXPORTHUB_E2E_PORT ?? '8098'}`;

test.describe('/settings/account/data — queued export rail', () => {
	test.use({ storageState: USER_C_PRO.storageStatePath });

	test('an export is queued, survives a reload, and lands as a real archive', async ({
		page
	}) => {
		// One journey rather than three tests on purpose: each enqueue
		// spends a quota token, and the properties below are stages of
		// one export rather than independent facts about three.
		await page.goto('/settings/account/data');

		await chooseEverything(page);

		// The click returns immediately with a job to watch. If this rail
		// were still synchronous the page would sit here holding a
		// connection until the archive finished.
		const state = page.getByTestId('export-job-state');
		await expect(state).toBeVisible();
		await expect(state).toContainText(/building|ready/i);

		// The property the whole queued rail exists for: the page keeps no
		// job id — the status endpoint answers for the subject's LATEST
		// export — so a reload (or, on the phone, an app the OS killed)
		// finds its way back from the server alone.
		await page.reload();
		await expect(page.getByTestId('export-job-state')).toBeVisible({
			timeout: 30_000
		});
		await expect(page.getByTestId('export-job-state')).toContainText(
			/building|ready/i
		);

		// The worker claims off a 2-second poll and builds with nothing
		// attached to the browser.
		const download = page.getByTestId('export-job-download');
		await expect(download).toBeVisible({ timeout: 150_000 });

		const href = await download.getAttribute('href');
		expect(href, 'a ready job must carry a signed URL').toBeTruthy();
		expect(href!).toMatch(/^https?:\/\//);

		// The link is a real object, not a path the page dressed up as
		// one: fetch it and check the archive's own magic bytes.
		const res = await page.request.get(href!);
		expect(res.status()).toBe(200);
		const body = await res.body();
		expect(body.length).toBeGreaterThan(0);
		expect(body.subarray(0, 2).toString('latin1')).toBe('PK');
	});

	test('the synchronous rail is gone from the service', async ({ request }) => {
		// § 724 deleted POST /v1/export. Asserted against the running
		// binary rather than against the source, because a route that is
		// still mounted answers even when nothing in the repo calls it.
		// Costs no quota: the route does not exist, so nothing is charged.
		const res = await request.post(`${HUB_URL}/v1/export`, {
			data: { format: 'csv' },
			failOnStatusCode: false
		});
		expect(res.status()).toBe(404);

		// And the queued rail on the same service is up, so the 404 above
		// is the route being absent rather than the worker being down.
		const health = await request.get(`${HUB_URL}/health`);
		expect(health.ok()).toBe(true);
	});
});

/**
 * The screen's other states, with the service's two endpoints answered here.
 * The worker cannot be made to fail, expire or refuse on demand, and none of
 * these spends a quota token.
 */

const CORS = {
	'access-control-allow-origin': '*',
	'access-control-allow-headers': 'authorization, content-type',
	'access-control-allow-methods': 'GET, POST, OPTIONS'
};

async function answer(route: Route, status: number, body: unknown): Promise<void> {
	if (route.request().method() === 'OPTIONS') {
		await route.fulfill({ status: 204, headers: CORS });
		return;
	}
	await route.fulfill({
		status,
		headers: CORS,
		contentType: 'application/json',
		body: JSON.stringify(body)
	});
}

async function latestExportIs(page: Page, job: () => Record<string, unknown>): Promise<void> {
	await page.route(`${HUB_URL}/v1/export/jobs/latest`, (route) => answer(route, 200, job()));
}

test.describe('/settings/account/data — every state of the screen', () => {
	test.use({ storageState: USER_C_PRO.storageStatePath });

	test('getting ready says how to wait and offers nothing to press', async ({ page }) => {
		await latestExportIs(page, () => ({ status: 'running', format: 'backup', job_id: 'job-1' }));
		await page.goto('/settings/account/data');

		const state = page.getByTestId('export-job-state');
		await expect(state).toHaveAttribute('data-state', 'gettingReady');
		await expect(state).toContainText(/Getting .*ready/);
		await expect(state).toContainText("You can close Threkir. We'll tell you when it's ready.");
		await expect(page.getByTestId('download-my-data-button')).toBeDisabled();
		await expect(state.getByRole('button')).toHaveCount(0);
	});

	test('ready offers Save, the date it goes, what is inside and the Strava steps', async ({
		page
	}) => {
		const url = `${HUB_URL}/signed/threkir-everything.zip`;
		await latestExportIs(page, () => ({
			status: 'ready',
			format: 'backup',
			job_id: 'job-1',
			url,
			expires_in: 600,
			count: 3,
			total: 3,
			complete: true,
			finished_at: '2026-12-01T10:00:00Z'
		}));
		await page.goto('/settings/account/data');

		const state = page.getByTestId('export-job-state');
		await expect(state).toHaveAttribute('data-state', 'ready');
		const save = page.getByTestId('export-job-download');
		await expect(save).toHaveText(/Save to my computer/);
		await expect(save).toHaveAttribute('href', url);
		await expect(state).toContainText(/Kept until .*8.*2026/);

		await expect(state.locator('ul.inside > li')).toHaveCount(4);
		const steps = page.getByTestId('strava-steps');
		await steps.locator('summary').click();
		await expect(steps.locator('ol > li')).toHaveCount(3);
		await expect(steps).toContainText('15 files');

		// One filled button: Save. Download steps back to an outline.
		await expect(save).toHaveClass(/btn-primary/);
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-outline/);
	});

	test('a list of my runs that fails beside a ready download stays as a line under it', async ({
		page,
		mockRoute
	}) => {
		const url = `${HUB_URL}/signed/threkir-everything.zip`;
		await latestExportIs(page, () => ({
			status: 'ready',
			format: 'backup',
			job_id: 'job-1',
			url,
			expires_in: 600,
			count: 3,
			total: 3,
			complete: true,
			finished_at: '2026-12-01T10:00:00Z'
		}));
		let failing = true;
		await mockRoute(page, '**/rest/v1/runs*', async (route) => {
			if (failing && route.request().method() === 'GET') {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated runs read failure' })
				});
				return;
			}
			await route.fallback();
		});
		await page.goto('/settings/account/data');

		const state = page.getByTestId('export-job-state');
		await expect(state).toHaveAttribute('data-state', 'ready');
		await chooseRunsList(page);

		// The ready download keeps its card and its one filled button.
		const line = page.getByTestId('list-export-failed');
		await expect(line).toContainText(/Export failed:/);
		await expect(line).toHaveAttribute('role', 'status');
		await expect(state).toHaveAttribute('data-state', 'ready');
		await expect(page.getByTestId('export-job-download')).toHaveAttribute('href', url);
		await expect(page.locator('.toast-error')).toHaveCount(0);

		failing = false;
		const downloadPromise = page.waitForEvent('download');
		await page.getByTestId('download-my-data-button').click();
		await downloadPromise;
		await expect(line).toHaveCount(0);
		await expect(state).toHaveAttribute('data-state', 'ready');
	});

	test('a failed download says so, and Try again asks for a new one', async ({
		page,
		mockRoute
	}) => {
		let status = 'failed';
		const asked: unknown[] = [];
		await latestExportIs(page, () => ({ status, format: 'backup', job_id: 'job-1' }));
		await mockRoute(page, `${HUB_URL}/v1/export/jobs`, async (route) => {
			if (route.request().method() === 'POST') {
				asked.push(route.request().postDataJSON());
				status = 'queued';
			}
			await answer(route, 202, { status: 'queued', format: 'backup', job_id: 'job-2' });
		});
		await page.goto('/settings/account/data');

		const state = page.getByTestId('export-job-state');
		await expect(state).toHaveAttribute('data-state', 'failed');
		await expect(page.getByTestId('export-job-failed')).toHaveText(
			'Your download could not be made. Nothing in your account changed.'
		);
		await expect(page.getByTestId('export-job-retry')).toHaveClass(/btn-primary/);
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-outline/);

		await page.getByTestId('export-job-retry').click();
		await expect(state).toHaveAttribute('data-state', 'gettingReady');
		await expect(state).toBeFocused();
		expect(asked).toEqual([{ format: 'backup', fresh: true }]);
		await expect(state).toBeFocused();
	});

	test('a download that has gone says so and offers a new one', async ({ page, mockRoute }) => {
		let status = 'expired';
		await latestExportIs(page, () => ({ status, format: 'backup', job_id: 'job-1' }));
		await mockRoute(page, `${HUB_URL}/v1/export/jobs`, async (route) => {
			if (route.request().method() === 'POST') status = 'queued';
			await answer(route, 202, { status: 'queued', format: 'backup', job_id: 'job-2' });
		});
		await page.goto('/settings/account/data');

		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'expired');
		await expect(page.getByTestId('export-job-expired')).toContainText('Downloads are kept for 7 days.');
		await expect(page.getByTestId('export-job-fresh')).toBeVisible();
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-primary/);

		await page.getByTestId('export-job-fresh').click();
		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'gettingReady');
		await expect(page.getByTestId('export-job-state')).toBeFocused();
	});

	test('a refused request stays on the screen with Try again', async ({ page, mockRoute }) => {
		await latestExportIs(page, () => ({ status: 'none' }));
		await mockRoute(page, `${HUB_URL}/v1/export/jobs`, (route) => answer(route, 429, {}));
		await page.goto('/settings/account/data');
		await expect(page.getByTestId('export-job-state')).toHaveCount(0);

		await chooseEverything(page);

		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'failed');
		await expect(page.getByTestId('export-job-failed')).toContainText(/Export failed: .*export limit/);
		await expect(page.getByTestId('export-job-retry')).toBeVisible();
	});
});
