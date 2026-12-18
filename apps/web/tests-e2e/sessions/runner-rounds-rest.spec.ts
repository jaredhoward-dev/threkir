import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { pressDone } from '../fixtures/session-runner';

/**
 * Session follow-along player — a circuit block (issue #1654). A block with
 * two rounds and a rest between moves runs every move twice, shows which
 * round is on, shows each rest with the next move, and logs the rests
 * without counting them in adherence: skipping every rest still finishes
 * the session as `completed`.
 *
 * Reps moves only, so every advance is a tap and never a race with a timer;
 * the rests are timed, so each one is skipped.
 *
 * The same circuit, made public, reads on /share/session/<id> to a signed-out
 * visitor as the expanded sequence: each move once per round, with the rests
 * between them.
 */

type WorkoutRow = { id: string; metadata: Record<string, unknown> };

test.describe('/sessions/[id] — follow-along rounds + rests', () => {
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

	test('a two-round circuit shows its round and previews the move after each rest', async ({
		page
	}) => {
		const admin = getAdminClient();
		const title = `e2e-rounds ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: false, title, discipline: 'Circuit' })
			.select('id')
			.single();
		if (error) throw error;
		const planId = planRow!.id as string;
		createdPlanIds.push(planId);

		const { data: blockRow, error: blockError } = await admin
			.from('session_plan_blocks')
			.insert({ plan_id: planId, position: 0, name: 'Circuit', rounds: 2, rest_between_s: 30 })
			.select('id')
			.single();
		if (blockError) throw blockError;
		const { error: itemsError } = await admin.from('session_plan_items').insert(
			['Squat', 'Lunge'].map((movement_name, position) => ({
				plan_id: planId,
				block_id: blockRow!.id as string,
				position,
				movement_name,
				kind: 'reps',
				reps: 10,
				per_side: false
			}))
		);
		if (itemsError) throw itemsError;

		await page.goto(`/sessions/${planId}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		const band = runner.getByTestId('session-execution-band');
		const name = band.getByTestId('session-step-name');
		const round = band.getByTestId('session-round');

		for (const [roundNo, isLastRound] of [
			[1, false],
			[2, true]
		] as const) {
			await expect(name).toHaveText('Squat');
			await expect(round).toHaveText(`Round ${roundNo} of 2`);
			await pressDone(runner);

			await expect(name).toHaveText('Rest');
			await expect(band.getByTestId('session-next')).toContainText('Next: Lunge');
			await band.getByTestId('session-skip').click();

			await expect(name).toHaveText('Lunge');
			await pressDone(runner);
			if (!isLastRound) {
				await expect(name).toHaveText('Rest');
				await expect(band.getByTestId('session-next')).toContainText('Next: Squat');
				await band.getByTestId('session-skip').click();
			}
		}

		await expect(runner).toBeHidden({ timeout: 10_000 });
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

		expect(workout!.metadata.session_adherence).toBe('completed');
		const results = workout!.metadata.session_step_results as Array<{
			kind: string;
			status: string;
			round: number;
		}>;
		expect(results.map((r) => r.kind)).toEqual([
			'reps',
			'rest',
			'reps',
			'rest',
			'reps',
			'rest',
			'reps'
		]);
		expect(results.map((r) => r.round)).toEqual([1, 1, 1, 1, 2, 2, 2]);
		expect(results.filter((r) => r.kind === 'rest').every((r) => r.status === 'skipped')).toBe(
			true
		);
	});

	test('the public share page lists every round of the circuit with its rests', async ({
		browser
	}) => {
		const admin = getAdminClient();
		const title = `e2e-rounds-share ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: false, title, discipline: 'Circuit', is_public: true })
			.select('id')
			.single();
		if (error) throw error;
		const planId = planRow!.id as string;
		createdPlanIds.push(planId);

		const { data: blockRow, error: blockError } = await admin
			.from('session_plan_blocks')
			.insert({ plan_id: planId, position: 0, name: 'Circuit', rounds: 2, rest_between_s: 30 })
			.select('id')
			.single();
		if (blockError) throw blockError;
		const { error: itemsError } = await admin.from('session_plan_items').insert(
			['Squat', 'Lunge'].map((movement_name, position) => ({
				plan_id: planId,
				block_id: blockRow!.id as string,
				position,
				movement_name,
				kind: 'reps',
				reps: 10,
				per_side: false
			}))
		);
		if (itemsError) throw itemsError;

		const ctx = await browser.newContext({ storageState: { cookies: [], origins: [] } });
		const page = await ctx.newPage();
		await page.goto(`/share/session/${planId}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		const steps = page.getByTestId('session-steps');
		await expect(steps.getByTestId('session-round-heading')).toHaveText([
			'Round 1 of 2',
			'Round 2 of 2'
		]);
		await expect(steps.locator('ol').nth(0).locator('li .step-label')).toHaveText([
			'Squat · 10 reps',
			'Rest · 30s',
			'Lunge · 10 reps',
			'Rest · 30s'
		]);
		await expect(steps.locator('ol').nth(1).locator('li .step-label')).toHaveText([
			'Squat · 10 reps',
			'Rest · 30s',
			'Lunge · 10 reps'
		]);
		await ctx.close();
	});
});
