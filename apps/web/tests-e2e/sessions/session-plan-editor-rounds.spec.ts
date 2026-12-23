import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow, readRows } from '../fixtures/db-read';

/**
 * SessionPlanEditor — the "Wait for me between steps" setting (decisions
 * § 3037) is on for a new plan, saves off when turned off, and a runner over
 * that plan leads every timed step in without a Start.
 *
 * And a circuit block authored through the editor (issue
 * #1654). Rounds and both rests are set on the block, an unnamed rest is
 * added as a movement, and after a save and a reload the editor reopens with
 * every value and the rows hold them. An unnamed rest used to be dropped on
 * save, because the editor kept only named rows (`savableSessionItems`).
 */

test.describe('/sessions — editor rounds + rests round-trip', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const createdTitles: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const title of createdTitles.splice(0)) {
			try {
				await admin.from('session_plans').delete().eq('title', title);
			} catch (_) {
				/* best-effort */
			}
		}
	});

	test('rounds, block rests and an unnamed rest survive save and reload', async ({ page }) => {
		const title = `e2e-editor-rounds ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		createdTitles.push(title);

		await page.goto('/sessions');
		await page.getByRole('button', { name: 'New session' }).click();
		const modal = page.locator('.modal', { hasText: 'New session' });
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByLabel('Title').fill(title);

		await modal.getByRole('button', { name: 'Add block' }).click();
		await modal.getByLabel('Block name', { exact: true }).fill('Circuit');
		await modal.getByTestId('session-block-rounds').fill('2');
		await modal.getByTestId('session-block-rest').fill('15');
		await modal.getByTestId('session-block-rest-rounds').fill('45');

		// The empty movement a new plan opens with moved into the first block.
		const cards = modal.getByTestId('session-movement');
		await cards.nth(0).getByTestId('session-movement-row').click();
		await cards.nth(0).getByRole('radio', { name: 'Reps' }).check();
		await cards.nth(0).getByLabel('Movement', { exact: true }).fill('Squat');
		await cards.nth(0).getByRole('spinbutton', { name: 'Reps' }).fill('10');

		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(1).getByRole('radio', { name: 'Rest' }).check();
		await cards.nth(1).getByLabel('Seconds', { exact: true }).fill('20');

		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(2).getByRole('radio', { name: 'Reps' }).check();
		await cards.nth(2).getByLabel('Movement', { exact: true }).fill('Lunge');
		await cards.nth(2).getByRole('spinbutton', { name: 'Reps' }).fill('8');

		await modal.getByRole('button', { name: 'Save', exact: true }).click();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });

		const admin = getAdminClient();
		const plan = await readRow(
			'session_plans by title',
			admin.from('session_plans').select('id').eq('title', title).single()
		);
		const blocks = await readRows(
			'session_plan_blocks by plan_id',
			admin
				.from('session_plan_blocks')
				.select('id, name, rounds, rest_between_s, rest_between_rounds_s')
				.eq('plan_id', plan.id)
		);
		expect(blocks).toHaveLength(1);
		expect(blocks[0]).toMatchObject({
			name: 'Circuit',
			rounds: 2,
			rest_between_s: 15,
			rest_between_rounds_s: 45
		});
		const items = await readRows(
			'session_plan_items by plan_id',
			admin
				.from('session_plan_items')
				.select('movement_name, kind, duration_s, reps, block_id')
				.eq('plan_id', plan.id)
				.order('position')
		);
		expect(items.map((it) => it.kind)).toEqual(['reps', 'rest', 'reps']);
		expect(items.every((it) => it.block_id === blocks[0].id)).toBe(true);
		expect(items[1].movement_name ?? '').toBe('');
		expect(items[1].duration_s).toBe(20);

		await page.reload();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		const steps = page.getByTestId('session-steps');
		await expect(steps.locator('li')).toHaveCount(3);
		await expect(steps.locator('li').nth(1)).toContainText('20 s');
		await expect(steps.getByTestId('session-block')).toContainText(
			'2 rounds · 15 s rest between movements · 45 s between rounds'
		);
		await expect(steps.getByTestId('session-repeat')).toContainText(
			'Repeat 2 times, resting 45 s in between'
		);

		await page.getByTestId('session-actions-trigger').click();
		await page.getByTestId('session-edit').click();
		const editor = page.locator('.modal');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		// A saved plan opens as a list, with every movement on one line.
		await expect(editor.getByTestId('session-movement')).toHaveCount(3);
		await expect(editor.getByLabel('Movement', { exact: true })).toHaveCount(0);
		await editor.getByRole('button', { name: 'Edit block: Circuit' }).click();
		await expect(editor.getByLabel('Block name', { exact: true })).toHaveValue('Circuit');
		await expect(editor.getByTestId('session-block-rounds')).toHaveValue('2');
		await expect(editor.getByTestId('session-block-rest')).toHaveValue('15');
		await expect(editor.getByTestId('session-block-rest-rounds')).toHaveValue('45');
		const rest = editor.getByTestId('session-movement').nth(1);
		await rest.getByTestId('session-movement-row').click();
		await expect(editor.getByLabel('Block name', { exact: true })).toHaveCount(0);
		await expect(rest.getByRole('radio', { name: 'Rest' })).toBeChecked();
		await expect(rest.getByLabel('Movement', { exact: true })).toHaveValue('');
		await expect(rest.getByLabel('Seconds', { exact: true })).toHaveValue('20');
	});

	test('a movement can be moved between blocks, copied and removed', async ({ page }) => {
		await page.goto('/sessions');
		await page.getByRole('button', { name: 'New session' }).click();
		const modal = page.locator('.modal', { hasText: 'New session' });
		await modal.getByLabel('Movement', { exact: true }).fill('Squat');
		await modal.getByRole('spinbutton', { name: 'Seconds' }).fill('30');
		await modal.getByRole('button', { name: 'Add movement' }).click();
		await modal.getByLabel('Movement', { exact: true }).fill('Plank');
		await modal.getByRole('button', { name: 'Add block' }).click();
		await modal.getByLabel('Block name', { exact: true }).fill('Main');

		const names = async () =>
			(await modal.getByTestId('session-movement-row').allInnerTexts()).map((x) => x.split('\n')[0]);
		const main = modal.getByTestId('session-block').nth(0);
		const row = (name: string) => modal.getByTestId('session-movement-row').filter({ hasText: name });

		await row('Plank').click();
		await modal.getByRole('button', { name: 'Move up' }).click();
		await expect.poll(names).toEqual(['Plank', 'Squat']);
		await modal.getByRole('button', { name: 'Move up' }).click();
		await expect(main.getByTestId('session-movement')).toHaveCount(1);
		await expect(main).toContainText('Plank');

		await row('Squat').click();
		await modal.getByRole('button', { name: 'Move up' }).click();
		await expect(modal.getByTestId('session-block')).toHaveCount(1);
		await expect.poll(names).toEqual(['Plank', 'Squat']);
		await modal.getByRole('button', { name: 'Duplicate' }).click();
		await expect.poll(names).toEqual(['Plank', 'Squat', 'Squat']);
		await modal.getByRole('button', { name: 'Remove movement' }).click();
		await expect.poll(names).toEqual(['Plank', 'Squat']);
	});


	test('a new plan waits between steps; turned off it saves off and the runner never waits', async ({
		page
	}) => {
		const title = `e2e-editor-wait ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		createdTitles.push(title);

		await page.goto('/sessions');
		await page.getByRole('button', { name: 'New session' }).click();
		const modal = page.locator('.modal', { hasText: 'New session' });
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByLabel('Title').fill(title);

		await modal.getByTestId('session-options').locator('summary').click();
		const wait = modal.getByRole('checkbox', { name: 'Wait for me between steps' });
		await expect(wait).toBeChecked();
		await wait.uncheck();
		await expect(wait).not.toBeChecked();
		await expect(modal.getByTestId('session-options-summary')).toContainText('Runs on by itself');

		const cards = modal.getByTestId('session-movement');
		await cards.nth(0).getByLabel('Movement', { exact: true }).fill('Reach');
		await cards.nth(0).getByLabel('Seconds').fill('2');
		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(1).getByLabel('Movement', { exact: true }).fill('Fold');
		await cards.nth(1).getByLabel('Seconds').fill('2');

		await modal.getByRole('button', { name: 'Save', exact: true }).click();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });

		const plan = await readRow(
			'session_plans by title',
			getAdminClient()
				.from('session_plans')
				.select('id, wait_between_steps')
				.eq('title', title)
				.single()
		);
		expect(plan.wait_between_steps).toBe(false);

		await page.reload();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-actions-trigger').click();
		await page.getByTestId('session-edit').click();
		const editor = page.locator('.modal');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		await editor.getByTestId('session-options').locator('summary').click();
		await expect(
			editor.getByRole('checkbox', { name: 'Wait for me between steps' })
		).not.toBeChecked();

		await page.goto(`/sessions/${plan.id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		const name = runner.getByTestId('session-step-name');
		const startStep = runner.getByTestId('session-start-step');
		const leadIn = runner.getByTestId('session-lead-in');

		await expect(name).toHaveText('Reach');
		await expect(leadIn).toHaveAttribute('data-phase', 'lead_in');
		await expect(startStep).toHaveCount(0);

		await expect(name).toHaveText('Fold', { timeout: 10_000 });
		await expect(startStep).toHaveCount(0);
		await expect(leadIn).toHaveAttribute('data-phase', 'lead_in');


		await runner.getByTestId('session-abandon').click();
		await page.getByTestId('session-abandon-dialog').getByRole('button', { name: 'Discard' }).click();
		await expect(runner).toBeHidden();
	});
});
