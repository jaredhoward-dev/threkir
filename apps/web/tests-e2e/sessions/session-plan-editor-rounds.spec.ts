import type { Locator } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow, readRows } from '../fixtures/db-read';

/**
 * SessionPlanEditor — the "Wait for me between steps" switch (decisions
 * § 3037) is on for a new plan, saves off when turned off, and a runner over
 * that plan leads every timed step in without a Start.
 *
 * And a circuit block authored through the editor (issue
 * #1654). Rounds and both rests are set on the block, an unnamed rest is
 * added as a movement, and after a save and a reload the editor reopens with
 * every value and the rows hold them. An unnamed rest used to be dropped on
 * save, because the editor kept only named rows (`savableSessionItems`).
 */

// A getByLabel exact match reads the whole <label>'s text, and this one wraps
// its <select>, so the option names ("No block", "Circuit") are part of it and
// "Block" never matches. The combobox's accessible name is "Block" alone.
const blockSelect = (card: Locator) => card.getByRole('combobox', { name: 'Block', exact: true });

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

		const cards = modal.locator('.item-card');
		await cards.nth(0).getByLabel('Type').selectOption('reps');
		await cards.nth(0).getByLabel('Movement', { exact: true }).fill('Squat');
		await cards.nth(0).getByLabel('Reps', { exact: true }).fill('10');
		await blockSelect(cards.nth(0)).selectOption({ label: 'Circuit' });

		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(1).getByLabel('Type').selectOption('rest');
		await cards.nth(1).getByLabel('Seconds', { exact: true }).fill('20');
		await blockSelect(cards.nth(1)).selectOption({ label: 'Circuit' });

		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(2).getByLabel('Type').selectOption('reps');
		await cards.nth(2).getByLabel('Movement', { exact: true }).fill('Lunge');
		await cards.nth(2).getByLabel('Reps', { exact: true }).fill('8');
		await blockSelect(cards.nth(2)).selectOption({ label: 'Circuit' });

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
		await expect(steps.getByTestId('session-round-heading')).toHaveText([
			'Round 1 of 2',
			'Round 2 of 2'
		]);
		for (const round of [0, 1]) {
			const list = steps.locator('ol').nth(round);
			await expect(list.getByText('Squat', { exact: false })).toHaveCount(1);
			await expect(list.getByText('Rest · 20s', { exact: true })).toHaveCount(1);
		}

		// The header's edit action shares the editor's "Save" label.
		await page.getByRole('button', { name: 'Save', exact: true }).click();
		const editor = page.locator('.modal');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		await expect(editor.getByLabel('Block name', { exact: true })).toHaveValue('Circuit');
		await expect(editor.getByTestId('session-block-rounds')).toHaveValue('2');
		await expect(editor.getByTestId('session-block-rest')).toHaveValue('15');
		await expect(editor.getByTestId('session-block-rest-rounds')).toHaveValue('45');
		const reopened = editor.locator('.item-card');
		await expect(reopened).toHaveCount(3);
		await expect(reopened.nth(1).getByLabel('Type')).toHaveValue('rest');
		await expect(reopened.nth(1).getByLabel('Movement', { exact: true })).toHaveValue('');
		await expect(reopened.nth(1).getByLabel('Seconds', { exact: true })).toHaveValue('20');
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

		const wait = modal.getByRole('switch', { name: 'Wait for me between steps' });
		await expect(wait).toBeChecked();
		await wait.uncheck();
		await expect(wait).not.toBeChecked();

		const cards = modal.locator('.item-card');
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
		await page.getByRole('button', { name: 'Save', exact: true }).click();
		const editor = page.locator('.modal');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		await expect(
			editor.getByRole('switch', { name: 'Wait for me between steps' })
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
