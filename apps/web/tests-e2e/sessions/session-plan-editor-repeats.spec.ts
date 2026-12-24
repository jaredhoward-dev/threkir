import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow, readRows } from '../fixtures/db-read';

/**
 * SessionPlanEditor: a movement's repeats, the rest between them and its
 * order of sides (issue #1690, decisions § 3244) are entered in the form,
 * saved, read in words on the plan page, and found unchanged when the editor
 * opens again. The two movements are the curl-up and the bird dog of the
 * issue's table.
 */

test.describe('/sessions - editor repeats round-trip', () => {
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

	test('repeats, rest and side order survive save, the plan page and a reopen', async ({ page }) => {
		const title = `e2e-editor-repeats ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		createdTitles.push(title);

		await page.goto('/sessions');
		await page.getByRole('button', { name: 'New session' }).click();
		const modal = page.locator('.modal', { hasText: 'New session' });
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByLabel('Title').fill(title);

		// A new plan opens on its first movement.
		const cards = modal.getByTestId('session-movement');
		await cards.nth(0).getByLabel('Movement', { exact: true }).fill('Curl-up');
		await cards.nth(0).getByLabel('Seconds', { exact: true }).fill('10');
		// Done once, a movement has no rest to set and no order of sides.
		await expect(cards.nth(0).getByTestId('session-item-rest')).toHaveCount(0);
		await cards.nth(0).getByTestId('session-item-repeats').fill('3');
		await cards.nth(0).getByTestId('session-item-rest').fill('10');
		await expect(cards.nth(0).getByTestId('session-item-side-order')).toHaveCount(0);

		await modal.getByRole('button', { name: 'Add movement' }).click();
		await cards.nth(1).getByLabel('Movement', { exact: true }).fill('Bird dog');
		await cards.nth(1).getByLabel('Seconds', { exact: true }).fill('10');
		await cards.nth(1).getByRole('checkbox', { name: 'Per side (left & right)' }).check();
		await cards.nth(1).getByTestId('session-item-repeats').fill('3');
		await expect(
			cards.nth(1).getByRole('radio', { name: 'Left then right each time' })
		).toBeChecked();

		// Three 10 s holds with two 10 s rests, then six 10 s holds with five
		// 3 s switches: 50 s + 75 s, which rounds to 2 min.
		await expect(modal.getByText('About 2 min')).toBeVisible();

		await modal.getByRole('button', { name: 'Save', exact: true }).click();
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });

		const admin = getAdminClient();
		const plan = await readRow(
			'session_plans by title',
			admin.from('session_plans').select('id').eq('title', title).single()
		);
		const items = await readRows(
			'session_plan_items by plan_id',
			admin
				.from('session_plan_items')
				.select('movement_name, duration_s, per_side, repeats, rest_s, side_order')
				.eq('plan_id', plan.id)
				.order('position')
		);
		expect(items).toEqual([
			{
				movement_name: 'Curl-up',
				duration_s: 10,
				per_side: false,
				repeats: 3,
				rest_s: 10,
				side_order: 'alternate'
			},
			{
				movement_name: 'Bird dog',
				duration_s: 10,
				per_side: true,
				repeats: 3,
				rest_s: null,
				side_order: 'alternate'
			}
		]);

		const rows = page.getByTestId('session-steps').locator('li');
		await expect(rows).toHaveCount(2);
		await expect(rows.nth(0).getByTestId('session-item-repeats')).toHaveText('3 times, 10 s rest');
		const line = (await rows.nth(0).getByTestId('session-item-repeats').boundingBox())!;
		const amount = (await rows.nth(0).locator('.amount').boundingBox())!;
		expect(line.y, 'the repeats have the row to themselves, under the amount').toBeGreaterThanOrEqual(amount.y + amount.height - 1);
		await expect(rows.nth(1).getByTestId('session-item-repeats')).toHaveText(
			'3 times · left then right each time'
		);

		await page.getByTestId('session-actions-trigger').click();
		await page.getByTestId('session-edit').click();
		const editor = page.locator('.modal');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		const saved = editor.getByTestId('session-movement');
		await expect(saved.nth(0).getByTestId('session-movement-row')).toContainText('3 times');
		await saved.nth(0).getByTestId('session-movement-row').click();
		await expect(saved.nth(0).getByTestId('session-item-repeats')).toHaveValue('3');
		await expect(saved.nth(0).getByTestId('session-item-rest')).toHaveValue('10');

		await saved.nth(1).getByTestId('session-movement-row').click();
		await expect(saved.nth(1).getByTestId('session-item-repeats')).toHaveValue('3');
		await expect(saved.nth(1).getByTestId('session-item-rest')).toHaveValue('');
		await saved.nth(1).getByRole('radio', { name: 'All left, then all right' }).check();
		await editor.getByRole('button', { name: 'Save', exact: true }).click();

		await expect(rows.nth(1).getByTestId('session-item-repeats')).toHaveText(
			'3 times · all left, then all right'
		);
		const after = await readRow(
			'session_plan_items bird dog',
			admin
				.from('session_plan_items')
				.select('repeats, rest_s, side_order')
				.eq('plan_id', plan.id)
				.eq('movement_name', 'Bird dog')
				.single()
		);
		expect(after).toEqual({ repeats: 3, rest_s: null, side_order: 'halfway' });
	});
});
