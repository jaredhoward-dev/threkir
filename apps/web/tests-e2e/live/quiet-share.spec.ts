import { expect, test } from '../fixtures/test';

import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRun, insertLivePings, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * A live share that has gone quiet, or was ended, says what it knows and
 * nothing more (decisions § 3522): when the last position was, that the signal
 * was lost, and never that the run finished.
 */

const POINT = { lat: -37.816, lng: 144.97 };
const minutesAgo = (n: number) => new Date(Date.now() - n * 60_000).toISOString();

const share = (startedMinutesAgo: number, extra: { concluded_at?: string } = {}) =>
	insertRun({
		user_id: USER_A.id,
		started_at: minutesAgo(startedMinutesAgo),
		distance_m: 0,
		duration_s: 0,
		is_public: true,
		metadata: { in_progress: true },
		...extra
	});

const ping = (runId: string, ago: number, distance = 12_000) =>
	insertLivePings({
		run_id: runId,
		user_id: USER_A.id,
		points: [{ ...POINT, distance_m: distance, elapsed_s: 5_400, at: minutesAgo(ago) }]
	});

test.describe('/live/[id]: a share that went quiet', () => {
	test.use({ storageState: { cookies: [], origins: [] } });
	test.setTimeout(60_000);

	test('says the signal was lost and when, never finished, and comes back on a new position', async ({
		page
	}) => {
		const runId = await share(30 * 60);
		try {
			await ping(runId, 20 * 60);
			await page.goto(`/live/${runId}`);

			const badge = page.locator('.live-badge');
			const card = page.getByTestId('quiet-card');
			await expect(badge).toContainText(/signal lost/i, { timeout: 10_000 });
			await expect(card).toContainText(/Last position: .*UTC/);
			await expect(card).toContainText(/can't tell whether the run is still going/);
			await expect(page.getByTestId('conclusion-card')).toHaveCount(0);
			await expect(page.getByTestId('live-distance')).toContainText('12');

			const stored = await readRow(
				'the quiet run',
				getAdminClient().from('runs').select('concluded_at, metadata').eq('id', runId).single()
			);
			expect(stored.concluded_at).toBeNull();
			expect((stored.metadata as { in_progress?: boolean }).in_progress).toBe(true);

			await ping(runId, 0, 14_000);
			await expect(badge).toHaveClass(/active/, { timeout: 20_000 });
			await expect(card).toHaveCount(0);
		} finally {
			await deleteRun(runId);
		}
	});

	test('with its positions past retention, says there is none instead of waiting for GPS', async ({
		page
	}) => {
		const runId = await share(60 * 60);
		try {
			await page.goto(`/live/${runId}`);
			await expect(page.locator('.live-badge')).toContainText(/no position/i, { timeout: 10_000 });
			await expect(page.getByTestId('quiet-card')).toContainText(/removed after 48 hours/);
			await expect(page.getByTestId('waiting-gps')).toHaveCount(0);
			await expect(page.getByTestId('conclusion-card')).toHaveCount(0);
		} finally {
			await deleteRun(runId);
		}
	});

	test('a backlog that cannot be read is not reported as no position', async ({ page }) => {
		const runId = await share(60 * 60);
		try {
			await page.route(/\/rest\/v1\/live_run_pings/, (route) => route.abort());
			const refused = page.waitForEvent('requestfailed', (r) => r.url().includes('live_run_pings'));
			await page.goto(`/live/${runId}`);
			await refused;
			await page.waitForTimeout(3_000);
			await expect(page.locator('.live-badge')).toContainText(/connecting/i);
			await expect(page.getByTestId('quiet-card')).toHaveCount(0);
		} finally {
			await deleteRun(runId);
		}
	});

	test('a share the runner stopped reads as ended, not as a finished run', async ({ page }) => {
		const runId = await share(90, { concluded_at: minutesAgo(40) });
		try {
			await ping(runId, 41);
			await page.goto(`/live/${runId}`);
			await expect(page.locator('.live-badge')).toContainText(/sharing ended/i, {
				timeout: 10_000
			});
			await expect(page.getByTestId('quiet-card')).toContainText(
				/doesn't mean the run is finished/
			);
			await expect(page.getByTestId('conclusion-card')).toHaveCount(0);
			await expect(page.getByTestId('live-distance')).toContainText('12');

			await getAdminClient()
				.from('runs')
				.update({ duration_s: 5_400, distance_m: 15_000 })
				.eq('id', runId);
			await expect(page.getByTestId('conclusion-card')).toBeVisible({ timeout: 25_000 });
		} finally {
			await deleteRun(runId);
		}
	});

	test('a run made private under an open page does not turn into a lost signal', async ({
		page
	}) => {
		const runId = await share(90);
		try {
			await ping(runId, 1);
			await page.goto(`/live/${runId}`);
			await expect(page.getByTestId('live-distance')).toContainText('12', { timeout: 10_000 });
			await getAdminClient().from('runs').update({ is_public: false }).eq('id', runId);
			await expect(page.locator('.live-badge')).toContainText(/sharing ended/i, {
				timeout: 25_000
			});
		} finally {
			await deleteRun(runId);
		}
	});
});
