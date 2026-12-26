import { expect, test } from '../fixtures/test';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import type { TrackPoint } from '../../src/lib/types';

/**
 * Run detail's course time line (issue #1584): a run the phone recorded on a
 * park course carries `metadata.course_timing`, and while it holds no time
 * and no attempt card its owner sees one line: the clock never started; not
 * ready yet until the server says its pass has scored the run
 * (`run_park_courses_scored`), and nothing once it has or once the run ended
 * more than 24 hours ago. The server's pass is the only scorer (decisions
 * § 2987). A run on no course, and anyone but the owner, see no line.
 *
 * The run is in Melbourne, far from every course, so it holds neither a time
 * nor an attempt. No server pass runs in this stack, so the server's answer
 * is false unless a test fulfils it.
 */

/** Eight fixes a minute apart from `startMs`. */
function track(startMs: number): TrackPoint[] {
	return Array.from({ length: 8 }, (_, i) => ({
		lat: -37.7 + i * 0.001,
		lng: 144.86 + (i % 2) * 0.0008,
		ele: 20,
		ts: new Date(startMs + i * 60_000).toISOString(),
	}));
}

const HOUR_MS = 3_600_000;

const ATTEMPTS_RPC = '**/rest/v1/rpc/get_run_park_course_attempts*';
const SCORED_RPC = '**/rest/v1/rpc/run_park_courses_scored*';
const PENDING = 'Your course time is not ready yet. It shows here once this run has uploaded and been checked.';
const NOT_STARTED =
	'No course time for this run. The clock never started because you did not set off from inside the start box.';

test.describe('run detail course time line', () => {
	let runId: string;

	/// A run that ended an hour ago, inside the 24-hour window the line waits
	/// for the server in, unless `hoursAgo` puts it further back.
	async function seed(metadata: Record<string, unknown>, hoursAgo = 1) {
		const startMs = Math.floor((Date.now() - hoursAgo * HOUR_MS) / 1000) * 1000 - 1_100_000;
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: new Date(startMs).toISOString(),
			distance_m: 3_200,
			duration_s: 1_100,
			metadata: { title: 'Course time run', ...metadata },
			track: track(startMs),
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

		test('a finished course says pending until the server says it has scored the run', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
			let answer!: () => void;
			const held = new Promise<void>((resolve) => (answer = resolve));
			await mockRoute(page, SCORED_RPC, async (route) => {
				await held;
				await route.fulfill({ status: 200, contentType: 'application/json', body: 'true' });
			});
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toBeVisible({ timeout: 20_000 });
			await expect(line).toHaveText(PENDING);
			await expect(line).toHaveAttribute('data-status', 'pending');
			answer();
			await expect(line).toHaveCount(0, { timeout: 20_000 });
		});

		test('a failed read of the server answer is not "scored": the pending line stays', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'started' });
			const answered = page.waitForResponse(SCORED_RPC);
			await mockRoute(page, SCORED_RPC, (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' }),
			);
			await page.goto(`/runs/${runId}`);
			await answered;
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'pending', { timeout: 20_000 });
			await expect(line.getByRole('button')).toHaveCount(0);
		});

		test('a run still pending is asked about again 30 s later, and a yes then drops the line', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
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
		});

		test('a pending run is not asked about while the tab is hidden, and is once on return', async ({
			page,
			mockRoute,
		}) => {
			await seed({ course_timing: 'finished' });
			let asked = 0;
			await mockRoute(page, SCORED_RPC, (route) => {
				asked++;
				return route.fulfill({ status: 200, contentType: 'application/json', body: 'false' });
			});
			const setVisibility = (state: DocumentVisibilityState) =>
				page.evaluate((value) => {
					Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => value });
					document.dispatchEvent(new Event('visibilitychange'));
				}, state);
			await page.clock.install();
			await page.goto(`/runs/${runId}`);
			const line = page.getByTestId('run-course-time-line');
			await expect(line).toHaveAttribute('data-status', 'pending', { timeout: 20_000 });
			await expect.poll(() => asked).toBe(1);

			await setVisibility('hidden');
			await page.clock.runFor(120_000);
			await setVisibility('visible');
			await expect.poll(() => asked).toBe(2);
			await expect(line).toHaveAttribute('data-status', 'pending');
		});

		test('a run that ended over 24 hours ago no longer says its time is on the way', async ({ page }) => {
			await seed({ course_timing: 'finished' }, 25);
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Segments' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByTestId('run-course-time-line')).toHaveCount(0);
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
