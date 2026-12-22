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

	async function seed(user: SagaUser, rows: { item: string; slot: string; day: number; hour: number; kcal: number | null }[]) {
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

	test('usual foods go onto the viewed day, keep their places and are ticked once added', async ({
		page,
		eater,
	}) => {
		const long = `E2E Greek yoghurt with honey, walnuts and a very long name ${stamp}`;
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -3, hour: 8, kcal: 300 },
			{ item: oats, slot: 'breakfast', day: -4, hour: 8, kcal: 280 },
			{ item: oats, slot: 'breakfast', day: -5, hour: 8, kcal: 280 },
			{ item: long, slot: 'breakfast', day: -3, hour: 9, kcal: null },
			{ item: long, slot: 'breakfast', day: -4, hour: 9, kcal: null },
			{ item: wrap, slot: 'breakfast', day: -5, hour: 8, kcal: 540 },
			{ item: wrap, slot: 'breakfast', day: 0, hour: 0, kcal: 540 },
		]);
		await page.goto(`/nutrition?date=${browserDate(-1)}`);
		const usual = page.getByTestId('usual-breakfast');
		await expect(usual.locator('.usual-name')).toHaveText([oats, long], { timeout: 10_000 });
		await expect(usual.locator('.usual-facts')).toHaveText(['300 kcal']);
		const clipped = await usual
			.locator('.usual-name')
			.nth(1)
			.evaluate((el) => el.scrollWidth > el.clientWidth);
		expect(clipped).toBe(false);

		// Both taps land while the first write and its reload are still out.
		await page.route('**/rest/v1/food_log**', async (route) => {
			await new Promise((resolve) => setTimeout(resolve, 400));
			await route.fallback();
		});
		await usual.getByRole('button', { name: `Add ${long} to Breakfast` }).click();
		await usual.getByRole('button', { name: `Add ${oats} to Breakfast` }).click();

		const added = usual.getByRole('button', { name: `${oats} added` });
		await expect(added).toHaveAttribute('aria-disabled', 'true');
		await expect(added.locator('.usual-facts')).toHaveText('300 kcal · Added');
		await expect(usual.getByRole('button', { name: `${long} added` })).toBeVisible();
		await expect(usual.locator('.usual-name')).toHaveText([oats, long]);
		await expect(added).toBeFocused();
		await added.click({ force: true });

		await expect(row(page, oats).locator('.item-kcal')).toHaveText('300');
		await expect(row(page, long).locator('.item-kcal')).toHaveCount(0);
		await page.waitForLoadState('networkidle');
		const rows = await readRows(
			'food_log yesterday',
			admin
				.from('food_log')
				.select('item_name')
				.eq('user_id', eater.id)
				.gte('started_at', browserDayStart(-1))
				.lt('started_at', browserDayStart()),
		);
		expect(rows.map((r) => r.item_name).sort()).toEqual([long, oats].sort());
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
		await modal.getByTestId('edit-food-amount').fill('250');
		await expect(modal.getByTestId('edit-food-amount-error')).toHaveText('Enter a value between 0.01 and 100.');
		await expect(modal.getByTestId('edit-food-save')).toBeDisabled();
		await modal.getByTestId('edit-food-amount').fill('1.5');
		await expect(modal.getByTestId('edit-food-amount-error')).toBeEmpty();
		await expect(modal.getByTestId('edit-food-calories')).toHaveValue('450');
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

	test('a figure can be corrected or emptied, and an unknown one is left out rather than shown as 0', async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 0 },
		]);
		await page.goto('/nutrition');
		await page.getByRole('button', { name: `Edit food: ${oats}` }).click();
		await page.getByTestId('edit-food-calories').fill('');
		await page.getByTestId('edit-food-protein_g').fill('20');
		await page.getByTestId('edit-food-save').click();
		await expect(page.getByTestId('food-entry-editor')).toHaveCount(0);

		await expect(row(page, oats).locator('.macro-p')).toHaveText('20g P');
		await expect(row(page, oats).locator('.item-kcal')).toHaveCount(0);
		await expect(page.getByTestId('meal-breakfast').locator('.meal-kcal')).not.toContainText('kcal');
		await expect(row(page, wrap).locator('.item-kcal')).toHaveText('0');
		await expect(page.getByTestId('meal-lunch').locator('.meal-kcal')).toContainText('0 kcal');
		const [saved] = await logged(eater, oats);
		expect(saved.calories).toBeNull();
		expect(Number(saved.protein_g)).toBe(20);
		expect(Number(saved.sodium_mg)).toBe(90);
	});

	test('the edit form asks before dropping a change, however it is closed', async ({ page, eater }) => {
		await seed(eater, [{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 }]);
		await page.goto('/nutrition');
		const form = page.getByTestId('food-entry-editor');
		const ask = page.getByTestId('edit-food-discard');
		await page.getByRole('button', { name: `Edit food: ${oats}` }).click();
		await page.getByTestId('edit-food-name').fill('Changed');

		await page.keyboard.press('Escape');
		await expect(ask).toBeVisible();
		await page.keyboard.press('Escape');
		await expect(ask).toHaveCount(0);
		await expect(page.getByTestId('edit-food-name')).toHaveValue('Changed');

		await page.locator('.modal-backdrop').click({ position: { x: 5, y: 5 } });
		await ask.getByRole('button', { name: 'Cancel' }).click();
		await form.getByRole('button', { name: 'Cancel' }).click();
		await ask.getByRole('button', { name: 'Discard' }).click();
		await expect(form).toHaveCount(0);
		await expect(row(page, oats)).toBeVisible();

		await page.getByRole('button', { name: `Edit food: ${oats}` }).click();
		await page.keyboard.press('Escape');
		await expect(form).toHaveCount(0);
	});

	test('a save in flight holds the form open, and one that fails or matches nothing says so', async ({
		page,
		eater,
	}) => {
		await seed(eater, [{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 }]);
		await page.goto('/nutrition');
		await page.getByRole('button', { name: `Edit food: ${oats}` }).click();
		await page.getByTestId('edit-food-name').fill('Changed');
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		await page.route('**/rest/v1/food_log**', async (route) => {
			if (route.request().method() !== 'PATCH') return route.fallback();
			await held;
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated failure' }),
			});
		});
		await page.getByTestId('edit-food-save').click();
		await page.keyboard.press('Escape');
		await expect(page.getByText('Still saving. You can leave when it finishes.')).toBeVisible();
		await expect(page.getByTestId('food-entry-editor')).toBeVisible();
		release();
		const failed = page.getByText("Couldn't save the change. Try again.");
		await expect(failed.first()).toBeVisible();
		await expect(page.getByTestId('edit-food-name')).toHaveValue('Changed');
		await page.unrouteAll({ behavior: 'wait' });
		await expect(failed).toHaveCount(0, { timeout: 15_000 });

		const { error } = await admin.from('food_log').delete().eq('user_id', eater.id);
		if (error) throw error;
		await page.getByTestId('edit-food-save').click();
		await expect(failed.first()).toBeVisible();
		await expect(page.getByTestId('food-entry-editor')).toBeVisible();
	});

	test('deleting a food moves focus to its neighbour, then to the add button', async ({ page, eater }) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
			{ item: wrap, slot: 'breakfast', day: 0, hour: 0, kcal: 540 },
		]);
		await page.goto('/nutrition');
		await row(page, oats).getByRole('button', { name: `Delete ${oats}` }).press('Enter');
		await expect(page.getByRole('button', { name: `Edit food: ${wrap}` })).toBeFocused();
		await row(page, wrap).getByRole('button', { name: `Delete ${wrap}` }).press('Enter');
		await expect(page.getByTestId('add-to-breakfast')).toBeFocused();
	});

	test('Done asks before dropping a half-typed food', async ({ page, eater }) => {
		await seed(eater, [{ item: oats, slot: 'breakfast', day: -1, hour: 8, kcal: 300 }]);
		await page.goto('/nutrition');
		await page.getByTestId('add-to-breakfast').click();
		await page.getByRole('button', { name: `Add ${oats} to Breakfast` }).click();
		await page.getByRole('button', { name: 'Enter manually' }).click();
		await page.getByTestId('manual-name').fill('Half typed');
		await page.getByTestId('add-done').click();
		const ask = page.getByTestId('log-food-discard');
		await expect(ask).toBeVisible();
		await page.keyboard.press('Escape');
		await expect(ask).toHaveCount(0);
		await expect(page.getByTestId('manual-name')).toHaveValue('Half typed');
		await page.getByTestId('add-done').click();
		await ask.getByRole('button', { name: 'Discard' }).click();
		await expect(page.getByTestId('manual-name')).toHaveCount(0);
	});

	test('recent foods tapped in quick succession all land on the past day being viewed', async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -3, hour: 8, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: -4, hour: 13, kcal: 540 },
		]);
		await page.goto(`/nutrition?date=${browserDate(-2)}`);
		await page.getByTestId('add-to-dinner').click();
		await expect(page.getByTestId('recent-foods')).toBeVisible();
		await page.route('**/rest/v1/food_log**', async (route) => {
			await new Promise((resolve) => setTimeout(resolve, 400));
			await route.fallback();
		});
		await page.getByRole('button', { name: `Add ${wrap} to Dinner` }).click();
		await page.getByRole('button', { name: `Add ${oats} to Dinner` }).click();
		await expect(page.getByTestId('added-count')).toHaveText('2 foods added');
		const rows = await readRows(
			'food_log two days ago',
			admin
				.from('food_log')
				.select('item_name, meal_slot')
				.eq('user_id', eater.id)
				.gte('started_at', browserDayStart(-2))
				.lt('started_at', browserDayStart(-1)),
		);
		expect(rows.map((r) => r.item_name).sort()).toEqual([oats, wrap].sort());
		expect(rows.every((r) => r.meal_slot === 'dinner')).toBe(true);
	});

	test('a refused or failed add says so, and a failed history read only drops the shortcuts', async ({
		page,
		eater,
	}) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -1, hour: 8, kcal: 300 },
			{ item: oats, slot: 'breakfast', day: -2, hour: 8, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 540 },
		]);
		let answer = { status: 500, body: { code: 'XX000', message: 'simulated failure' } };
		await page.route('**/rest/v1/food_log**', async (route) => {
			if (route.request().method() !== 'POST') return route.fallback();
			await route.fulfill({
				status: answer.status,
				contentType: 'application/json',
				body: JSON.stringify(answer.body),
			});
		});
		await page.goto('/nutrition');
		const add = page.getByRole('button', { name: `Add ${oats} to Breakfast` });
		await add.click();
		await expect(page.getByText(/^Couldn't log that/).first()).toBeVisible();
		await expect(add).toBeVisible();

		answer = {
			status: 403,
			body: {
				code: '42501',
				message: 'new row violates row-level security policy for table "food_log"',
			},
		};
		await add.click();
		await expect(page.getByTestId('food-consent-notice')).toBeVisible();

		await page.route('**/rest/v1/food_log*limit=1000*', (route) =>
			route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated failure' }),
			}),
		);
		const historyRead = page.waitForResponse(/food_log.*limit=1000/);
		await page.goto('/nutrition');
		await historyRead;
		await expect(row(page, wrap)).toBeVisible();
		await expect(page.getByTestId('nutrition-load-error')).toHaveCount(0);
		await expect(page.getByTestId('usual-breakfast')).toHaveCount(0);
		await page.getByTestId('add-to-breakfast').click();
		await expect(page.getByTestId('food-search')).toBeVisible();
		await expect(page.getByTestId('recent-foods')).toHaveCount(0);
	});

	test('Back closes a save dialog instead of saving another day under its name', async ({ page, eater }) => {
		await seed(eater, [
			{ item: oats, slot: 'breakfast', day: -1, hour: 8, kcal: 300 },
			{ item: wrap, slot: 'breakfast', day: 0, hour: 0, kcal: 540 },
		]);
		await page.goto('/nutrition');
		await expect(row(page, wrap)).toBeVisible();
		await page.getByTestId('diary-prev-day').click();
		await expect(row(page, oats)).toBeVisible();
		await page.getByRole('button', { name: 'More for Breakfast' }).click();
		await page.getByRole('menuitem', { name: 'Save as meal' }).click();
		await expect(page.getByTestId('meal-name')).toBeVisible();
		await page.goBack();
		await expect(row(page, wrap)).toBeVisible();
		await expect(page.getByTestId('meal-name')).toHaveCount(0);
	});

	test('the add and day-step buttons keep their own size and colour', async ({ page }) => {
		await page.goto('/nutrition');
		for (const id of ['add-to-lunch', 'diary-prev-day']) {
			await expect(page.getByTestId(id)).toHaveCSS('width', '40px');
		}
		const add = page.getByTestId('add-to-lunch');
		const primary = await page
			.getByTestId('log-food')
			.evaluate((el) => getComputedStyle(el).backgroundColor);
		await expect(add).toHaveCSS('color', primary);
		await add.hover();
		await expect(add).toHaveCSS('color', primary);
	});
});
