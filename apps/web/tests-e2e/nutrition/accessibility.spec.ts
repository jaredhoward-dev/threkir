import type { Page } from '@playwright/test';
import { expect, test as base } from '../fixtures/test';
import { seedFood, withEater } from '../fixtures/eater';
import { getAdminClient } from '../fixtures/local-supabase';
import { expectIconButtonsClearTheBar } from '../fixtures/tap-targets';
import type { SagaUser } from '../fixtures/saga-users';

const test = withEater(base);

/**
 * /nutrition by keyboard, by screen reader and at high zoom: where focus goes
 * when the control it was on leaves, what is announced, and what a 320 px
 * screen still shows.
 */
test.describe('/nutrition — accessibility', () => {
	const admin = getAdminClient();
	const stamp = Date.now();
	const oats = `E2E Oats ${stamp}`;
	const wrap = `E2E Wrap ${stamp}`;
	const longName = `Wholegrain porridge oats with cranberries and pumpkin seeds ${stamp}`;

	async function mockSearch(page: Page) {
		let answer: 'found' | 'none' | 'failed' = 'found';
		await page.route('**/world.openfoodfacts.org/**', (route) =>
			answer === 'failed'
				? route.abort()
				: route.fulfill({
						status: 200,
						contentType: 'application/json',
						body: JSON.stringify({
							products:
								answer === 'none'
									? []
									: [longName, oats].map((product_name, i) => ({
											code: `${stamp}${i}`,
											product_name,
											brands: 'E2E Foods',
											nutriments: { 'energy-kcal_100g': 380 },
										})),
						}),
					}),
		);
		return (next: typeof answer) => (answer = next);
	}

	async function saveMeals(user: SagaUser, names: string[]) {
		for (const [i, name] of names.entries()) {
			const { data, error } = await admin
				.from('meal_templates')
				.insert({
					user_id: user.id,
					name,
					item_count: 1,
					created_at: new Date(Date.now() - i * 60_000).toISOString(),
				})
				.select('id')
				.single();
			if (error) throw error;
			const items = await admin
				.from('meal_template_items')
				.insert({ template_id: data.id, position: 0, item_name: name, calories: 100 });
			if (items.error) throw items.error;
		}
	}

	async function saveRecipes(user: SagaUser, names: string[]) {
		for (const [i, name] of names.entries()) {
			const { data, error } = await admin
				.from('recipes')
				.insert({
					user_id: user.id,
					name,
					servings: 1,
					ingredient_count: 1,
					created_at: new Date(Date.now() - i * 60_000).toISOString(),
				})
				.select('id')
				.single();
			if (error) throw error;
			const items = await admin
				.from('recipe_ingredients')
				.insert({ recipe_id: data.id, position: 0, item_name: name, calories: 100 });
			if (items.error) throw items.error;
		}
	}

	test('a search result shows its whole name on a 320 px screen, with its calories under it', async ({
		page,
	}) => {
		await page.setViewportSize({ width: 320, height: 640 });
		await mockSearch(page);
		await page.goto('/nutrition');
		await page.getByTestId('log-food').click();
		await page.getByTestId('food-search').fill('oats');
		const result = page.getByTestId('food-results').locator('.result').first();
		const name = result.locator('.result-name');
		await expect(name).toHaveText(longName);
		expect(await name.evaluate((el) => el.scrollWidth <= el.clientWidth)).toBe(true);
		const nameBox = (await name.boundingBox())!;
		const kcalBox = (await result.locator('.result-kcal').boundingBox())!;
		expect(nameBox.width).toBeGreaterThan(120);
		expect(kcalBox.y).toBeGreaterThanOrEqual(nameBox.y + nameBox.height);
	});

	test('picking a result moves focus to the grams, and Back and Cancel return it to the result', async ({
		page,
	}) => {
		await mockSearch(page);
		await page.goto('/nutrition/log');
		await page.getByTestId('food-search').fill('oats');
		const result = page.getByTestId('food-results').getByRole('button', { name: oats }).last();
		for (const way of ['Back', 'Cancel']) {
			await result.press('Enter');
			await expect(page.getByTestId('portion-grams')).toBeFocused();
			await page.getByTestId('portion-dialog').getByRole('button', { name: way }).press('Enter');
			await expect(result).toBeFocused();
		}
	});

	test('a search says it found, found nothing or failed, without lengthening the page', async ({
		page,
	}) => {
		const answer = await mockSearch(page);
		await page.goto('/nutrition/log');
		const status = page.getByTestId('food-search-status');
		await expect(status).toHaveAttribute('role', 'status');
		await expect(status).toBeEmpty();
		expect(await status.evaluate((el) => (el as HTMLElement).offsetParent?.className)).toContain(
			'food-log-editor',
		);
		const search = page.getByTestId('food-search');
		await search.fill('oats');
		await expect(status).toHaveText('2 foods found');
		answer('none');
		await search.fill('oatsx');
		await expect(status).toHaveText('No matches. Try another term or enter it manually below.');
		answer('failed');
		await search.fill('oatsxy');
		await expect(status).toContainText('Search failed.');
		await search.fill('');
		await expect(status).toBeEmpty();
	});

	test("closing a dialog opened from a meal's menu puts focus back on the menu button", async ({
		page,
		eater,
	}) => {
		await seedFood(eater, [{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 540 }]);
		await page.goto('/nutrition');
		const menu = page.getByRole('button', { name: 'More for Lunch' });
		for (const [item, field] of [
			['Save as a meal', 'meal-name'],
			['Save as a recipe', 'recipe-name'],
		]) {
			await menu.press('Enter');
			await page.getByRole('menuitem', { name: item }).press('Enter');
			await expect(page.getByTestId(field)).toBeVisible();
			await page.keyboard.press('Escape');
			await expect(page.getByTestId(field)).toHaveCount(0);
			await expect(menu).toBeFocused();
		}
	});

	test('logging a saved meal or a recipe keeps focus on its button', async ({ page, eater }) => {
		await saveMeals(eater, [oats]);
		await saveRecipes(eater, [wrap]);
		await page.goto('/nutrition');
		for (const [id, logged] of [
			['log-template', oats],
			['log-recipe', wrap],
		]) {
			const button = page.getByTestId(id);
			await button.press('Enter');
			await expect(page.locator('.meal-list li', { hasText: logged })).toHaveCount(1);
			await expect(button).not.toHaveAttribute('aria-disabled', 'true');
			await expect(button).toBeFocused();
		}
	});

	test('Undo puts focus on the food it brings back', async ({ page, eater }) => {
		await seedFood(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
			{ item: wrap, slot: 'lunch', day: 0, hour: 0, kcal: 540 },
		]);
		await page.goto('/nutrition');
		await page.getByRole('button', { name: `Delete ${wrap}` }).press('Enter');
		await page.getByTestId('undo-bar').getByRole('button', { name: 'Undo' }).press('Enter');
		await expect(page.getByRole('button', { name: `Edit food: ${wrap}` })).toBeFocused();
	});

	test('deleting a saved meal or a recipe says so and moves focus to the next, then the heading', async ({
		page,
		eater,
	}) => {
		await saveMeals(eater, ['E2E First', 'E2E Second']);
		await saveRecipes(eater, ['E2E Third', 'E2E Fourth']);
		await page.goto('/nutrition');
		for (const [card, title] of [
			['meal-templates', 'Delete this saved meal?'],
			['recipes', 'Delete this recipe?'],
		]) {
			const buttons = page.getByTestId(card).getByRole('button', { name: /^Delete / });
			await expect(buttons).toHaveCount(2);
			for (const left of [1, 0]) {
				const name = (await buttons.first().getAttribute('aria-label'))!.replace('Delete ', '');
				await buttons.first().press('Enter');
				await page
					.getByRole('dialog', { name: title })
					.getByRole('button', { name: 'Delete', exact: true })
					.press('Enter');
				await expect(page.getByText(`${name} is deleted. You can restore it for 28 days.`).first()).toBeVisible();
				await expect(buttons).toHaveCount(left);
				await expect(left ? buttons.first() : page.locator('#day-heading')).toBeFocused();
			}
		}
	});

	for (const width of [1280, 375, 320]) {
		test(`every icon button clears the tap-target bar and the page fits at ${width} px`, async ({
			page,
			eater,
		}) => {
			await seedFood(eater, [
				{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 },
				{ item: longName, slot: 'dinner', day: 0, hour: 0, kcal: 1540 },
			]);
			await saveMeals(eater, [longName]);
			await saveRecipes(eater, [longName]);
			await page.setViewportSize({ width, height: 720 });
			await page.goto('/nutrition');
			const main = page.locator('#main-content');
			await expect(main.getByTestId('recipes')).toBeVisible({ timeout: 10_000 });
			// Two day steps, four adds, two menus, two foods, a meal, a recipe
			// and the two water buttons.
			await expectIconButtonsClearTheBar(main, { minCount: 14 });
			expect(
				await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth),
			).toBeLessThanOrEqual(0);
			// Text running out of its own column lands under the button beside it.
			const cut = await main.evaluate((el) => {
				const edge = el.getBoundingClientRect().right;
				return [
					...el.querySelectorAll<HTMLElement>(
						'.day-nav, .meal-head, .meal-head-link, .item-edit, .item-facts, .template-row, .template-main, .water-controls',
					),
				]
					.filter((box) => box.scrollWidth > box.clientWidth || box.getBoundingClientRect().right > edge)
					.map((box) => box.className);
			});
			expect(cut).toEqual([]);
		});
	}

	test('the 7-day chart is read as one line per day', async ({ page, eater }) => {
		await seedFood(eater, [
			{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 1800 },
			{ item: wrap, slot: 'lunch', day: -2, hour: 13, kcal: null },
		]);
		await page.goto('/nutrition');
		const days = page.getByTestId('trend-text').locator('li');
		await expect(days).toHaveCount(7);
		await expect(days.nth(6)).toHaveText(/^\w+: 1,800 kcal$/);
		await expect(days.nth(5)).toHaveText(/^\w+: nothing logged$/);
		await expect(days.nth(4)).toHaveText(/^\w+: 0 kcal$/);
		await page.getByTestId('trend-metric-protein').click();
		await expect(days.nth(6)).toHaveText(/^\w+: 12 g$/);
		for (const drawn of ['.trend-track', '.trend-days']) {
			await expect(page.locator(drawn)).toHaveAttribute('aria-hidden', 'true');
		}
	});

	test('the question about unsaved changes covers the whole of a small screen, not just the form that asked it', async ({
		page,
		eater,
	}) => {
		await seedFood(eater, [{ item: oats, slot: 'breakfast', day: 0, hour: 0, kcal: 300 }]);
		// 1280 x 1024 at 400% zoom.
		await page.setViewportSize({ width: 320, height: 256 });
		await page.goto('/nutrition');
		const edit = page.getByRole('button', { name: `Edit food: ${oats}` });
		await edit.press('Enter');
		await page.getByTestId('edit-food-name').fill('Changed');
		await page.keyboard.press('Escape');
		const ask = page.getByTestId('edit-food-discard');
		await expect(ask).toBeVisible();
		for (const name of ['Cancel', 'Discard']) {
			const shown = await ask.getByRole('button', { name }).evaluate((el) => {
				const r = el.getBoundingClientRect();
				return el.contains(document.elementFromPoint(r.left + r.width / 2, r.bottom - 2));
			});
			expect(shown, name).toBe(true);
		}

		// Its backdrop covers the page too, so a tap outside answers it.
		await page.mouse.click(4, 4);
		await expect(ask).toHaveCount(0);
		await expect(page.getByTestId('edit-food-name')).toBeFocused();
		await expect(page.getByTestId('edit-food-name')).toHaveValue('Changed');

		await page.keyboard.press('Escape');
		await ask.getByRole('button', { name: 'Discard' }).press('Enter');
		await expect(page.getByRole('dialog', { name: 'Edit food' })).toHaveCount(0);
		await expect(ask).toHaveCount(0);
		await expect(page.locator('.modal-backdrop')).toHaveCount(0);
		await expect(edit).toBeFocused();
	});

	for (const host of ['/nutrition', '/history']) {
		test(`the log panel on ${host} asks before dropping a half-typed food, however it is closed`, async ({
			page,
			eater,
		}) => {
			await seedFood(eater, [{ item: oats, slot: 'breakfast', day: -1, hour: 8, kcal: 300 }]);
			await page.goto(host);
			const panel = page.getByRole('dialog', { name: 'Log food' });
			const open = () => page.getByRole('button', { name: 'Log food' }).click();
			await open();
			await expect(panel.getByTestId('food-search')).toBeVisible();
			await page.keyboard.press('Escape');
			await expect(panel).toHaveCount(0);

			await open();
			await panel.getByRole('button', { name: 'Enter manually' }).click();
			await panel.getByTestId('manual-name').fill('Half typed');
			const ask = page.getByTestId('log-food-discard');
			for (const close of [
				() => page.keyboard.press('Escape'),
				() => panel.locator('.modal-close').click(),
				() => page.locator('.modal-backdrop').click({ position: { x: 5, y: 5 } }),
			]) {
				await close();
				await ask.getByRole('button', { name: 'Cancel' }).click();
				await expect(ask).toHaveCount(0);
				await expect(panel.getByTestId('manual-name')).toHaveValue('Half typed');
			}
			await page.keyboard.press('Escape');
			await ask.getByRole('button', { name: 'Discard' }).click();
			await expect(ask).toHaveCount(0);
			await expect(panel).toHaveCount(0);
		});
	}
});
