import { expect, test } from '../fixtures/test';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import type { TrackPoint } from '../../src/lib/types';

/**
 * Run detail's course time line (issue #1584): a run the phone recorded on a
 * park course carries `metadata.course_timing`, and while it holds no time
 * and no attempt card its owner sees one line: the clock never started, or
 * nothing once the page's own scorer has finished. A run on no course, and
 * anyone but the owner, see no line.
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

		test('a finished course the scorer found no time for stops saying pending', async ({ page }) => {
			await seed({ course_timing: 'finished' });
			await page.goto(`/runs/${runId}`);
			await expect(page.getByRole('heading', { name: 'Segments' })).toBeVisible({ timeout: 20_000 });
			await expect(page.getByTestId('run-course-time-line')).toHaveCount(0, { timeout: 20_000 });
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
