import type { Locator, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import {
	catchUpButton,
	doneOnceRunning,
	pressDone,
	pressSkip,
	saveSession
} from '../fixtures/session-runner';
import { USER_A } from '../fixtures/users';

/**
 * Two ways not to lose a session (issue #1689): doing a movement that was
 * skipped or not reached from the end summary, and stopping now to carry on
 * later from the End session dialog.
 */

type Item = {
	movement_name: string;
	kind: 'hold' | 'reps';
	duration_s?: number;
	reps?: number;
	per_side?: boolean;
};
type Workout = { id: string; metadata: Record<string, unknown> };

const PIGEON: Item = { movement_name: 'Pigeon', kind: 'reps', reps: 5 };
const FROG: Item = { movement_name: 'Frog', kind: 'reps', reps: 8, per_side: true };
const PLANK: Item = { movement_name: 'Plank', kind: 'hold', duration_s: 2 };

test.describe('/sessions/[id] — catch up, and stop for now', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const planIds: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of planIds.splice(0)) {
			await admin.from('gym_workouts').delete().eq('metadata->>session_plan_id', id);
			await admin.from('session_plans').delete().eq('id', id);
		}
	});

	async function seedPlan(...items: Item[]): Promise<string> {
		const admin = getAdminClient();
		const { data, error } = await admin
			.from('session_plans')
			.insert({
				author_id: USER_A.id,
				wait_between_steps: true,
				title: `Hips ${Math.random().toString(36).slice(2, 7)}`
			})
			.select('id')
			.single();
		if (error) throw error;
		const planId = data!.id as string;
		planIds.push(planId);
		const { error: itemsError } = await admin
			.from('session_plan_items')
			.insert(items.map((item, position) => ({ per_side: false, ...item, plan_id: planId, position })));
		if (itemsError) throw itemsError;
		return planId;
	}

	async function start(page: Page): Promise<Locator> {
		await page.getByTestId('session-start').click();
		return page.getByTestId('session-runner');
	}

	async function logged(planId: string): Promise<Workout[]> {
		return (await readRows(
			'gym_workouts of the plan',
			getAdminClient()
				.from('gym_workouts')
				.select('id, metadata')
				.eq('user_id', USER_A.id)
				.eq('metadata->>session_plan_id', planId)
		)) as Workout[];
	}

	const name = (runner: Locator) => runner.getByTestId('session-step-name');
	const count = (runner: Locator, what: string) => runner.getByTestId(`session-summary-${what}`);

	test('a skipped movement is done from the summary, left half way, finished, and saved as done', async ({
		page
	}) => {
		const planId = await seedPlan(PIGEON, FROG, PLANK);
		await page.goto(`/sessions/${planId}`);
		const runner = await start(page);
		await pressDone(runner);
		await pressSkip(runner);
		await pressSkip(runner);
		await doneOnceRunning(runner);
		await expect(count(runner, 'skipped')).toHaveText('1');

		const doIt = catchUpButton(runner, 'Frog');
		await expect(doIt).toHaveAccessibleName('Do it now Frog');
		await expect(catchUpButton(runner, 'Pigeon')).toHaveCount(0);
		await doIt.click();
		await expect(name(runner)).toHaveText('Frog');
		await expect(runner.getByTestId('session-side')).toHaveText('Left side');
		await expect(runner.getByTestId('session-movement-count')).toHaveText('Movement 2 of 3');
		await expect(runner.getByTestId('session-abandon')).toHaveCount(0);
		await pressDone(runner);
		await expect(runner.getByTestId('session-side')).toHaveText('Right side');
		await expect(runner.getByTestId('session-done')).toHaveText('Finish move');
		await runner.getByTestId('session-catch-up-back').click();

		await expect(runner.getByRole('heading', { name: 'Partly done' })).toBeFocused();
		await expect(count(runner, 'partial')).toHaveText('1');
		await expect(doIt).toHaveText('Finish it');
		await doIt.click();
		await expect(runner.getByTestId('session-side')).toHaveText('Right side');
		await pressDone(runner);

		await expect(runner.getByRole('heading', { name: 'Session complete' })).toBeFocused();
		await expect(count(runner, 'done')).toHaveText('3');
		await expect(runner.getByTestId('session-catch-up')).toHaveCount(0);
		// Save session is where Finish move was, so it takes no press at first.
		await page.waitForTimeout(800);
		await saveSession(runner);
		await expect(page.getByText('Session saved.')).toBeVisible({ timeout: 10_000 });

		const [workout, ...more] = await logged(planId);
		expect(more).toEqual([]);
		expect(workout.metadata.session_adherence).toBe('completed');
		const results = workout.metadata.session_step_results as {
			movement_name: string;
			side?: string;
			status: string;
		}[];
		expect(results.map((r) => [r.movement_name, r.side ?? null, r.status])).toEqual([
			['Pigeon', null, 'completed'],
			['Frog', 'left', 'completed'],
			['Frog', 'right', 'completed'],
			['Plank', null, 'completed']
		]);
		const sets = (await readRows(
			'gym_sets of the workout',
			getAdminClient().from('gym_sets').select('exercise_name').eq('workout_id', workout.id)
		)) as { exercise_name: string }[];
		expect(sets.map((s) => s.exercise_name).sort()).toEqual(['Frog', 'Frog', 'Pigeon', 'Plank']);
	});

	test('a session run to its end logs only what was done, for the time it was held', async ({
		page
	}) => {
		const planId = await seedPlan({ ...PLANK, duration_s: 60 }, FROG, PIGEON);
		await page.goto(`/sessions/${planId}`);
		const runner = await start(page);
		await doneOnceRunning(runner);
		await pressDone(runner);
		await pressSkip(runner);
		await pressSkip(runner);
		await saveSession(runner);
		await expect(page.getByText('Session saved.')).toBeVisible({ timeout: 10_000 });

		const [workout] = await logged(planId);
		const sets = (await readRows(
			'gym_sets of the workout',
			getAdminClient()
				.from('gym_sets')
				.select('exercise_name, reps, duration_s')
				.eq('workout_id', workout.id)
				.order('set_index')
		)) as { exercise_name: string; reps: number | null; duration_s: number | null }[];
		expect(sets.map((s) => [s.exercise_name, s.reps])).toEqual([
			['Plank', null],
			['Frog', 8]
		]);
		expect(sets[0].duration_s).toBeLessThan(60);
		expect(sets[1].duration_s).toBeNull();

		await page.goto(`/gym/${workout.id}`);
		await expect(page.getByText('Plank').first()).toBeVisible();
		await expect(page.getByText('Pigeon')).toHaveCount(0);
	});

	test('with everything skipped there is nothing to save, and leaving logs nothing', async ({
		page
	}) => {
		const planId = await seedPlan(PIGEON, FROG);
		await page.setViewportSize({ width: 320, height: 640 });
		await openAtTextSize(page, `/sessions/${planId}`, 32, page.getByTestId('session-start'));
		const runner = await start(page);
		const skipAll = async () => {
			for (let i = 0; i < 3; i++) await pressSkip(runner);
		};
		await skipAll();
		await expect(runner.getByRole('heading', { name: 'Session summary' })).toBeFocused();
		await expect(runner.getByTestId('session-summary-nothing')).toHaveText(
			'Nothing is done yet, so there is nothing to save.'
		);
		await expect(runner.getByTestId('session-summary-save')).toHaveCount(0);
		expect(await itemsWiderThanScreen(page)).toEqual({ wide: [], cut: [] });

		await page.reload();
		await expect(page.getByTestId('session-start')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('session-resume-offer')).toHaveCount(0);

		await start(page);
		await skipAll();
		await runner.getByTestId('session-summary-discard').click();
		await expect(runner).toBeHidden();
		await expect(page.getByTestId('session-discard-dialog')).toHaveCount(0);
		expect(await logged(planId)).toEqual([]);
	});

	test('ended early, a movement not reached is done first and the session then passes over it', async ({
		page
	}) => {
		const planId = await seedPlan(PIGEON, FROG, { ...PIGEON, movement_name: 'Squat' });
		await page.goto(`/sessions/${planId}`);
		const runner = await start(page);
		await pressDone(runner);
		await runner.getByTestId('session-abandon').click();
		await page.getByRole('button', { name: 'Review and save' }).click();
		await catchUpButton(runner, 'Squat').click();
		await pressDone(runner);
		await expect(count(runner, 'done')).toHaveText('2');
		await expect(count(runner, 'left')).toHaveText('1');

		await runner.getByTestId('session-summary-back').click();
		await expect(name(runner)).toHaveText('Frog');
		await pressDone(runner);
		await expect(runner.getByTestId('session-done')).toHaveText('Finish session');
		await pressDone(runner);
		await expect(runner.getByRole('heading', { name: 'Session complete' })).toBeVisible();
	});

	test('a reload in the middle of a catch-up comes back to it, and then to the summary', async ({
		page
	}) => {
		const planId = await seedPlan(PIGEON, FROG);
		await page.goto(`/sessions/${planId}`);
		let runner = await start(page);
		await pressDone(runner);
		await pressSkip(runner);
		await pressSkip(runner);
		await catchUpButton(runner, 'Frog').click();
		await pressDone(runner);
		await expect(runner.getByTestId('session-side')).toHaveText('Right side');

		await page.reload();
		await expect(page.getByTestId('session-resume-finish-saving')).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-resume').click();
		runner = page.getByTestId('session-runner');
		await expect(name(runner)).toHaveText('Frog');
		await expect(runner.getByTestId('session-side')).toHaveText('Right side');
		await expect(runner.getByTestId('session-catch-up-back')).toBeVisible();
		await pressDone(runner);
		await expect(runner.getByRole('heading', { name: 'Session complete' })).toBeVisible();
		await expect(count(runner, 'done')).toHaveText('2');
	});

	test('Stop for now closes the player, logs nothing, and Resume carries on from the step', async ({
		page
	}) => {
		const planId = await seedPlan(PIGEON, FROG);
		await page.goto(`/sessions/${planId}`);
		const runner = await start(page);
		await pressDone(runner);
		await runner.getByTestId('session-abandon').click();
		const stop = page.getByTestId('session-stop-for-now');
		await expect(stop).toHaveAccessibleDescription(
			'“Stop for now” keeps what you have done and your place in this browser for 12 hours, unless you start another session or sign out.'
		);
		await stop.click();
		await expect(runner).toBeHidden();
		await expect(page.getByTestId('session-resume')).toBeFocused();
		expect(await logged(planId)).toEqual([]);

		await page.reload();
		await page.getByTestId('session-resume').click({ timeout: 10_000 });
		await expect(name(runner)).toHaveText('Frog');
		await pressDone(runner);
		await pressDone(runner);
		await expect(count(runner, 'done')).toHaveText('2');
	});

	test('a browser that cannot keep the session says so and leaves it open', async ({ page }) => {
		const planId = await seedPlan(PIGEON, FROG);
		await page.goto(`/sessions/${planId}`);
		const runner = await start(page);
		await pressDone(runner);
		await page.evaluate(() => {
			Storage.prototype.setItem = () => {
				throw new Error('quota');
			};
		});
		await runner.getByTestId('session-abandon').click();
		await page.getByTestId('session-stop-for-now').click();
		await expect(page.getByText("Couldn't keep your place in this browser")).toBeVisible();
		await page.getByRole('button', { name: 'Keep going' }).click();
		await expect(name(runner)).toHaveText('Frog');
	});

	test('the summary and the choice fit a 320 px screen at twice the text size', async ({ page }) => {
		const planId = await seedPlan(PIGEON, FROG);
		await page.setViewportSize({ width: 320, height: 640 });
		await openAtTextSize(page, `/sessions/${planId}`, 32, page.getByTestId('session-start'));
		const runner = await start(page);
		await pressDone(runner);
		await runner.getByTestId('session-abandon').click();
		const dialog = page.getByTestId('session-abandon-dialog');
		for (const button of await dialog.locator('.choice button').all()) {
			await button.scrollIntoViewIfNeeded();
			expect((await button.boundingBox())!.height).toBeGreaterThanOrEqual(44);
		}
		expect(await itemsWiderThanScreen(page)).toEqual({ wide: [], cut: [] });
		await dialog.getByRole('button', { name: 'Review and save' }).click();
		const doIt = catchUpButton(runner, 'Frog');
		await doIt.scrollIntoViewIfNeeded();
		expect((await doIt.boundingBox())!.height).toBeGreaterThanOrEqual(44);
		expect(await itemsWiderThanScreen(page)).toEqual({ wide: [], cut: [] });
	});
});
