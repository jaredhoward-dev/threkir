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
 * finished. A run on no course, and anyone but the owner, see no line.
 *
 * The scorer's candidate lookup (`global_segments_in_bbox`) is the request
 * each test holds or fails, so the pending and failed lines are asserted while
 * they are on screen rather than inferred from their absence.
 *
 * The run is in Melbourne, far from every course, so the scorer finds nothing
 * and the run holds neither a time nor an attempt.
 */

const TRACK: TrackPoint[] = Array.from({ length: 8 }, (_, i) => ({
	lat: -37.7 + i * 0.001,
	lng: 144.86 + (i % 2) * 0.0008,
	ele: 20,
	ts: new Date(Date.UTC(2026, 4, 12, 8, i)).toISOString(),
}));

const ATTEMPTS_RPC = '**/rest/v1/rpc/get_run_park_course_attempts*';
const CANDIDATES_RPC = '**/rest/v1/rpc/global_segments_in_bbox*';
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
