import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * Operator signal-quality tuning page (/admin/signal-quality, migration
 * 20280112110000, issue #1455, decisions § 2650).
 *
 * The 42501 boundary, the percentiles and the paging are pinned at the DB
 * layer by admin_signal_quality_test.sql. This spec pins the page on top: the
 * seeded app_admin (USER_A) reaches it from /admin/reports, sees the spread
 * table and the planted flagged run with its value past the threshold, and a
 * signed-in non-admin (USER_B) gets the not-authorized card and no figures.
 *
 * The findings table is service-role only and outside PostgREST, so the row is
 * planted the way segment-match writes it: a run with a stored track, then
 * record_run_signal_quality for that track's Storage version, as the service
 * role. Detector version 1, the version segment-match writes, so the page's
 * newest-version default reads it.
 *
 * A version the page has no thresholds for (decisions § 2653: a detector bump
 * deployed before the web) must say so and mark no percentile beyond a
 * threshold. That case plants its own run at an unknown version, which the
 * newest-version default then reads, and deletes it before the next case; the
 * suite runs one worker, in file order (playwright.config.ts).
 */

let runId: string | null = null;

/** A detector version the page has no thresholds for: the smallint ceiling, so no release reaches it. */
const UNKNOWN_DETECTOR_VERSION = 32_767;

/** Plants USER_B's run with a stored track and its findings at `detectorVersion`, flagged poor_accuracy (p90 41.5 m). */
async function plantFlaggedRun(detectorVersion: number): Promise<string> {
	const admin = getAdminClient();
	const now = new Date();
	const id = await insertRun({
		user_id: USER_B.id,
		started_at: now.toISOString(),
		duration_s: 600,
		distance_m: 2_000,
		source: 'app',
		track: [0, 1, 2].map((i) => ({
			lat: 37.5 + i * 0.001,
			lng: -77.5,
			ts: new Date(now.getTime() + i * 30_000).toISOString(),
		})),
	});
	const trackUrl = `${USER_B.id}/${id}.json.gz`;
	const version = await admin.rpc('runs_track_object_version', { p_track_url: trackUrl });
	if (version.error || !version.data) throw new Error(`signal-quality: no track version: ${version.error?.message}`);
	const recorded = await admin.rpc('record_run_signal_quality', {
		p_run_id: id,
		p_track_version: version.data,
		p_detector_version: detectorVersion,
		p_findings: {
			accuracy: { fixes: 3, with_accuracy: 3, median_m: 12, p90_m: 41.5 },
			gnss: { present: false, used_median: null, cn0_median_dbhz: null, cn0_p10_dbhz: null },
			cadence: { spm: null, source: null, speed_mps: null, checked: false },
			timing: { intervals: 2, mode_ms: 30000, mode_share: 1, hop_speed_cv: null },
			line: { turns: 1, straight_share: null },
		},
		p_flags: ['poor_accuracy'],
	});
	if (recorded.error || recorded.data !== 'recorded') {
		await deleteRun(id);
		throw new Error(`signal-quality: record failed: ${recorded.error?.message ?? recorded.data}`);
	}
	return id;
}

test.beforeAll(async () => {
	runId = await plantFlaggedRun(1);
});

test.afterAll(async () => {
	// The findings row goes with the run (ON DELETE CASCADE).
	if (runId) await deleteRun(runId);
});

test.describe('admin signal quality — operator view', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('reached from the reports queue, the spread and the planted flagged run render', async ({ page }) => {
		await page.goto('/admin/reports');
		await page.getByTestId('admin-signal-quality-link').click();
		await expect(page).toHaveURL(/\/admin\/signal-quality$/);

		const summary = page.getByTestId('signal-quality-summary');
		await expect(summary).toBeVisible({ timeout: 15_000 });
		await expect(summary.getByTestId('signal-quality-metric-row')).toHaveCount(8);
		const accuracy = summary.locator('[data-testid="signal-quality-metric-row"][data-metric="accuracy_p90_m"]');
		await expect(accuracy).toContainText('> 25 m');

		await page.getByTestId('signal-quality-flag-filter').selectOption('poor_accuracy');
		const run = page.locator(`[data-testid="signal-quality-run"][data-run="${runId}"]`);
		await expect(run).toBeVisible();
		await expect(run.locator('.run-head .muted')).toHaveText(/^Run · /);
		await expect(run).toContainText('41.5 m');
		await expect(run).toContainText('Poor accuracy');

		await page.getByTestId('signal-quality-flag-filter').selectOption('weak_gnss');
		await expect(run).toHaveCount(0);
	});

	test('a detector version the page does not know shows the unknown-thresholds note and marks nothing beyond', async ({
		page,
	}) => {
		const unknownRunId = await plantFlaggedRun(UNKNOWN_DETECTOR_VERSION);
		try {
			await page.goto('/admin/signal-quality');

			const summary = page.getByTestId('signal-quality-summary');
			await expect(summary).toBeVisible({ timeout: 15_000 });
			const unknown = page.getByTestId('signal-quality-thresholds-unknown');
			await expect(unknown).toBeVisible();
			await expect(unknown).toContainText(String(UNKNOWN_DETECTOR_VERSION));

			// 41.5 m is past version 1's 25 m, so the cell renders a value that
			// would be marked under a known version; under this one nothing is.
			const accuracy = summary.locator('[data-testid="signal-quality-metric-row"][data-metric="accuracy_p90_m"]');
			await expect(accuracy).toContainText('41.5 m');
			await expect(accuracy).not.toContainText('> 25 m');
			await expect(summary.locator('td.beyond')).toHaveCount(0);

			// The run is still listed with its flag, but no value is called out as past a threshold.
			const run = page.locator(`[data-testid="signal-quality-run"][data-run="${unknownRunId}"]`);
			await expect(run).toBeVisible();
			await expect(run).toContainText('Poor accuracy');
			await expect(run.locator('ul.values > li')).toHaveCount(0);
		} finally {
			await deleteRun(unknownRunId);
		}
	});

	test('a failed summary read offers Retry, which brings the page back', async ({ page, mockRoute }) => {
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/admin_signal_quality_summary*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.continue(),
		);
		await page.goto('/admin/signal-quality');
		const retry = page.getByTestId('signal-quality-load-retry');
		await expect(retry).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('signal-quality-summary')).toHaveCount(0);

		fail = false;
		await retry.click();
		await expect(page.getByTestId('signal-quality-summary')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('signal-quality-load-error')).toHaveCount(0);
		await expect(page.locator('#signal-quality-summary-heading')).toBeFocused();
	});

	test('a failed flagged-runs read offers Retry in its own section and keeps the summary', async ({
		page,
		mockRoute,
	}) => {
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/admin_signal_quality_flagged*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.continue(),
		);
		await page.goto('/admin/signal-quality');
		const retry = page.getByTestId('signal-quality-runs-retry');
		await expect(retry).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('signal-quality-summary')).toBeVisible();

		fail = false;
		await retry.click();
		await expect(page.getByTestId('signal-quality-runs')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('signal-quality-runs-error')).toHaveCount(0);
		await expect(page.locator('#signal-quality-runs-heading')).toBeFocused();
	});
});

test.describe('admin signal quality — non-admin', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('a signed-in non-admin sees the not-authorized card and no figures', async ({ page }) => {
		await page.goto('/admin/signal-quality');
		await expect(page.getByTestId('signal-quality-not-authorized')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('signal-quality-summary')).toHaveCount(0);
		await expect(page.getByTestId('signal-quality-runs')).toHaveCount(0);
	});
});
