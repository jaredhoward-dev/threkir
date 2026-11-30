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
 * and the runner's notice.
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

async function cleanUp(segmentId: string | null) {
	const admin = getAdminClient();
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
});

test.describe('admin effort decisions — a non-admin', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('sees the not-authorized state, not the lookup', async ({ page }) => {
		await page.goto('/admin/reports?effort=00000000-0000-0000-0000-000000000000');
		await expect(page.getByTestId('admin-not-authorized')).toBeVisible();
		await expect(page.getByTestId('admin-effort-lookup')).toHaveCount(0);
	});
});
