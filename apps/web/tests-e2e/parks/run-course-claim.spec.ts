import { expect, test } from '../fixtures/test';
import { deleteRoute, deleteRun, insertRoute, insertRun, scoreRunOnServer } from '../fixtures/simulate';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import type { TrackPoint } from '../../src/lib/types';

/**
 * Run detail's Add to board (issue #1661): a run that followed no course's
 * route still earns its time on a park course it covered, kept off every
 * board until the owner adds it. The owner sees "You also ran … in …" with
 * Add to board; pressing it is the real `claim_park_course_effort` call, and
 * the time then shows as a course chip with its place. A refusal stays under
 * the time, and nobody else is shown the line.
 *
 * The run is scored by the real `segment-match`, so the time is `unclaimed`
 * because the server decided it, not because the test wrote it.
 */

const CLAIM_RPC = '**/rest/v1/rpc/claim_park_course_effort*';

const TRACK: TrackPoint[] = Array.from({ length: 8 }, (_, i) => ({
	lat: -37.7 + i * 0.001,
	lng: 144.86 + (i % 2) * 0.0008,
	ele: 20 + i * 4,
	ts: new Date(Date.UTC(2026, 4, 12, 8, i)).toISOString(),
}));

test.describe('run detail add to board', () => {
	let runId: string;
	let parkId: string;
	let segmentId: string;
	let courseName: string;
	let shortName: string;

	async function effortState(): Promise<string | undefined> {
		const { data, error } = await getAdminClient()
			.from('global_segment_efforts')
			.select('state')
			.eq('run_id', runId)
			.eq('global_segment_id', segmentId);
		if (error) throw error;
		return data?.[0]?.state;
	}

	test.beforeEach(async () => {
		const admin = getAdminClient();
		const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: '2026-05-12T08:00:00Z',
			distance_m: 5_000,
			duration_s: 1_500,
			metadata: { title: 'Plain park run' },
			track: TRACK,
		});
		// The course runs through the midpoints of the track's chords, so the
		// run crosses its start and end lines; the run follows no route, so it
		// did not choose the course.
		const mid = (a: TrackPoint, b: TrackPoint) => ({ lat: (a.lat + b.lat) / 2, lng: (a.lng + b.lng) / 2 });
		courseName = `E2E Claim Loop ${tag}`;
		shortName = `Claim ${tag}`;
		const { data: seg, error: segErr } = await admin
			.from('global_segments')
			.insert({
				name: courseName,
				waypoints: TRACK.slice(1).map((p, i) => mid(TRACK[i], p)),
				distance_m: 790,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (segErr) throw segErr;
		segmentId = seg.id;
		const { data: park, error: parkErr } = await admin
			.from('parks')
			.insert({
				slug: `e2e-claim-${tag}`,
				name: `E2E Claim Park ${tag}`,
				agency: 'state',
				region_code: 'US-VA',
				country_code: 'US',
				timezone: 'America/New_York',
			})
			.select('id')
			.single();
		if (parkErr) throw parkErr;
		parkId = park.id;
		const { error: courseErr } = await admin.from('park_courses').insert({
			park_id: parkId,
			global_segment_id: segmentId,
			slug: 'claim-loop',
			short_name: shortName,
			course_shape: 'loop',
			geometry_source: 'osm',
		});
		if (courseErr) throw courseErr;
		await scoreRunOnServer(runId);
		expect(await effortState()).toBe('unclaimed');
	});

	test.afterEach(async () => {
		const admin = getAdminClient();
		await deleteRun(runId);
		await admin.from('parks').delete().eq('id', parkId).then(() => {}, () => {});
		await admin.from('global_segments').delete().eq('id', segmentId).then(() => {}, () => {});
	});

	test.describe('as the owner', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test('a time added on another course keeps the pending line of the course the run chose', async ({ page, mockRoute }) => {
			const { error } = await getAdminClient()
				.from('runs')
				.update({ metadata: { title: 'Plain park run', course_timing: 'finished' }, started_at: new Date().toISOString() })
				.eq('id', runId);
			if (error) throw error;
			await mockRoute(page, '**/rest/v1/rpc/run_park_courses_scored*', (route) =>
				route.fulfill({ status: 200, contentType: 'application/json', body: 'false' }),
			);
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'pending', { timeout: 20_000 });
			await page.getByTestId('run-course-claim').getByRole('button', { name: `Add to board: ${shortName}` }).click();
			await expect(page.getByTestId('run-park-course-chip')).toHaveCount(1, { timeout: 20_000 });
			await expect(line).toHaveAttribute('data-status', 'pending');
		});

		test('a run that chose no course offers its time, and Add to board puts it on the board with its place', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			const claim = page.getByTestId('run-course-claim');
			await expect(claim).toHaveCount(1, { timeout: 20_000 });
			await expect(claim).toContainText(`You also ran ${shortName} in 6:00`);
			await expect(claim).not.toContainText(courseName);
			await expect(claim).toContainText(
				"Only you can see this time. It doesn't count for your best time, done parks or achievements until you add it to the board.",
			);
			await expect(page.getByTestId('run-park-course-chip')).toHaveCount(0);
			const listed = page.getByTestId('run-catalogue-efforts').locator('li').filter({ hasText: courseName });
			await expect(listed.getByTestId('effort-not-on-board')).toHaveCount(1);

			const claimed = page.waitForResponse(
				(res) => res.url().includes('/rest/v1/rpc/claim_park_course_effort') && res.request().method() === 'POST',
			);
			await claim.getByRole('button', { name: `Add to board: ${shortName}` }).click();
			expect((await claimed).status()).toBe(200);

			const chip = page.getByTestId('run-park-course-chip');
			await expect(chip).toHaveCount(1, { timeout: 20_000 });
			await expect(chip).toContainText(shortName);
			await expect(chip).toContainText('6:00');
			// 12 May 2026 08:00 UTC is May in New York too.
			await expect(chip).toContainText('#1 in May, #1 in 2026');
			await expect(page.getByTestId('run-course-claim')).toHaveCount(0);
			await expect(listed.locator('.rank-pill')).toHaveText('#1');
			await expect(page.getByTestId('effort-not-on-board')).toHaveCount(0);
			expect(await effortState()).toBe('ok');
			// The button went with its line: the result is spoken, and focus is
			// on the chip that took its place rather than on the page body.
			await expect(page.getByTestId('toast-live-polite')).toContainText(`Added. Your ${shortName} time is on the board.`);
			await expect(chip).toBeFocused();
		});

		test.describe("linked to the course's route", () => {
			let routeId: string;

			test.beforeEach(async () => {
				const admin = getAdminClient();
				routeId = await insertRoute({
					user_id: USER_A.id,
					name: `E2E Claim Route ${shortName}`,
					waypoints: TRACK.map((p) => ({ lat: p.lat, lng: p.lng })),
					distance_m: 920,
				});
				const { error: courseErr } = await admin
					.from('park_courses')
					.update({ route_id: routeId })
					.eq('global_segment_id', segmentId);
				if (courseErr) throw courseErr;
				// The link is offered only when the run is about as long as the route.
				const { error: runErr } = await admin.from('runs').update({ distance_m: 920 }).eq('id', runId);
				if (runErr) throw runErr;
			});

			test.afterEach(async () => {
				await getAdminClient().from('park_courses').update({ route_id: null }).eq('global_segment_id', segmentId);
				await deleteRoute(routeId);
			});

			test('the time the link put on the board loses its Add to board without a reload', async ({ page }) => {
				await page.goto(`/runs/${runId}`);
				await expect(page.getByTestId('run-course-claim-add')).toHaveCount(1, { timeout: 20_000 });
				await expect(page.getByTestId('effort-not-on-board')).toHaveCount(1);
				await page.locator('.route-suggest-banner').getByRole('button', { name: 'Link', exact: true }).click();
				await expect(page.getByTestId('run-park-course-chip')).toContainText('#1 in May', { timeout: 20_000 });
				await expect(page.getByTestId('run-course-claim')).toHaveCount(0);
				await expect(page.getByTestId('effort-not-on-board')).toHaveCount(0);
				expect(await effortState()).toBe('ok');
			});

			test('Add to board is not offered while the server has still to score the linked run', async ({ page, mockRoute }) => {
				await mockRoute(page, '**/rest/v1/rpc/run_park_courses_scored*', (route) =>
					route.fulfill({ status: 200, contentType: 'application/json', body: 'false' }),
				);
				// The times as they stood before the pass: still unclaimed.
				let stored: string | null = null;
				await mockRoute(page, '**/rest/v1/rpc/run_park_course_times*', async (route) => {
					stored ??= await (await route.fetch()).text();
					await route.fulfill({ status: 200, contentType: 'application/json', body: stored });
				});
				await page.goto(`/runs/${runId}`);
				await expect(page.getByTestId('run-course-claim-add')).toHaveCount(1, { timeout: 20_000 });
				await page.locator('.route-suggest-banner').getByRole('button', { name: 'Link', exact: true }).click();
				await expect(page.getByTestId('run-course-claim-link-check')).toHaveText(
					'Your time is being checked for the board. This can take a few minutes.',
				);
				await expect(page.getByTestId('run-course-claim-add')).toHaveCount(0);
			});
		});

		test('leaving the line alone changes nothing: the time is still offered on the next visit', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			await expect(page.getByTestId('run-course-claim')).toHaveCount(1, { timeout: 20_000 });
			await page.reload();
			await expect(page.getByTestId('run-course-claim')).toHaveCount(1, { timeout: 20_000 });
			await expect(page.getByTestId('run-park-course-chip')).toHaveCount(0);
			expect(await effortState()).toBe('unclaimed');
		});

		test('the segments list says the time is not on the board, never an unknown place', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			await expect(page.getByTestId('run-course-claim')).toHaveCount(1, { timeout: 20_000 });
			await expect(page.getByTestId('effort-not-on-board')).toHaveText('Not on the board');
		});

		test('the admin panel says the time is its runner\'s to add and offers no decision', async ({ page }) => {
			const { data, error } = await getAdminClient()
				.from('global_segment_efforts')
				.select('id')
				.eq('run_id', runId)
				.eq('global_segment_id', segmentId)
				.single();
			if (error) throw error;
			await page.goto(`/admin/reports?effort=${data.id}`);
			const panel = page.getByTestId('admin-effort-panel');
			await expect(panel.getByTestId('admin-effort-state')).toHaveText('Not added to a board by the runner', {
				timeout: 20_000,
			});
			await expect(panel.getByTestId('admin-effort-unclaimed')).toContainText('only its runner can add it');
			await expect(panel.getByTestId('admin-effort-reason')).toHaveCount(0);
			await expect(panel.getByRole('button')).toHaveCount(0);
		});

		test('a closed course refuses the claim under the time, and the time stays off the board', async ({
			page,
			mockRoute,
		}) => {
			await mockRoute(page, CLAIM_RPC, (route) =>
				route.fulfill({
					status: 400,
					contentType: 'application/json',
					body: JSON.stringify({ code: '55000', message: 'course is closed', details: null, hint: null }),
				}),
			);
			await page.goto(`/runs/${runId}`);
			const claim = page.getByTestId('run-course-claim');
			await expect(claim).toHaveCount(1, { timeout: 20_000 });
			await claim.getByTestId('run-course-claim-add').click();
			await expect(claim.getByTestId('run-course-claim-refused')).toContainText('This course is closed right now');
			await expect(claim.getByTestId('run-course-claim-add')).toBeEnabled();
			await expect(page.getByTestId('run-park-course-chip')).toHaveCount(0);
			expect(await effortState()).toBe('unclaimed');
		});
	});

	test.describe('as someone else', () => {
		test.use({ storageState: USER_B.storageStatePath });

		test('nobody else is shown the time or the offer', async ({ page, mockRoute }) => {
			const admin = getAdminClient();
			await admin.from('runs').update({ is_public: true }).eq('id', runId);
			await mockRoute(page, CLAIM_RPC, (route) => route.fallback(), {
				neverFires: 'only the run owner can add a time to the board',
			});
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Plain park run' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByText('0 comments')).toBeVisible();
			await expect(page.getByTestId('run-course-claim')).toHaveCount(0);
			await expect(page.getByTestId('effort-not-on-board')).toHaveCount(0);
			await expect(page.getByText(courseName)).toHaveCount(0);
			await expect(page.getByText(shortName)).toHaveCount(0);
		});
	});
});
