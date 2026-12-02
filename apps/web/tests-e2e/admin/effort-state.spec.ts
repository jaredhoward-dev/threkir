import { expect, test } from '../fixtures/test';

import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * Admin exclude / restore of a catalogue effort on /admin/reports
 * (issue #1455, decisions § 2630). USER_A (runner@test.com) is the seeded
 * app_admin and owns RUNNER_PUBLIC_RUN_ID; the effort is planted on that run
 * through the service role. The database is the authorization boundary and
 * the revocation rules are pinned by admin_effort_state_test.sql; this pins
 * the panel: state, reason, history, exclude and restore behind a confirm,
 * and the runner's notice. An automatic outlier report (no reporter,
 * 20280111120000) reads as the check's, not as a deleted reporter's.
 */

const uniq = () => Math.random().toString(36).slice(2, 10);

async function plantEffort(): Promise<{ segmentId: string; effortId: string }> {
	const admin = getAdminClient();
	const tag = uniq();
	const { data: seg, error: segErr } = await admin
		.from('global_segments')
		.insert({
			name: `E2E Effort State Loop ${tag}`,
			waypoints: [
				{ lat: 37.41, lng: -78.2 },
				{ lat: 37.419, lng: -78.2 },
			],
			distance_m: 1000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (segErr) throw segErr;
	const { data: effort, error: effortErr } = await admin
		.from('global_segment_efforts')
		.insert({
			global_segment_id: seg.id,
			run_id: RUNNER_PUBLIC_RUN_ID,
			user_id: USER_A.id,
			time_seconds: 312,
			started_at: new Date().toISOString(),
		})
		.select('id')
		.single();
	if (effortErr) throw effortErr;
	return { segmentId: seg.id, effortId: effort.id };
}

async function cleanUp(segmentId: string | null, effortId: string | null = null) {
	const admin = getAdminClient();
	if (effortId) await admin.from('reports').delete().eq('target_kind', 'segment_effort').eq('target_id', effortId);
	await admin
		.from('notifications')
		.delete()
		.eq('user_id', USER_A.id)
		.eq('run_id', RUNNER_PUBLIC_RUN_ID)
		.in('kind', ['effort_off_board', 'effort_back_on_board']);
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
}

test.describe('admin effort decisions', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('an admin excludes a time with a reason and restores it', async ({ page }) => {
		let segmentId: string | null = null;
		try {
			const planted = await plantEffort();
			segmentId = planted.segmentId;

			await page.goto(`/admin/reports?effort=${planted.effortId}`);
			const panel = page.getByTestId('admin-effort-panel');
			await expect(panel).toBeVisible();
			await expect(panel.getByTestId('admin-effort-state')).toContainText('On the boards');

			// No reason, no decision.
			await expect(panel.getByTestId('admin-effort-excluded')).toBeDisabled();
			await panel.getByTestId('admin-effort-reason').fill('This time is off the board because the run was recorded as a ride.');
			await panel.getByTestId('admin-effort-excluded').click();
			await page.getByTestId('admin-effort-confirm').getByRole('button', { name: 'Exclude' }).click();

			await expect(panel.getByTestId('admin-effort-state')).toContainText('Excluded');
			await expect(panel.getByTestId('admin-effort-state')).toContainText('recorded as a ride');
			await expect(panel.getByTestId('admin-effort-history')).toContainText('Excluded');

			const admin = getAdminClient();
			const offNotices = await readRows(
				'the effort_off_board notice the exclusion placed',
				admin
					.from('notifications')
					.select('kind')
					.eq('user_id', USER_A.id)
					.eq('run_id', RUNNER_PUBLIC_RUN_ID)
					.eq('kind', 'effort_off_board'),
			);
			expect(offNotices).toHaveLength(1);

			await panel.getByTestId('admin-effort-reason').fill('Checked the watch file: it was a run.');
			await panel.getByTestId('admin-effort-ok').click();
			await page.getByTestId('admin-effort-confirm').getByRole('button', { name: 'Restore' }).click();

			await expect(panel.getByTestId('admin-effort-state')).toContainText('On the boards');
			await expect(panel.getByTestId('admin-effort-history').locator('li')).toHaveCount(2);
			await expect(panel.getByTestId('admin-effort-history')).toContainText('Checked the watch file');
		} finally {
			await cleanUp(segmentId);
		}
	});

	test('an automatic outlier report names the check, not a reporter', async ({ page }) => {
		let segmentId: string | null = null;
		let effortId: string | null = null;
		try {
			const planted = await plantEffort();
			segmentId = planted.segmentId;
			effortId = planted.effortId;
			// As private.check_segment_effort_outlier files it: no reporter,
			// the rules that fired as its note (reports_outlier_check).
			const { error } = await getAdminClient().from('reports').insert({
				reporter_id: null,
				target_kind: 'segment_effort',
				target_id: planted.effortId,
				reason: 'outlier',
				notes: 'Automatic check. This time is far faster than the runner has run this course before.',
				status: 'pending',
			});
			if (error) throw error;

			await page.goto('/admin/reports');
			const row = page.getByTestId('admin-queue-row').filter({ hasText: planted.effortId.slice(0, 8) });
			await expect(row).toBeVisible();
			await expect(row).toContainText('Automatic outlier check · 1');
			await row.getByTestId('admin-queue-review').click();

			const modal = page.getByTestId('admin-detail-modal');
			await expect(modal).toBeVisible();
			const report = modal.locator('li.report');
			await expect(report).toHaveCount(1);
			await expect(report.locator('.reason')).toHaveText('Automatic outlier check');
			await expect(report.locator('.report-by')).toHaveText('Filed by the automatic outlier check');
			await expect(report.locator('.notes')).toContainText('far faster than the runner has run');
			await expect(modal.getByTestId('admin-flagged-effort-panel')).toBeVisible();
		} finally {
			await cleanUp(segmentId, effortId);
		}
	});

	test('an automatic signal-quality report names the check, not a reporter', async ({ page }) => {
		let segmentId: string | null = null;
		let effortId: string | null = null;
		try {
			const planted = await plantEffort();
			segmentId = planted.segmentId;
			effortId = planted.effortId;
			// As public.review_run_signal_quality files it beside the hold: no
			// reporter, the version and reviewed flags as its note
			// (reports_signal_quality_check, decisions § 2694).
			const { error } = await getAdminClient().from('reports').insert({
				reporter_id: null,
				target_kind: 'segment_effort',
				target_id: planted.effortId,
				reason: 'signal_quality',
				notes:
					'Automatic signal-quality check, detector version 2: fabricated_shape. The findings are on /admin/signal-quality.',
				status: 'pending',
			});
			if (error) throw error;

			await page.goto('/admin/reports');
			const row = page.getByTestId('admin-queue-row').filter({ hasText: planted.effortId.slice(0, 8) });
			await expect(row).toBeVisible();
			await expect(row).toContainText('Automatic signal-quality check · 1');
			await row.getByTestId('admin-queue-review').click();

			const modal = page.getByTestId('admin-detail-modal');
			await expect(modal).toBeVisible();
			const report = modal.locator('li.report');
			await expect(report).toHaveCount(1);
			await expect(report.locator('.reason')).toHaveText('Automatic signal-quality check');
			await expect(report.locator('.report-by')).toHaveText('Filed by the automatic signal-quality check');
			await expect(report.locator('.notes')).toContainText('fabricated_shape');
			await expect(modal.getByTestId('admin-flagged-effort-panel')).toBeVisible();
		} finally {
			await cleanUp(segmentId, effortId);
		}
	});
});

test.describe('admin effort panel — opening another time', () => {
	test.use({ storageState: USER_A.storageStatePath });

	async function segmentName(segmentId: string): Promise<string> {
		const { data, error } = await getAdminClient().from('global_segments').select('name').eq('id', segmentId).single();
		if (error) throw error;
		return data.name;
	}

	async function openByLookup(page: import('@playwright/test').Page, effortId: string) {
		const lookup = page.getByTestId('admin-effort-lookup');
		await lookup.getByTestId('admin-effort-id').fill(effortId);
		await lookup.getByRole('button').click();
	}

	test('drops the reason typed for the time before', async ({ page }) => {
		const planted: { segmentId: string; effortId: string }[] = [];
		try {
			planted.push(await plantEffort(), await plantEffort());
			const [a, b] = planted;

			await page.goto(`/admin/reports?effort=${a.effortId}`);
			const panel = page.getByTestId('admin-effort-panel').first();
			await expect(panel).toContainText(await segmentName(a.segmentId));
			await panel.getByTestId('admin-effort-reason').fill('Written about the first time, not the second.');

			await openByLookup(page, b.effortId);
			await expect(panel).toContainText(await segmentName(b.segmentId));
			await expect(panel.getByTestId('admin-effort-reason')).toHaveValue('');
			await expect(panel.getByTestId('admin-effort-excluded')).toBeDisabled();
		} finally {
			for (const p of planted) await cleanUp(p.segmentId);
		}
	});

	test('shows the time asked for last when the one before answers late', async ({ page }) => {
		const planted: { segmentId: string; effortId: string }[] = [];
		try {
			planted.push(await plantEffort(), await plantEffort());
			const [a, b] = planted;
			const nameB = await segmentName(b.segmentId);

			// Hold the first time's read until the second has shown.
			let release!: () => void;
			const held = new Promise<void>((resolve) => (release = resolve));
			let landed!: () => void;
			const firstLanded = new Promise<void>((resolve) => (landed = resolve));
			await page.route(/\/rest\/v1\/rpc\/admin_segment_effort\?/, async (route) => {
				if (route.request().url().includes(a.effortId)) {
					const response = await route.fetch();
					await held;
					await route.fulfill({ response });
					landed();
					return;
				}
				await route.continue();
			});

			await page.goto(`/admin/reports?effort=${a.effortId}`);
			const panel = page.getByTestId('admin-effort-panel').first();
			await expect(panel).toBeVisible();
			await openByLookup(page, b.effortId);
			await expect(panel).toContainText(nameB);

			release();
			await firstLanded;
			await page.waitForTimeout(250);
			await expect(panel).toContainText(nameB);
			await expect(panel).not.toContainText(await segmentName(a.segmentId));
		} finally {
			for (const p of planted) await cleanUp(p.segmentId);
		}
	});
});

test.describe('admin effort decisions — a non-admin', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('sees the not-authorized state, not the lookup', async ({ page }) => {
		await page.goto('/admin/reports?effort=00000000-0000-0000-0000-000000000000');
		await expect(page.getByTestId('admin-not-authorized')).toBeVisible();
		await expect(page.getByTestId('admin-effort-lookup')).toHaveCount(0);
	});
});
