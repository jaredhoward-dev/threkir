import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { doneOnceRunning, saveSession } from '../fixtures/session-runner';
import { USER_A } from '../fixtures/users';

/**
 * Resume after a reload (issue #1655). The runner writes its in-progress
 * record to localStorage after every step; reloading the plan offers
 * "Resume <plan> at step N?". Resume lands back on that step waiting for
 * Start (never mid-countdown); Save as partial logs a `partial` gym workout
 * from the steps done so far, with the time actually spent.
 */

type WorkoutRow = { id: string; duration_s: number | null; metadata: Record<string, unknown> };

test.describe('/sessions/[id] — resume after a reload', () => {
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

	async function seedPlan(): Promise<{ planId: string; title: string }> {
		const admin = getAdminClient();
		const title = `e2e-resume ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: true, title, discipline: 'Mobility' })
			.select('id')
			.single();
		if (error) throw error;
		const planId = planRow!.id as string;
		createdPlanIds.push(planId);
		const { error: itemsError } = await admin.from('session_plan_items').insert([
			{ plan_id: planId, position: 0, movement_name: 'Pigeon', kind: 'hold', duration_s: 30 },
			{ plan_id: planId, position: 1, movement_name: 'Frog', kind: 'hold', duration_s: 30 },
			{ plan_id: planId, position: 2, movement_name: 'Squat', kind: 'reps', reps: 10 }
		]);
		if (itemsError) throw itemsError;
		return { planId, title };
	}

	async function runToSecondStep(
		page: import('@playwright/test').Page,
		planId: string,
		title: string,
		complete = false
	) {
		await page.goto(`/sessions/${planId}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		const name = runner.getByTestId('session-execution-band').getByTestId('session-step-name');
		await expect(name).toContainText('Pigeon');
		if (complete) {
			await runner.getByTestId('session-start-step').click();
			await doneOnceRunning(runner);
		} else await runner.getByTestId('session-execution-band').getByTestId('session-skip').click();
		await expect(name).toContainText('Frog');
	}

	test('a reload offers to resume, and Resume lands on the same step waiting', async ({ page }) => {
		const { planId, title } = await seedPlan();
		await runToSecondStep(page, planId, title);

		await page.reload();
		const offer = page.getByTestId('session-resume-offer');
		await expect(offer).toBeVisible({ timeout: 10_000 });
		await expect(offer).toContainText(`Resume ${title} at step 2?`);

		await offer.getByTestId('session-resume').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		await expect(
			runner.getByTestId('session-execution-band').getByTestId('session-step-name')
		).toContainText('Frog');
		await expect(runner.getByTestId('session-start-step')).toBeVisible();
		await expect(runner.getByTestId('session-lead-in')).toHaveCount(0);
	});

	test('Save as partial logs the steps done as a partial workout', async ({ page }) => {
		const admin = getAdminClient();
		const { planId, title } = await seedPlan();
		await runToSecondStep(page, planId, title, true);

		await page.reload();
		const offer = page.getByTestId('session-resume-offer');
		await expect(offer).toBeVisible({ timeout: 10_000 });
		await offer.getByTestId('session-resume-save-partial').click();
		await expect(page.getByText('Partial workout saved.')).toBeVisible({ timeout: 10_000 });
		await expect(offer).toBeHidden();

		let workout: WorkoutRow | undefined;
		await expect
			.poll(
				async () => {
					const { data } = await admin
						.from('gym_workouts')
						.select('id, duration_s, metadata')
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
		expect(workout!.metadata.session_adherence).toBe('partial');
		const results = workout!.metadata.session_step_results as Array<{ movement_name: string }>;
		expect(results.map((r) => r.movement_name)).toEqual(['Pigeon']);
		// The time actually spent, nowhere near the plan's 60 s estimate.
		expect(workout!.duration_s === null || workout!.duration_s < 60).toBe(true);

		await page.reload();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('session-resume-offer')).toHaveCount(0);
	});

	test('ending early offers to save, and saves a partial workout', async ({ page }) => {
		const admin = getAdminClient();
		const { planId, title } = await seedPlan();
		await runToSecondStep(page, planId, title, true);

		const end = page.getByTestId('session-abandon');
		await end.click();
		const dialog = page.getByTestId('session-abandon-dialog');
		await expect(dialog).toContainText('End session?');
		await expect(dialog.getByRole('button', { name: 'Discard' })).toBeVisible();
		await dialog.getByRole('button', { name: 'Keep going' }).click();
		await expect(dialog).toBeHidden();
		await expect(page.getByTestId('session-runner')).toBeVisible();

		await end.click();
		await expect(dialog).toContainText('You have done all or part of 1 of 3 movements.');
		await dialog.getByRole('button', { name: 'Review and save' }).click();
		// The summary can still be left for the session it came from.
		const runner = page.getByTestId('session-runner');
		await expect(runner.getByRole('heading', { name: 'Partly done' })).toBeVisible();
		await runner.getByTestId('session-summary-back').click();
		await expect(runner.getByTestId('session-step-name')).toHaveText('Frog');
		await end.click();
		await dialog.getByRole('button', { name: 'Review and save' }).click();
		await expect(runner.getByTestId('session-summary-movement')).toHaveCount(3);
		await expect(runner.getByTestId('session-summary-done')).toHaveText('1');
		await expect(runner.getByTestId('session-summary-left')).toHaveText('2');
		await expect(runner.getByTestId('session-strip')).toHaveAttribute(
			'aria-label',
			'1 completed, 0 skipped, 2 not reached.'
		);
		await saveSession(runner);
		await expect(page.getByText('Partial workout saved.')).toBeVisible({ timeout: 10_000 });

		const { data } = await admin
			.from('gym_workouts')
			.select('id, duration_s, metadata')
			.eq('user_id', USER_A.id);
		const workout = ((data ?? []) as WorkoutRow[]).find(
			(w) => w.metadata?.session_plan_id === planId
		)!;
		createdWorkoutIds.push(workout.id);
		expect(workout.metadata.session_adherence).toBe('partial');
		const results = workout.metadata.session_step_results as Array<{ movement_name: string }>;
		expect(results.map((r) => r.movement_name)).toEqual(['Pigeon']);

		await page.goto(`/gym/${workout.id}`);
		await expect(page.getByTestId('gym-partial-chip')).toHaveText('Partial');
	});

	test('with nothing completed, ending offers only to keep going or discard', async ({ page }) => {
		const { planId, title } = await seedPlan();
		await runToSecondStep(page, planId, title);
		await page.getByTestId('session-abandon').click();
		const dialog = page.getByTestId('session-abandon-dialog');
		await expect(dialog).toContainText('there is nothing to save');
		await expect(dialog.getByRole('button', { name: 'Review and save' })).toHaveCount(0);
	});
});
