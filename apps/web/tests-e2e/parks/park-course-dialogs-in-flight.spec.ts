import { expect, test } from '../fixtures/test';
import { openCourseReport } from '../fixtures/course-actions';
import type { Page, Route } from '@playwright/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * The three park course dialogs that send something — Report a problem, Flag
 * this time and Ask for a review — stay open while their send is in flight.
 * Escape, the backdrop and the close button used to reset the form and close
 * it mid-send: the report could then be reopened and filed twice, and an
 * answer that landed after the close (a failure most of all) reached a dialog
 * nobody could see.
 *
 * Each send is held at the network and then answered with a failure, so the
 * test also shows the late failure lands where the runner reads it, and no
 * report, flag or appeal row is left behind. One course with one USER_A time
 * on its board is planted through the service role and removed afterwards.
 */

const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-inflight-${TAG}`;
const COURSE_SLUG = 'inflight-loop';
const COURSE_PATH = `/parks/us-va/${PARK_SLUG}/${COURSE_SLUG}`;

test.describe.configure({ mode: 'serial' });

let parkId: string | null = null;
let segmentId: string | null = null;
let effortId: string | null = null;

test.beforeAll(async () => {
	const admin = getAdminClient();
	const seg = await admin
		.from('global_segments')
		.insert({
			name: `E2E In Flight Loop ${TAG}`,
			waypoints: [
				{ lat: 37.71, lng: -78.71 },
				{ lat: 37.719, lng: -78.71 },
			],
			distance_m: 1000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (seg.error) throw seg.error;
	segmentId = seg.data.id;
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: `E2E In Flight Park ${TAG}`,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	const course = await admin.from('park_courses').insert({
		park_id: parkId,
		global_segment_id: segmentId,
		slug: COURSE_SLUG,
		course_shape: 'loop',
		geometry_source: 'osm',
	});
	if (course.error) throw course.error;
	const effort = await admin
		.from('global_segment_efforts')
		.insert({
			global_segment_id: segmentId,
			run_id: RUNNER_PUBLIC_RUN_ID,
			user_id: USER_A.id,
			time_seconds: 312,
			started_at: new Date().toISOString(),
			state: 'excluded',
			state_reason: 'It looks like it was recorded on a bike.',
		})
		.select('id')
		.single();
	if (effort.error) throw effort.error;
	effortId = effort.data.id;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (effortId) await admin.from('reports').delete().eq('target_id', effortId);
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
	await admin
		.from('notifications')
		.delete()
		.eq('user_id', USER_A.id)
		.eq('run_id', RUNNER_PUBLIC_RUN_ID)
		.in('kind', ['effort_off_board', 'effort_back_on_board']);
});

/** Holds every request to `url` until the returned `release` answers it with a 500. */
async function holdThenFail(page: Page, url: string): Promise<{ sent: Promise<void>; release: () => void }> {
	let release!: () => void;
	const gate = new Promise<void>((resolve) => (release = resolve));
	let markSent!: () => void;
	const sent = new Promise<void>((resolve) => (markSent = resolve));
	await page.route(url, async (route: Route) => {
		markSent();
		await gate;
		await route.fulfill({
			status: 500,
			contentType: 'application/json',
			body: JSON.stringify({ message: 'held by the e2e', code: 'XX000' }),
		});
	});
	return { sent, release };
}

test('Report a problem stays open while it sends, and shows a failure that lands late', async ({ page }) => {
	const held = await holdThenFail(page, '**/functions/v1/park-course-report');
	await page.goto(COURSE_PATH);
	await openCourseReport(page);
	const dialog = page.getByTestId('park-course-report-dialog');
	await dialog.getByTestId('park-course-report-reason-course_hazard').check();
	await dialog.getByTestId('park-course-report-notes').fill('A tree is down across the trail.');
	await dialog.getByTestId('park-course-report-submit').click();
	await held.sent;

	await page.keyboard.press('Escape');
	await expect(dialog).toBeVisible();
	await expect(dialog.getByTestId('park-course-report-submit')).toBeDisabled();

	held.release();
	await expect(dialog.getByTestId('park-course-report-error')).toBeVisible();
	await expect(dialog.getByTestId('park-course-report-submit')).toBeFocused();
	await expect(dialog.getByTestId('park-course-report-notes')).toHaveValue('A tree is down across the trail.');
});

test.describe('signed in as the runner', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('Ask for a review stays open while it sends, and shows a failure that lands late', async ({ page }) => {
		const held = await holdThenFail(page, '**/rest/v1/rpc/appeal_segment_effort');
		await page.goto(`/runs/${RUNNER_PUBLIC_RUN_ID}`);
		const note = page.getByTestId('run-park-course-standing-note').filter({ hasText: `E2E In Flight Loop ${TAG}` });
		await expect(note).toBeVisible({ timeout: 20_000 });
		await note.getByTestId('run-park-course-appeal').click();
		const dialog = page.getByTestId('park-course-appeal-dialog');
		await dialog.getByTestId('park-course-appeal-submit').click();
		await held.sent;

		await page.keyboard.press('Escape');
		await expect(dialog).toBeVisible();

		held.release();
		await expect(dialog.getByTestId('park-course-appeal-error')).toBeVisible();
		await expect(note.getByTestId('run-park-course-appeal-requested')).toHaveCount(0);
	});
});

test.describe('signed in as another runner', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('Flag this time stays open while it sends, and shows a failure that lands late', async ({ page }) => {
		await getAdminClient().from('global_segment_efforts').update({ state: 'ok', state_reason: null }).eq('id', effortId!);
		const held = await holdThenFail(page, '**/rest/v1/rpc/flag_segment_effort');
		await page.goto(COURSE_PATH);
		await page.getByTestId('board-flag-open').first().click();
		const dialog = page.getByTestId('board-flag-dialog');
		await dialog.getByTestId('board-flag-note').fill('Too fast for this trail.');
		await dialog.getByTestId('board-flag-submit').click();
		await held.sent;

		await page.keyboard.press('Escape');
		await expect(dialog).toBeVisible();

		held.release();
		await expect(dialog.getByTestId('board-flag-error')).toBeVisible();
		await expect(dialog.getByTestId('board-flag-note')).toHaveValue('Too fast for this trail.');
	});
});
