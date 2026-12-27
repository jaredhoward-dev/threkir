import { expect, test } from '../fixtures/test';

import { readRows } from '../fixtures/db-read';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { USER_A } from '../fixtures/users';

/**
 * A runner's "Ask for a review" of an off-board park course time, answered by
 * a person (issue #1455, decisions § 2669). USER_A (runner@test.com) is the
 * seeded app_admin and owns RUNNER_PUBLIC_RUN_ID, so one session plays both
 * sides; the effort and its park course are planted through the service role
 * and the appeal is filed under USER_A's own JWT. The rules (owner only,
 * one open appeal, the generic resolve and direct state change refused) are
 * pinned by segment_effort_appeal_decisions_test.sql; this pins the screens:
 * the card's "Review requested", the admin panel's note and Keep action, the
 * queue's pointer to the panel, the runner's notice, and the card's
 * "Reviewed" line beside the admin's reason.
 */

const uniq = () => Math.random().toString(36).slice(2, 10);

interface Planted {
	segmentId: string;
	parkId: string;
	effortId: string;
}

async function plant(state: 'excluded' | 'ok' = 'excluded'): Promise<Planted> {
	const admin = getAdminClient();
	const tag = uniq();
	const { data: seg, error: segErr } = await admin
		.from('global_segments')
		.insert({
			name: `E2E Appeal Loop ${tag}`,
			waypoints: [
				{ lat: 37.43, lng: -78.24 },
				{ lat: 37.439, lng: -78.24 },
			],
			distance_m: 1000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (segErr) throw segErr;
	const { data: park, error: parkErr } = await admin
		.from('parks')
		.insert({
			slug: `e2e-appeal-${tag}`,
			name: `E2E Appeal Park ${tag}`,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (parkErr) throw parkErr;
	const { error: courseErr } = await admin.from('park_courses').insert({
		park_id: park.id,
		global_segment_id: seg.id,
		slug: 'appeal-loop',
		course_shape: 'loop',
		geometry_source: 'osm',
	});
	if (courseErr) throw courseErr;
	const { data: effort, error: effortErr } = await admin
		.from('global_segment_efforts')
		.insert({
			global_segment_id: seg.id,
			run_id: RUNNER_PUBLIC_RUN_ID,
			user_id: USER_A.id,
			time_seconds: 312,
			started_at: new Date().toISOString(),
			state,
			state_reason: state === 'ok' ? null : 'It looks like it was recorded on a bike.',
		})
		.select('id')
		.single();
	if (effortErr) throw effortErr;
	return { segmentId: seg.id, parkId: park.id, effortId: effort.id };
}

async function cleanUp(planted: Planted | null) {
	const admin = getAdminClient();
	if (planted) {
		await admin.from('reports').delete().eq('target_kind', 'segment_effort').eq('target_id', planted.effortId);
		await admin.from('parks').delete().eq('id', planted.parkId).then(() => {}, () => {});
		await admin.from('global_segments').delete().eq('id', planted.segmentId).then(() => {}, () => {});
	}
	await admin
		.from('notifications')
		.delete()
		.eq('user_id', USER_A.id)
		.eq('run_id', RUNNER_PUBLIC_RUN_ID)
		.in('kind', ['effort_off_board', 'effort_back_on_board']);
}

test.describe('park course time appeals', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a runner asks with no note, a person keeps the time off, and the card says so', async ({ page }) => {
		let planted: Planted | null = null;
		try {
			planted = await plant();

			// The runner asks from run detail, leaving the note empty.
			await page.goto(`/runs/${RUNNER_PUBLIC_RUN_ID}`);
			const note = page.getByTestId('run-park-course-standing-note').filter({ hasText: 'E2E Appeal Loop' });
			await expect(note).toBeVisible({ timeout: 20_000 });
			await note.getByTestId('run-park-course-appeal').click();
			const dialog = page.getByTestId('park-course-appeal-dialog');
			await expect(dialog).toContainText('(optional)');
			await dialog.getByRole('button', { name: 'Send' }).click();
			await expect(note.getByTestId('run-park-course-appeal-requested')).toBeVisible();
			// Sending removed the button that opened the dialog, so focus goes
			// to the heading over the note.
			await expect(page.locator('#park-course-standing-heading')).toBeFocused();

			// After a reload the server, not the page, says it is requested.
			await page.reload();
			await expect(note.getByTestId('run-park-course-appeal-requested')).toBeVisible({ timeout: 20_000 });
			await expect(note.getByTestId('run-park-course-appeal')).toHaveCount(0);

			// A second call while it waits is the same appeal.
			const runner = await getUserClient({ email: USER_A.email, password: USER_A.password });
			const again = await runner.rpc('appeal_segment_effort', { p_effort_id: planted.effortId, p_notes: '' });
			expect(again.error).toBeNull();
			const appeals = await readRows(
				'the runner\'s appeals on the planted time',
				getAdminClient()
					.from('reports')
					.select('id, notes, status')
					.eq('target_kind', 'segment_effort')
					.eq('target_id', planted.effortId)
					.eq('reason', 'appeal'),
			);
			expect(appeals).toEqual([{ id: again.data, notes: null, status: 'pending' }]);

			// The panel shows the appeal and offers only its answer.
			await page.goto(`/admin/reports?effort=${planted.effortId}`);
			const panel = page.getByTestId('admin-effort-panel');
			await expect(panel.getByTestId('admin-effort-appeal')).toContainText('The runner asked for a review');
			await expect(panel.getByTestId('admin-effort-appeal')).toContainText('No note.');
			await expect(panel.getByTestId('admin-effort-ok')).toHaveCount(0);
			await expect(panel.getByTestId('admin-effort-appeal-keep')).toBeDisabled();
			await panel.getByTestId('admin-effort-reason').fill('Faster than the course allows on foot.');
			await panel.getByTestId('admin-effort-appeal-keep').click();
			await page.getByTestId('admin-effort-appeal-confirm').getByRole('button', { name: 'Keep off the board' }).click();
			await expect(panel.getByTestId('admin-effort-appeal')).toHaveCount(0);
			await expect(panel.getByTestId('admin-effort-state')).toContainText('Faster than the course allows on foot.');

			const closed = await readRows(
				'the decided appeal',
				getAdminClient()
					.from('reports')
					.select('status, resolution')
					.eq('target_kind', 'segment_effort')
					.eq('target_id', planted.effortId)
					.eq('reason', 'appeal'),
			);
			expect(closed).toEqual([{ status: 'dismissed', resolution: 'Faster than the course allows on foot.' }]);
			const notices = await readRows(
				'the notice the keep sent',
				getAdminClient()
					.from('notifications')
					.select('kind')
					.eq('user_id', USER_A.id)
					.eq('run_id', RUNNER_PUBLIC_RUN_ID)
					.eq('kind', 'effort_off_board'),
			);
			expect(notices).toHaveLength(1);

			// The card reads the decision and the reason the admin wrote.
			await page.goto(`/runs/${RUNNER_PUBLIC_RUN_ID}`);
			await expect(note.getByTestId('run-park-course-appeal-reviewed')).toHaveText(
				'Reviewed: a person checked this time and kept it off the board.',
				{ timeout: 20_000 },
			);
			await expect(note).toContainText('Faster than the course allows on foot.');
			await expect(note.getByTestId('run-park-course-appeal')).toHaveCount(0);
		} finally {
			await cleanUp(planted);
		}
	});

	test('an appeal on a time already back on the board is closed from the panel', async ({ page }) => {
		let planted: Planted | null = null;
		try {
			// Filed while the time was off, then put back by a system path
			// before anyone answered (decisions § 2669).
			planted = await plant();
			const runner = await getUserClient({ email: USER_A.email, password: USER_A.password });
			const filed = await runner.rpc('appeal_segment_effort', { p_effort_id: planted.effortId, p_notes: '' });
			expect(filed.error).toBeNull();
			const { error: backErr } = await getAdminClient()
				.from('global_segment_efforts')
				.update({ state: 'ok', state_reason: null })
				.eq('id', planted.effortId);
			if (backErr) throw backErr;

			await page.goto(`/admin/reports?effort=${planted.effortId}`);
			const panel = page.getByTestId('admin-effort-panel');
			await expect(panel.getByTestId('admin-effort-appeal')).toBeVisible({ timeout: 20_000 });
			await expect(panel.getByTestId('admin-effort-appeal-keep')).toHaveCount(0);
			await panel.getByTestId('admin-effort-reason').fill('Already back on the board after a recheck.');
			await panel.getByTestId('admin-effort-appeal-restore').click();
			await page.getByTestId('admin-effort-appeal-confirm').getByRole('button', { name: 'Restore to the board' }).click();
			await expect(panel.getByTestId('admin-effort-appeal')).toHaveCount(0);

			const closed = await readRows(
				'the appeal closed on a time already on the board',
				getAdminClient()
					.from('reports')
					.select('status')
					.eq('target_kind', 'segment_effort')
					.eq('target_id', planted.effortId)
					.eq('reason', 'appeal'),
			);
			expect(closed).toEqual([{ status: 'reviewed' }]);
		} finally {
			await cleanUp(planted);
		}
	});

	test('the queue points a pending appeal at the panel instead of closing it', async ({ page }) => {
		let planted: Planted | null = null;
		try {
			planted = await plant();
			const runner = await getUserClient({ email: USER_A.email, password: USER_A.password });
			const filed = await runner.rpc('appeal_segment_effort', {
				p_effort_id: planted.effortId,
				p_notes: 'I ran it on foot.',
			});
			expect(filed.error).toBeNull();

			await page.goto('/admin/reports');
			const row = page.getByTestId('admin-queue-row').filter({ hasText: planted.effortId.slice(0, 8) });
			await expect(row).toBeVisible({ timeout: 20_000 });
			await row.click();
			await expect(page.getByTestId('admin-appeal-on-panel')).toBeVisible();
			await expect(page.getByTestId('admin-dismiss')).toHaveCount(0);
			await expect(page.getByTestId('admin-mark-reviewed')).toHaveCount(0);
		} finally {
			await cleanUp(planted);
		}
	});
});
