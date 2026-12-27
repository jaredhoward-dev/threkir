import { expect, test } from '../fixtures/test';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * Run detail's "Show this run on the board?" prompt (issue #1588): the owner
 * of a private run whose park course time counts on a board is asked once
 * whether to make the run public. Make public opens the same privacy-zone
 * confirm every other control uses; Not now is remembered for that run. A
 * public run, and a run whose time is off the board for another reason, are
 * never asked about.
 *
 * The run's course times are the fulfilled `run_park_course_times` answer, so
 * the test owns exactly what the server said about the run; the public flip
 * itself is the real write.
 */

const TIMES_RPC = '**/rest/v1/rpc/run_park_course_times*';

function courseTime(over: Record<string, unknown> = {}) {
	return {
		effort_id: '0b0a0d00-0000-4000-8000-000000000001',
		global_segment_id: '0b0a0d00-0000-4000-8000-000000000002',
		course_name: 'E2E Board Loop',
		course_slug: 'board-loop',
		park_name: 'E2E Board Park',
		park_slug: 'e2e-board-park',
		region_code: 'US-VA',
		time_seconds: 1302,
		started_at: '2026-05-12T08:00:00Z',
		season: 2026,
		season_rank: null,
		month: 5,
		month_rank: null,
		state: 'ok',
		state_reason: null,
		counts_on_boards: true,
		appeal_status: null,
		...over,
	};
}

test.describe('run detail board prompt', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let runId: string;

	async function seed(isPublic: boolean) {
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: '2026-05-12T08:00:00Z',
			distance_m: 5_000,
			duration_s: 1_500,
			is_public: isPublic,
			metadata: { title: 'Board prompt run' },
		});
	}

	test.afterEach(async () => {
		await deleteRun(runId);
	});

	test('a private run with a counted time asks, and Make public goes through the confirm', async ({
		page,
		mockRoute,
	}) => {
		await seed(false);
		await mockRoute(page, TIMES_RPC, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([courseTime()]) }),
		);
		await page.goto(`/runs/${runId}`);
		const prompt = page.getByTestId('run-board-prompt');
		await expect(prompt).toBeVisible({ timeout: 20_000 });
		await expect(prompt).toContainText('Show this run on the board?');
		await expect(prompt).toContainText('E2E Board Loop');
		await expect(prompt).toContainText('21:42');

		const chip = page.locator('.visibility-chip');
		await prompt.getByTestId('run-board-prompt-make-public').click();
		const dialog = page.getByTestId('share-confirm-dialog');
		await expect(dialog).toBeVisible({ timeout: 10_000 });
		await expect(chip).toContainText('Private');
		await dialog.getByRole('button', { name: 'Make public', exact: true }).click();
		await expect(chip).toContainText('Public', { timeout: 10_000 });
		await expect(prompt).toHaveCount(0);
		// The closed dialog gave focus back to the prompt, which then left.
		await expect(page.getByTestId('run-park-course-chip')).toBeFocused();
	});

	test('cancelling the confirm leaves the run private and the prompt in place', async ({ page, mockRoute }) => {
		await seed(false);
		await mockRoute(page, TIMES_RPC, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([courseTime()]) }),
		);
		await page.goto(`/runs/${runId}`);
		const prompt = page.getByTestId('run-board-prompt');
		await expect(prompt).toBeVisible({ timeout: 20_000 });
		await prompt.getByTestId('run-board-prompt-make-public').click();
		const dialog = page.getByTestId('share-confirm-dialog');
		await expect(dialog).toBeVisible({ timeout: 10_000 });
		await dialog.getByRole('button', { name: 'Cancel' }).click();
		await expect(dialog).toBeHidden();
		await expect(page.locator('.visibility-chip')).toContainText('Private');
		await expect(prompt).toBeVisible();
	});

	test('Not now hides the prompt and it stays hidden after a reload', async ({ page, mockRoute }) => {
		await seed(false);
		await mockRoute(page, TIMES_RPC, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([courseTime()]) }),
		);
		await page.goto(`/runs/${runId}`);
		const prompt = page.getByTestId('run-board-prompt');
		await expect(prompt).toBeVisible({ timeout: 20_000 });
		await prompt.getByTestId('run-board-prompt-dismiss').click();
		await expect(prompt).toHaveCount(0);
		await expect(page.getByTestId('run-park-course-chip')).toBeFocused();

		await page.reload();
		await expect(page.getByTestId('run-park-courses')).toBeVisible({ timeout: 20_000 });
		await expect(prompt).toHaveCount(0);
		await expect(page.locator('.visibility-chip')).toContainText('Private');
	});

	test('a time off the board for another reason shows its note and no prompt', async ({ page, mockRoute }) => {
		await seed(false);
		await mockRoute(page, TIMES_RPC, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					courseTime({ state: 'excluded', state_reason: 'It looks like it was recorded on a bike.', counts_on_boards: false }),
				]),
			}),
		);
		await page.goto(`/runs/${runId}`);
		await expect(page.getByTestId('run-park-course-standing-note')).toBeVisible({ timeout: 20_000 });
		await expect(page.getByTestId('run-board-prompt')).toHaveCount(0);
	});

	test('a run that is already public is not asked about', async ({ page, mockRoute }) => {
		await seed(true);
		await mockRoute(page, TIMES_RPC, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([courseTime()]) }),
		);
		await page.goto(`/runs/${runId}`);
		await expect(page.getByTestId('run-park-courses')).toBeVisible({ timeout: 20_000 });
		await expect(page.locator('.visibility-chip')).toContainText('Public');
		await expect(page.getByTestId('run-board-prompt')).toHaveCount(0);
	});
});
