import { expect, test } from '../fixtures/test';
import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * Run detail's activity-type self-fix (issue #1455, decisions § 2635): a ride
 * that timed a park course says its type keeps the time off the boards and
 * offers to change it. The save takes the button that opened the dialog away,
 * so focus goes to the heading over the note. The note stays, saying the times
 * are being checked again, until the server's pass has rewritten the time's
 * `server_matched_at` (decisions § 3369) or the page is next read.
 *
 * The run has no track, so nothing re-scores it: the planted time is the one
 * the page reads, and a test plants the pass's stamp itself.
 */

test.describe('run detail park course activity fix', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
	const courseName = `E2E Activity Fix Loop ${tag}`;
	const startedAt = '2026-05-12T08:00:00Z';
	let runId: string | null = null;
	let parkId: string | null = null;
	let segmentId: string | null = null;

	test.beforeEach(async () => {
		const admin = getAdminClient();
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: startedAt,
			distance_m: 1_000,
			duration_s: 400,
			activity_type: 'cycle',
			metadata: { title: 'Activity fix ride' },
		});
		const seg = await admin
			.from('global_segments')
			.insert({
				name: courseName,
				waypoints: [
					{ lat: 37.52, lng: -78.33 },
					{ lat: 37.529, lng: -78.33 },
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
				slug: `e2e-activity-fix-${tag}`,
				name: `E2E Activity Fix Park ${tag}`,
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
			slug: 'activity-fix-loop',
			course_shape: 'loop',
			geometry_source: 'osm',
		});
		if (course.error) throw course.error;
		const effort = await admin.from('global_segment_efforts').insert({
			global_segment_id: segmentId,
			run_id: runId,
			user_id: USER_A.id,
			time_seconds: 312,
			started_at: startedAt,
			state: 'ok',
		});
		if (effort.error) throw effort.error;
	});

	test.afterEach(async () => {
		const admin = getAdminClient();
		if (runId) await deleteRun(runId);
		if (parkId) await admin.from('parks').delete().eq('id', parkId);
		if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
		runId = parkId = segmentId = null;
	});

	test('changing a ride to a run saves it, moves focus to the note heading, and the time counts', async ({ page }) => {
		await page.goto(`/runs/${runId}`);
		const note = page.getByTestId('run-park-course-standing-note');
		await expect(note).toHaveCount(1, { timeout: 20_000 });
		await expect(note).toContainText("aren't on the boards because its activity type is");

		await note.getByTestId('run-park-course-activity').click();
		const dialog = page.getByTestId('park-course-activity-dialog');
		await expect(dialog.getByTestId('park-course-activity-run')).toBeChecked();
		await dialog.getByTestId('park-course-activity-submit').click();

		await expect(dialog).toHaveCount(0);
		await expect(page.locator('#park-course-standing-heading')).toBeFocused();
		await expect(note).toContainText('Your course times are being checked again');
		await expect(note.getByRole('button')).toHaveCount(0);
		const saved = await readRow(
			'the run after the activity change',
			getAdminClient().from('runs').select('activity_type').eq('id', runId!).single(),
		);
		expect(saved).toEqual({ activity_type: 'run' });

		await page.reload();
		await expect(page.getByTestId('run-park-course-chip')).toContainText(courseName, { timeout: 20_000 });
		await expect(note).toHaveCount(0);
	});

	test('the note goes, without a reload, once the re-score has written the time', async ({ page, mockRoute }) => {
		let stampReads = 0;
		await mockRoute(page, '**/rest/v1/global_segment_efforts?select=id%2Cserver_matched_at*', async (route) => {
			await route.fallback();
			stampReads++;
		});
		await mockRoute(page, '**/rest/v1/rpc/run_park_courses_scored*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: 'true' }),
		);
		await page.clock.install();
		await page.goto(`/runs/${runId}`);
		const note = page.getByTestId('run-park-course-standing-note');
		const segmentTime = page.getByTestId('run-catalogue-efforts').locator('li').filter({ hasText: courseName }).locator('.time');
		await expect(segmentTime).toHaveText('5:12', { timeout: 20_000 });
		await note.getByTestId('run-park-course-activity').click({ timeout: 20_000 });
		await expect.poll(() => stampReads).toBe(1);
		await page.getByTestId('park-course-activity-submit').click();
		await expect(note).toContainText('Your course times are being checked again');

		await page.clock.fastForward(30_000);
		await expect.poll(() => stampReads).toBe(2);
		await expect(note).toContainText('Your course times are being checked again');

		const { error } = await getAdminClient()
			.from('global_segment_efforts')
			.update({ time_seconds: 320, server_matched_at: new Date().toISOString() })
			.eq('run_id', runId!);
		if (error) throw error;
		await page.clock.fastForward(30_000);
		await expect(note).toHaveCount(0, { timeout: 20_000 });
		await expect(page.getByTestId('run-park-course-chip')).toContainText(courseName);
		await expect(segmentTime).toHaveText('5:20');
	});

	test('a times read that fails after the re-score is made again at the next check', async ({ page, mockRoute }) => {
		let stampReads = 0;
		await mockRoute(page, '**/rest/v1/global_segment_efforts?select=id%2Cserver_matched_at*', async (route) => {
			await route.fallback();
			stampReads++;
		});
		await mockRoute(page, '**/rest/v1/rpc/run_park_courses_scored*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: 'true' }),
		);
		let failNext = false;
		await mockRoute(page, '**/rest/v1/rpc/run_park_course_times*', (route) => {
			if (!failNext) return route.fallback();
			failNext = false;
			return route.fulfill({ status: 400, contentType: 'application/json', body: '{"message":"boom"}' });
		});
		await page.clock.install();
		await page.goto(`/runs/${runId}`);
		const note = page.getByTestId('run-park-course-standing-note');
		await note.getByTestId('run-park-course-activity').click({ timeout: 20_000 });
		await expect.poll(() => stampReads).toBe(1);
		await page.getByTestId('park-course-activity-submit').click();
		await expect(note).toContainText('Your course times are being checked again');

		const { error } = await getAdminClient()
			.from('global_segment_efforts')
			.update({ server_matched_at: new Date().toISOString() })
			.eq('run_id', runId!);
		if (error) throw error;
		failNext = true;
		await page.clock.fastForward(30_000);
		await expect(page.getByTestId('run-park-courses-error')).toBeVisible({ timeout: 20_000 });
		await expect(note).toContainText('Your course times are being checked again');

		await page.clock.fastForward(30_000);
		await expect(note).toHaveCount(0, { timeout: 20_000 });
		await expect(page.getByTestId('run-park-course-chip')).toContainText(courseName);
	});

	test('after 20 checks with no re-score the times are read once more and the checks stop', async ({ page, mockRoute }) => {
		test.setTimeout(90_000);
		let stampReads = 0;
		await mockRoute(page, '**/rest/v1/global_segment_efforts?select=id%2Cserver_matched_at*', async (route) => {
			await route.fallback();
			stampReads++;
		});
		// Every times read answers what the first did, so the note stays and only
		// the cap can end the checks.
		let timesReads = 0;
		let firstTimes: string | null = null;
		await mockRoute(page, '**/rest/v1/rpc/run_park_course_times*', async (route) => {
			firstTimes ??= await (await route.fetch()).text();
			await route.fulfill({ status: 200, contentType: 'application/json', body: firstTimes });
			timesReads++;
		});
		await page.clock.install();
		await page.goto(`/runs/${runId}`);
		const note = page.getByTestId('run-park-course-standing-note');
		await note.getByTestId('run-park-course-activity').click({ timeout: 20_000 });
		await expect.poll(() => stampReads).toBe(1);
		await page.getByTestId('park-course-activity-submit').click();
		await expect(note).toContainText('Your course times are being checked again');
		const timesBefore = timesReads;

		// The page skips a tick while the check before it is still reading, so a
		// tick that asked nothing is given again; one that asked is not.
		const CHECKS = 20;
		for (let check = 1; check <= CHECKS; check++) {
			expect(timesReads, `the times were read again before check ${check}`).toBe(timesBefore);
			await expect
				.poll(
					async () => {
						if (stampReads <= check) await page.clock.fastForward(30_000);
						return stampReads;
					},
					{ intervals: [250] },
				)
				.toBe(check + 1);
		}
		await expect.poll(() => timesReads).toBe(timesBefore + 1);

		for (let i = 0; i < 3; i++) await page.clock.fastForward(30_000);
		await page.evaluate(() => fetch(location.href).then((r) => r.text()));
		expect(stampReads).toBe(CHECKS + 1);
		expect(timesReads).toBe(timesBefore + 1);
		await expect(note).toContainText('Your course times are being checked again');
	});

	test('closing the dialog without saving gives focus back to its button', async ({ page }) => {
		await page.goto(`/runs/${runId}`);
		const change = page.getByTestId('run-park-course-activity');
		await change.click({ timeout: 20_000 });
		const dialog = page.getByTestId('park-course-activity-dialog');
		await expect(dialog).toBeVisible();
		await page.keyboard.press('Escape');
		await expect(dialog).toHaveCount(0);
		await expect(change).toBeFocused();
	});
});
