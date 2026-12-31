import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { pickRunnerAction, pressSkip, saveSession } from '../fixtures/session-runner';

/**
 * Session follow-along pacing (issue #1653). A plan that waits between steps
 * shows each timed step with a Start button and counts nothing until it is
 * tapped; Start runs a "Get ready" lead-in; the right side of a per-side hold
 * follows a "Switch sides" countdown instead of waiting; Back from the start
 * of a step returns to the one before; a skipped step is logged as skipped.
 *
 * Holds are 2 s so the run stays short; the 3 s lead-in and switch pause are
 * the runner's defaults.
 */

type WorkoutRow = { id: string; metadata: Record<string, unknown> };

test.describe('/sessions/[id] — follow-along pacing', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const createdPlanIds: string[] = [];
	const createdWorkoutIds: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of createdWorkoutIds.splice(0)) {
			try {
				await admin.from('gym_workouts').delete().eq('id', id);
			} catch (_) {
				/* best-effort */
			}
		}
		for (const id of createdPlanIds.splice(0)) {
			try {
				await admin.from('session_plans').delete().eq('id', id);
			} catch (_) {
				/* best-effort */
			}
		}
	});

	test('waits for Start, leads in, pauses to switch sides, and logs a skip', async ({ page }) => {
		const admin = getAdminClient();
		const title = `e2e-pacing ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: true, title, discipline: 'Mobility' })
			.select('id')
			.single();
		if (error) throw error;
		const planId = planRow!.id as string;
		createdPlanIds.push(planId);

		const { error: itemsError } = await admin.from('session_plan_items').insert([
			{
				plan_id: planId,
				position: 0,
				movement_name: 'Pigeon',
				kind: 'hold',
				duration_s: 2,
				per_side: true
			},
			{
				plan_id: planId,
				position: 1,
				movement_name: 'Child pose',
				kind: 'hold',
				duration_s: 2,
				per_side: false
			}
		]);
		if (itemsError) throw itemsError;

		await page.goto(`/sessions/${planId}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		const band = runner.getByTestId('session-execution-band');
		const name = band.getByTestId('session-step-name');
		const startStep = runner.getByTestId('session-start-step');
		const leadIn = runner.getByTestId('session-lead-in');

		await expect(name).toContainText('Pigeon');
		await expect(startStep).toBeVisible();
		await expect(band.getByTestId('session-remaining')).toHaveCount(0);
		// A waiting step says how long it is, and Start is its one filled button.
		await expect(band.getByTestId('session-target')).toHaveText('2');
		await expect(runner.locator('.btn-primary')).toHaveCount(1);
		await expect(band.getByTestId('session-done')).toHaveCount(0);

		await startStep.click();
		await expect(leadIn).toHaveAttribute('data-phase', 'lead_in');
		await expect(band.getByTestId('session-phase')).toHaveText(/Get ready/);
		await expect(runner.getByTestId('session-phase-status')).toHaveText('Get ready');
		await expect(band.getByTestId('session-remaining')).toBeVisible({ timeout: 5_000 });
		await expect(band.getByTestId('session-done')).toHaveText('Finish move');

		await expect(leadIn).toHaveAttribute('data-phase', 'switching', { timeout: 5_000 });
		await expect(band.getByTestId('session-phase')).toHaveText(/Switch sides/);
		await expect(band.getByTestId('session-side')).toHaveText('Right side');
		await expect(startStep).toHaveCount(0);

		await expect(name).toHaveText('Child pose', { timeout: 10_000 });
		await expect(startStep).toBeVisible();

		await pickRunnerAction(runner, 'session-back');
		await expect(name).toContainText('Pigeon');
		await expect(startStep).toBeVisible();
		await pressSkip(runner);
		await expect(name).toHaveText('Child pose');
		// Skip moves on, it does not start the next movement.
		await expect(startStep).toBeVisible();
		await expect(leadIn).toHaveCount(0);
		await pressSkip(runner);

		await saveSession(runner);
		await expect(page.getByText('Session saved.')).toBeVisible({ timeout: 10_000 });

		let workout: WorkoutRow | undefined;
		await expect
			.poll(
				async () => {
					const { data } = await admin
						.from('gym_workouts')
						.select('id, metadata')
						.eq('user_id', USER_A.id);
					workout = ((data ?? []) as WorkoutRow[]).find(
						(w) => w.metadata?.session_plan_id === planId
					);
					return !!workout;
				},
				{ timeout: 10_000 }
			)
			.toBe(true);
		createdWorkoutIds.push(workout!.id);

		const results = workout!.metadata.session_step_results as Array<{
			side?: string;
			status: string;
		}>;
		// Back reopened the right side and cleared its result; it was skipped.
		expect(results.map((r) => [r.side ?? null, r.status])).toEqual([
			['left', 'completed'],
			['right', 'skipped'],
			[null, 'skipped']
		]);
		expect(workout!.metadata.session_adherence).toBe('partial');
	});

	test('Start and Done keep the focus, and one held key does not press both', async ({ page }) => {
		const admin = getAdminClient();
		const title = `e2e-pacing-focus ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: true, title, discipline: 'Mobility' })
			.select('id')
			.single();
		if (error) throw error;
		const planId = planRow!.id as string;
		createdPlanIds.push(planId);
		const { error: itemsError } = await admin.from('session_plan_items').insert(
			['Pigeon', 'Child pose'].map((movement_name, position) => ({
				plan_id: planId,
				position,
				movement_name,
				kind: 'hold',
				duration_s: 30,
				per_side: false
			}))
		);
		if (itemsError) throw itemsError;

		await page.goto(`/sessions/${planId}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		const name = runner.getByTestId('session-step-name');
		const start = runner.getByTestId('session-start-step');
		const done = runner.getByTestId('session-done');

		// Held past the 700 ms in which a Done after a step begins is ignored.
		await expect(start).toBeVisible();
		await start.focus();
		await page.keyboard.down('Enter');
		for (let i = 0; i < 20; i++) {
			await page.waitForTimeout(50);
			await page.keyboard.down('Enter');
		}
		await page.keyboard.up('Enter');
		await expect(name).toHaveText('Pigeon');
		await expect(done).toBeFocused();

		await page.keyboard.press('Enter');
		await expect(name).toHaveText('Child pose');
		await expect(start).toBeFocused();
	});
});
