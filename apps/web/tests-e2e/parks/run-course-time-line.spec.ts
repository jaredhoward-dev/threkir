import { expect, test } from '../fixtures/test';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import type { TrackPoint } from '../../src/lib/types';

/**
 * Run detail's course time line (issue #1584): a run the phone recorded on a
 * park course carries `metadata.course_timing`, and while it holds no time
 * and no attempt card its owner sees one line: the clock never started; not
 * ready yet while the page's own scorer is still working; could not be
 * checked, with Retry, when that scorer failed; and nothing once it has
 * finished, or once the server says its own pass has scored the run
 * (`run_park_courses_scored`). A run on no course, and anyone but the owner,
 * see no line.
 *
 * The scorer's candidate lookup (`global_segments_in_bbox`) is the request
 * each test holds or fails, so the pending and failed lines are asserted while
 * they are on screen rather than inferred from their absence.
 *
 * The run is in Melbourne, far from every course, so the scorer finds nothing
 * and the run holds neither a time nor an attempt. No server pass runs in
 * this stack, so the server's answer is false unless a test fulfils it.
 */

const TRACK: TrackPoint[] = Array.from({ length: 8 }, (_, i) => ({
	lat: -37.7 + i * 0.001,
	lng: 144.86 + (i % 2) * 0.0008,
	ele: 20,
	ts: new Date(Date.UTC(2026, 4, 12, 8, i)).toISOString(),
}));

const ATTEMPTS_RPC = '**/rest/v1/rpc/get_run_park_course_attempts*';
const CANDIDATES_RPC = '**/rest/v1/rpc/global_segments_in_bbox*';
const SCORED_RPC = '**/rest/v1/rpc/run_park_courses_scored*';
const PENDING = 'Your course time is not ready yet. It shows here once this run has uploaded and been checked.';
const CHECK_FAILED = 'We could not check your course time. Try again.';
const NOT_STARTED =
	'No course time for this run. The clock never started because you did not set off from inside the start box.';

test.describe('run detail course time line', () => {
	let runId: string;

	async function seed(metadata: Record<string, unknown>) {
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: '2026-05-12T08:00:00Z',
			distance_m: 3_200,
			duration_s: 1_100,
			metadata: { title: 'Course time run', ...metadata },
			track: TRACK,
		});
	}

	test.afterEach(async () => {
		await deleteRun(runId);
	});

	test.describe('as the owner', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test('timing that never started says so and why', async ({ page }) => {
			await seed({ course_timing: 'not_started' });
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toBeVisible({ timeout: 20_000 });
			await expect(line).toHaveText(NOT_STARTED);
			await expect(line).toHaveAttribute('data-status', 'notStarted');
		});

		test('a finished course says pending while the scorer works, then nothing once it found no time', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
			let release!: () => void;
			const held = new Promise<void>((resolve) => (release = resolve));
			await mockRoute(page, CANDIDATES_RPC, async (route) => {
				await held;
				await route.fallback();
			});
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toBeVisible({ timeout: 20_000 });
			await expect(line).toHaveText(PENDING);
			await expect(line).toHaveAttribute('data-status', 'pending');
			release();
			await expect(line).toHaveCount(0, { timeout: 20_000 });
		});

		test('a scorer that fails says the time could not be checked, and Retry scores again', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'started' });
			let failing = true;
			await mockRoute(page, CANDIDATES_RPC, (route) =>
				failing
					? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
					: route.fallback(),
			);
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'failed', { timeout: 20_000 });
			await expect(line).toContainText(CHECK_FAILED);
			failing = false;
			await line.getByRole('button', { name: 'Retry' }).click();
			await expect(line).toHaveCount(0, { timeout: 20_000 });
		});

		test('a run the server has scored drops the pending line while the page scorer is still working', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
			let release!: () => void;
			const scoring = new Promise<void>((resolve) => (release = resolve));
			await mockRoute(page, CANDIDATES_RPC, async (route) => {
				await scoring;
				await route.fallback();
			});
			let answer!: () => void;
			const held = new Promise<void>((resolve) => (answer = resolve));
			await mockRoute(page, SCORED_RPC, async (route) => {
				await held;
				await route.fulfill({ status: 200, contentType: 'application/json', body: 'true' });
			});
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'pending', { timeout: 20_000 });
			answer();
			await expect(line).toHaveCount(0, { timeout: 20_000 });
			release();
		});

		test('a run the server has scored drops the could-not-check line with no Retry', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'started' });
			await mockRoute(page, CANDIDATES_RPC, (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' }),
			);
			let answer!: () => void;
			const held = new Promise<void>((resolve) => (answer = resolve));
			await mockRoute(page, SCORED_RPC, async (route) => {
				await held;
				await route.fulfill({ status: 200, contentType: 'application/json', body: 'true' });
			});
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'failed', { timeout: 20_000 });
			answer();
			await expect(line).toHaveCount(0, { timeout: 20_000 });
		});

		test('a failed read of the server answer is not "scored": the could-not-check line and Retry stay', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'started' });
			await mockRoute(page, CANDIDATES_RPC, (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' }),
			);
			const answered = page.waitForResponse(SCORED_RPC);
			await mockRoute(page, SCORED_RPC, (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' }),
			);
			await page.goto(`/runs/${runId}`);
			await answered;
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'failed', { timeout: 20_000 });
			await expect(line.getByRole('button', { name: 'Retry' })).toBeVisible();
		});

		test('a run still pending is asked about again 30 s later, and a yes then drops the line', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
			let release!: () => void;
			const scoring = new Promise<void>((resolve) => (release = resolve));
			await mockRoute(page, CANDIDATES_RPC, async (route) => {
				await scoring;
				await route.fallback();
			});
			let asked = 0;
			await mockRoute(page, SCORED_RPC, (route) =>
				route.fulfill({
					status: 200,
					contentType: 'application/json',
					body: ++asked === 1 ? 'false' : 'true',
				}),
			);
			await page.clock.install();
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'pending', { timeout: 20_000 });
			await expect.poll(() => asked).toBe(1);
			await page.clock.fastForward(30_000);
			await expect(line).toHaveCount(0, { timeout: 20_000 });
			expect(asked).toBe(2);
			release();
		});

		test('the server is not asked about a run whose timing never started', async ({ page, mockRoute }) => {
			await seed({ course_timing: 'not_started' });
			await mockRoute(page, SCORED_RPC, (route) => route.fallback(), {
				neverFires: 'only a run the recorder timed on a course can be pending',
			});
			await page.goto(`/runs/${runId}`);
			await expect(page.getByTestId('run-course-time-line')).toHaveAttribute('data-status', 'notStarted', {
				timeout: 20_000,
			});
		});

		test('a failed attempts read shows no line, since an attempt card may be missing', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'not_started' });
			await mockRoute(page, ATTEMPTS_RPC, (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' }),
			);
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Segments' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByTestId('run-course-time-line')).toHaveCount(0);
		});

		test('a run on no course shows no line', async ({ page }) => {
			await seed({});
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Segments' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByTestId('run-course-time-line')).toHaveCount(0);
		});
	});

	test.describe('as someone else', () => {
		test.use({ storageState: USER_B.storageStatePath });

		test("the line is the owner's alone", async ({ page }) => {
			await seed({ course_timing: 'not_started' });
			await getAdminClient().from('runs').update({ is_public: true }).eq('id', runId);
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Course time run' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByText('0 comments')).toBeVisible();
			await expect(page.getByTestId('run-course-time-line')).toHaveCount(0);
		});
	});
});
