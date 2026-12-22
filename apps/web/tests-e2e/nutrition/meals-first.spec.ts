import type { Page } from '@playwright/test';
import { expect, test as base } from '../fixtures/test';
import { browserDate, browserDayAt, browserDayStart } from '../fixtures/dates';
import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * /nutrition, food first: four meals always shown, each with its own add
 * button, one-tap usual and recent foods, editing a logged food, and saving
 * one meal rather than the day.
 *
 * The shortcuts are built from 28 days of history, so each test logs as its
 * own user: a shared user's food would show up among them.
 */
const test = base.extend<{ eater: SagaUser }>({
	eater: async ({}, use) => {
		const [user] = await createSagaUsers(1, { displayNames: ['Meals First'], healthConsent: true });
		try {
			await use(user);
		} finally {
			await deleteSagaUsers([user]);
		}
	},
	storageState: async ({ eater }, use) => {
		await use(eater.storageStatePath);
	},
});

test.describe('/nutrition — meals first', () => {
	const admin = getAdminClient();
	const stamp = Date.now();
	const oats = `E2E Oats ${stamp}`;
	const wrap = `E2E Wrap ${stamp}`;

	async function seed(user: SagaUser, rows: { item: string; slot: string; day: number; hour: number; kcal: number }[]) {
		const { error } = await admin.from('food_log').insert(
			rows.map((r) => ({
				user_id: user.id,
				item_name: r.item,
				meal_slot: r.slot,
				started_at: browserDayAt(r.day, r.hour),
				calories: r.kcal,
				protein_g: 12,
				sodium_mg: 90,
			})),
		);
		if (error) throw error;
	}

	const logged = (user: SagaUser, item: string) =>
		readRows(
			'food_log by user_id+item_name',
			admin
				.from('food_log')
				.select('id, meal_slot, calories, protein_g, sodium_mg, started_at')
				.eq('user_id', user.id)
				.eq('item_name', item)
				.gte('started_at', browserDayStart()),
		);

	const row = (page: Page, item: string) => page.locator('.meal-list li', { hasText: item });

	test('an empty day shows all four meals, above water and the trend', async ({ page, eater }) => {
		await seed(eater, [{ item: oats, slot: 'breakfast', day: -1, hour: 8, kcal: 300 }]);
		await page.goto('/nutrition');
		await expect(page.locator('.meal-head').getByRole('heading', { level: 3 })).toHaveText(
			['Breakfast', 'Lunch', 'Dinner', 'Snack'],
			{ timeout: 10_000 },
		);
		await expect(page.getByTestId('macro-rings-empty')).toBeVisible();
		const top = async (selector: string) => (await page.locator(selector).boundingBox())!.y;
		const meals = await top('.meals-card');
		expect(meals).toBeLessThan(await top('.water-card'));
		expect(meals).toBeLessThan(await top('.trend-card'));
	});

	test("a meal's add button opens the panel on it, and recent foods add with the panel open", async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -2, hour: 8, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: -1, hour: 13, kcal: 540 },
		]);
		await page.goto('/nutrition');
		await page.getByRole('button', { name: 'Add food to Dinner' }).click();
		const modal = page.getByRole('dialog', { name: 'Log food' });
		await expect(modal.getByTestId('meal-slot')).toHaveValue('dinner');

		await modal.getByRole('button', { name: `Add ${wrap} to Dinner` }).click();
		await expect(modal.getByTestId('added-count')).toHaveText('1 food added');
		await modal.getByRole('button', { name: `Add ${oats} to Dinner` }).click();
		await expect(modal.getByTestId('added-count')).toHaveText('2 foods added');

		await modal.getByTestId('food-search').fill('e');
		await expect(modal.getByTestId('recent-foods')).toHaveCount(0);
		await modal.getByTestId('food-search').fill('');
		await expect(modal.getByTestId('recent-foods')).toBeVisible();

		await modal.getByTestId('add-done').click();
		await expect(modal).toBeHidden();
		await expect(page.getByTestId('meal-dinner').locator('.meal-list li')).toHaveCount(2);
		const [saved] = await logged(eater, wrap);
		expect(saved.meal_slot).toBe('dinner');
		expect(Number(saved.calories)).toBe(540);
	});

	test('a usual food goes onto the viewed day in one tap and keeps focus in its meal', async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -3, hour: 8, kcal: 300 },
			{ item: oats, slot: 'breakfast', day: -4, hour: 8, kcal: 280 },
			{ item: wrap, slot: 'breakfast', day: -5, hour: 8, kcal: 540 },
		]);
		await page.goto(`/nutrition?date=${browserDate(-1)}`);
		const usual = page.getByTestId('usual-breakfast');
		await expect(usual.getByRole('button')).toHaveCount(1, { timeout: 10_000 });
		await usual.getByRole('button', { name: `Add ${oats} to Breakfast` }).click();

		await expect(row(page, oats).locator('.item-kcal')).toHaveText('300');
		await expect(usual).toHaveCount(0);
		await expect(page.getByTestId('add-to-breakfast')).toBeFocused();
		const added = await readRows(
			'food_log yesterday',
			admin
				.from('food_log')
				.select('id')
				.eq('user_id', eater.id)
				.eq('item_name', oats)
				.gte('started_at', browserDayStart(-1))
				.lt('started_at', browserDayStart()),
		);
		expect(added).toHaveLength(1);
	});

	test('a logged food changes amount, meal and name, and Undo still restores a deleted one', async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 540 },
		]);
		await page.goto('/nutrition');
		await page.getByRole('button', { name: `Edit food: ${oats}` }).click();
		const modal = page.getByRole('dialog', { name: 'Edit food' });
		await modal.getByTestId('edit-food-amount').fill('');
		await expect(modal.getByTestId('edit-food-save')).toBeDisabled();
		await modal.getByTestId('edit-food-amount').fill('1.5');
		await expect(modal.getByTestId('edit-food-preview')).toContainText('450 kcal');
		await modal.getByTestId('edit-food-slot').selectOption('snack');
		await modal.getByTestId('edit-food-name').fill(`${oats} big`);
		await modal.getByTestId('edit-food-save').click();
		await expect(modal).toBeHidden();

		const edited = page.getByTestId('meal-snack').locator('.meal-list li', { hasText: `${oats} big` });
		await expect(edited.locator('.item-kcal')).toHaveText('450');
		const [saved] = await logged(eater, `${oats} big`);
		expect(saved.meal_slot).toBe('snack');
		expect(Number(saved.protein_g)).toBe(18);
		expect(Number(saved.sodium_mg)).toBe(135);

		await row(page, wrap).getByRole('button', { name: `Delete ${wrap}` }).click();
		await expect(row(page, wrap)).toHaveCount(0);
		await page.getByTestId('undo-bar').getByRole('button', { name: 'Undo' }).click();
		await expect(row(page, wrap)).toBeVisible();
		await expect(edited).toBeVisible();
	});

	test('saving a meal takes that meal only', async ({ page, eater }) => {
		const name = `E2E Lunch ${stamp}`;
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 540 },
		]);
		try {
			await page.goto('/nutrition');
			await page.getByRole('button', { name: 'More for Lunch' }).click();
			await page.getByRole('menuitem', { name: 'Save as meal' }).click();
			const modal = page.getByRole('dialog', { name: 'Save as a meal template' });
			await modal.getByTestId('meal-name').fill(name);
			await modal.getByTestId('confirm-save-meal').click();
			await expect(modal).toBeHidden({ timeout: 10_000 });
			const [saved] = await readRows(
				'meal_templates by name',
				admin
					.from('meal_templates')
					.select('meal_slot, item_count, meal_template_items(item_name)')
					.eq('user_id', eater.id)
					.eq('name', name),
			);
			expect(saved.item_count).toBe(1);
			expect(saved.meal_slot).toBe('lunch');
			expect(saved.meal_template_items).toEqual([{ item_name: wrap }]);
		} finally {
			await admin.from('meal_templates').delete().eq('user_id', eater.id).eq('name', name);
		}
	});
});
