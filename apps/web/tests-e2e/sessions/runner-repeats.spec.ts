import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { doneOnceRunning, pressDone, saveSession } from '../fixtures/session-runner';
import { readRows } from '../fixtures/db-read';

/**
 * Repeats inside one movement (issue #1690): the player shows which repeat is
 * on, rests between them, switches sides once when the plan says halfway, and
 * needs Start once although the plan waits between movements. Saving the plan
 * from the editor without touching its repeat fields keeps all three values,
 * and turning the movement into a rest there drops them.
 */
test.describe('/sessions/[id] - repeats inside a movement', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const planIds: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of planIds.splice(0)) {
			await admin.from('gym_workouts').delete().eq('metadata->>session_plan_id', id);
			await admin.from('session_plans').delete().eq('id', id);
		}
	});

	async function seedPlan(): Promise<{ id: string; title: string }> {
		const admin = getAdminClient();
		const title = `e2e-repeats ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: true, title })
			.select('id')
			.single();
		if (error) throw error;
		const id = data.id as string;
		planIds.push(id);
		const { error: itemError } = await admin.from('session_plan_items').insert({
			plan_id: id,
			position: 0,
			movement_name: 'Side plank',
			kind: 'hold',
			duration_s: 60,
			per_side: true,
			repeats: 2,
			rest_s: 60,
			side_order: 'halfway'
		});
		if (itemError) throw itemError;
		return { id, title };
	}

	test('every left repeat, a switch, then every right, on one Start', async ({ page }) => {
		const { id, title } = await seedPlan();
		await page.goto(`/sessions/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		const name = runner.getByTestId('session-step-name');
		const side = runner.getByTestId('session-side');
		const repeat = runner.getByTestId('session-repeat-count');
		const start = runner.getByTestId('session-start-step');
		const status = runner.getByTestId('session-phase-status');

		await expect(start).toBeVisible();
		for (const which of ['Left side', 'Right side']) {
			await expect(side).toHaveText(which);
			await expect(repeat).toHaveText('Repeat 1 of 2');
			await doneOnceRunning(runner);
			await expect(name).toHaveText('Rest');
			await expect(repeat).toHaveText('Then Repeat 2 of 2');
			await expect(status).toHaveText('Rest, Then Repeat 2 of 2');
			await pressDone(runner);
			await expect(side).toHaveText(which);
			await expect(repeat).toHaveText('Repeat 2 of 2');
			await expect(start).toBeHidden();
			// Nothing asks for a tap here, so the status region says the phase
			// and the repeat for a screen reader.
			await expect(status).toHaveText(/, Repeat 2 of 2$/);
			await doneOnceRunning(runner);
		}
		await saveSession(runner);
		await expect(page.getByText('Session saved.')).toBeVisible({ timeout: 10_000 });
	});

	test('saving the plan from the editor keeps the repeats', async ({ page }) => {
		const { id, title } = await seedPlan();
		await page.goto(`/sessions/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-actions-trigger').click();
		await page.getByTestId('session-edit').click();
		const modal = page.locator('.modal');
		await modal.getByLabel('Title').fill(`${title} edited`);
		await modal.getByRole('button', { name: 'Save', exact: true }).click();
		await expect(modal).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByRole('heading', { name: `${title} edited` })).toBeVisible({
			timeout: 10_000
		});
		const items = await readRows(
			'the saved plan items',
			getAdminClient().from('session_plan_items').select('repeats, rest_s, side_order').eq('plan_id', id)
		);
		expect(items).toEqual([{ repeats: 2, rest_s: 60, side_order: 'halfway' }]);
	});

	test('turning a repeating movement into a rest drops its repeats on save', async ({ page }) => {
		const { id, title } = await seedPlan();
		await page.goto(`/sessions/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-actions-trigger').click();
		await page.getByTestId('session-edit').click();
		const modal = page.locator('.modal');
		const card = modal.getByTestId('session-movement');
		await card.getByTestId('session-movement-row').click();
		await card.getByRole('radio', { name: 'Rest' }).check();
		await modal.getByRole('button', { name: 'Save', exact: true }).click();
		// The database refuses a rest with repeats, so a save that kept them
		// would leave the editor open.
		await expect(modal).toHaveCount(0, { timeout: 10_000 });
		const items = await readRows(
			'the saved plan items',
			getAdminClient().from('session_plan_items').select('kind, repeats, rest_s').eq('plan_id', id)
		);
		expect(items).toEqual([{ kind: 'rest', repeats: 1, rest_s: null }]);
	});
});
