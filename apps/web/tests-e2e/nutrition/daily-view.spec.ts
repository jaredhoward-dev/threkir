import { expect, test } from '../fixtures/test';

import { browserDate, browserDayAt, waterStorageKey } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRows } from '../fixtures/db-read';

/**
 * /nutrition daily view — meal-slot grouping, per-slot calorie headers, the
 * water-tracker decrement, and the per-meal-header deep link.
 *
 * Complements nutrition.spec.ts (manual log / over-budget / water increment)
 * by pinning the grouping + ordering wiring (groupByMealSlot) and the water
 * remove path, which the existing spec does not exercise.
 *
 * Seeds three slots in non-display order to prove the page re-orders them
 * breakfast → lunch → dinner → snack and sums each slot's header independently.
 * A unique stamp keeps rows isolated in the shared seed DB.
 */
test.describe('/nutrition — daily grouping + water decrement', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('meals group + order by slot, each header summing its own items', async ({ page }) => {
		const admin = getAdminClient();
		const stamp = Date.now();
		const at = (h: number) => browserDayAt(0, h);

		// USER_A is the seed user (runner@test.com), whose seed food_log carries
		// today-relative items in every slot — they'd sum into these slot headers
		// and break the exact-total assertions below. Clear the recent window
		// first so the headers reflect only the items this test controls.
		const since = new Date(Date.now() - 8 * 24 * 3600 * 1000).toISOString();
		await admin.from('food_log').delete().eq('user_id', USER_A.id).gte('started_at', since);

		// Insert out of display order (dinner, breakfast, lunch) with two
		// breakfast items so the header must SUM (not just show the last).
		const rows = [
			{ user_id: USER_A.id, started_at: at(19), item_name: `E2E D ${stamp}`, calories: 700, meal_slot: 'dinner' },
			{ user_id: USER_A.id, started_at: at(8), item_name: `E2E B1 ${stamp}`, calories: 200, meal_slot: 'breakfast' },
			{ user_id: USER_A.id, started_at: at(9), item_name: `E2E B2 ${stamp}`, calories: 150, meal_slot: 'breakfast' },
			{ user_id: USER_A.id, started_at: at(12), item_name: `E2E L ${stamp}`, calories: 500, meal_slot: 'lunch' },
		];
		const { data: created } = await admin.from('food_log').insert(rows).select('id');
		const ids = (created ?? []).map((r) => r.id);

		try {
			await page.goto('/nutrition');

			// All four seeded items render.
			await expect(page.getByText(`E2E B1 ${stamp}`)).toBeVisible({ timeout: 10_000 });
			await expect(page.getByText(`E2E B2 ${stamp}`)).toBeVisible();
			await expect(page.getByText(`E2E L ${stamp}`)).toBeVisible();
			await expect(page.getByText(`E2E D ${stamp}`)).toBeVisible();

			// Headers appear in display order regardless of insert order. Read the
			// rendered slot-header sequence and assert breakfast precedes lunch
			// precedes dinner.
			// Each slot header is an h3 under the day's own h2 (heading outline).
			const headers = await page.locator('.meal-head').getByRole('heading', { level: 3 }).allInnerTexts();
			const order = headers.map((h) => h.trim());
			const iB = order.indexOf('Breakfast');
			const iL = order.indexOf('Lunch');
			const iD = order.indexOf('Dinner');
			expect(iB).toBeGreaterThanOrEqual(0);
			expect(iB).toBeLessThan(iL);
			expect(iL).toBeLessThan(iD);

			// The Breakfast header sums its two items (200 + 150 = 350 kcal).
			const breakfastGroup = page
				.locator('.meal-group')
				.filter({ has: page.getByRole('heading', { level: 3, name: 'Breakfast' }) });
			await expect(breakfastGroup.locator('.meal-kcal')).toContainText('350 kcal');
		} finally {
			if (ids.length) await admin.from('food_log').delete().in('id', ids);
		}
	});

	test('the water tracker decrements and floors at zero', async ({ page }) => {
		const admin = getAdminClient();
		// Start from a clean day on the account (decisions § 3121).
		await admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', browserDate());
		await page.goto('/nutrition');

		const units = page.locator('.water-units');
		await expect(units).toContainText('0 × 250 ml', { timeout: 10_000 });

		// Add two units, then remove three — the counter must floor at 0, never go
		// negative.
		await page.getByTestId('add-water').click();
		await page.getByTestId('add-water').click();
		await expect(units).toContainText('2 × 250 ml');

		const removeBtn = page.getByRole('button', { name: /remove|−/i }).first();
		await removeBtn.click();
		await removeBtn.click();
		await removeBtn.click();
		await expect(units).toContainText('0 × 250 ml');

		await expect
			.poll(async () => (await admin.from('water_intake').select('ml').eq('user_id', USER_A.id).eq('day', browserDate()).maybeSingle()).data?.ml)
			.toBe(0);

		await admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', browserDate());
	});

	test('water added elsewhere shows on coming back to the tab, without a reload', async ({ page }) => {
		const admin = getAdminClient();
		const set = (ml: number) => admin.from('water_intake').upsert({ user_id: USER_A.id, day: browserDate(), ml, app_ml: 0 });
		await set(500);
		await page.goto('/nutrition');
		const units = page.locator('.water-units');
		await expect(units).toContainText('2 × 250 ml', { timeout: 10_000 });

		await set(1000);
		await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
		await expect(units).toContainText('4 × 250 ml', { timeout: 10_000 });

		await admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', browserDate());
	});

	test('a water count that cannot be read says so instead of showing 0, and Try again reads it', async ({ page }) => {
		const admin = getAdminClient();
		await admin.from('water_intake').upsert({ user_id: USER_A.id, day: browserDate(), ml: 500 });
		await page.route('**/rest/v1/water_intake*', (route) =>
			route.fulfill({ status: 400, contentType: 'application/json', body: '{"message":"e2e: refused"}' }),
		);
		await page.goto('/nutrition');

		const failed = page.getByTestId('water-load-failed');
		await expect(failed).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('add-water')).toHaveCount(0);
		await expect(page.locator('.water-amount')).toHaveCount(0);

		await page.unroute('**/rest/v1/water_intake*');
		await failed.getByRole('button').click();
		await expect(page.locator('.water-units')).toContainText('2 × 250 ml', { timeout: 10_000 });

		await admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', browserDate());
	});

	test('a water tap that cannot be sent is kept over a reload and saved later', async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const today = browserDate();
		const clear = () => admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', today);
		const savedMl = async () =>
			(await readRows('water_intake by day', admin.from('water_intake').select('ml').eq('user_id', USER_A.id).eq('day', today))).map(
				(r) => r.ml,
			);
		const queued = () => page.evaluate((key) => localStorage.getItem(key), `water_queue_${USER_A.id}`);
		const rpc = '**/rest/v1/rpc/adjust_water_intake*';
		await clear();
		await mockRoute(page, rpc, (route) => route.abort('failed'));
		await page.goto('/nutrition');

		const units = page.locator('.water-units');
		await expect(page.getByTestId('add-water')).toBeEnabled({ timeout: 10_000 });
		const failed = page.waitForEvent('requestfailed', (r) => r.url().includes('adjust_water_intake'));
		await page.getByTestId('add-water').click();
		await failed;
		await expect(units).toContainText('1 × 250 ml');

		await page.reload();
		await expect(page.locator('.water-amount')).toBeVisible({ timeout: 10_000 });
		await expect(units).toContainText('1 × 250 ml');
		expect(await savedMl()).toEqual([]);
		expect(await queued()).not.toBeNull();

		await page.unroute(rpc);
		await page.evaluate(() => window.dispatchEvent(new Event('online')));
		await expect.poll(savedMl).toEqual([250]);
		await expect.poll(queued).toBeNull();
		await expect(units).toContainText('1 × 250 ml');

		await clear();
	});

	test('a water tap whose reply is lost is sent again and counted once', async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const today = browserDate();
		const clear = () => admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', today);
		const savedMl = async () =>
			(await readRows('water_intake by day', admin.from('water_intake').select('ml').eq('user_id', USER_A.id).eq('day', today))).map(
				(r) => r.ml,
			);
		await clear();
		const ids: string[] = [];
		await mockRoute(page, '**/rest/v1/rpc/adjust_water_intake*', async (route, request) => {
			ids.push(request.postDataJSON().p_request_id);
			if (ids.length > 1) return route.continue();
			await route.fetch();
			return route.abort('failed');
		});
		await page.goto('/nutrition');

		const units = page.locator('.water-units');
		await expect(page.getByTestId('add-water')).toBeEnabled({ timeout: 10_000 });
		const lost = page.waitForEvent('requestfailed', (r) => r.url().includes('adjust_water_intake'));
		await page.getByTestId('add-water').click();
		await lost;
		expect(await savedMl()).toEqual([250]);

		await page.reload();
		await expect
			.poll(() => page.evaluate((key) => localStorage.getItem(key), `water_queue_${USER_A.id}`), { timeout: 10_000 })
			.toBeNull();
		await expect(units).toContainText('1 × 250 ml', { timeout: 10_000 });
		expect(ids).toHaveLength(2);
		expect(ids[1]).toBe(ids[0]);
		expect(await savedMl()).toEqual([250]);

		await clear();
	});

	test("this browser's own water count moves to the account and keeps the larger", async ({ page }) => {
		const admin = getAdminClient();
		await admin.from('water_intake').delete().eq('user_id', USER_A.id).eq('day', browserDate());
		await admin.from('water_intake').upsert({ user_id: USER_A.id, day: browserDate(-1), ml: 1000 });
		await page.goto('/nutrition');
		await page.evaluate(
			({ today, yesterday }) => {
				localStorage.setItem(today, '750');
				localStorage.setItem(yesterday, '500');
			},
			{ today: waterStorageKey(USER_A.id), yesterday: waterStorageKey(USER_A.id, -1) },
		);
		await page.reload();

		await expect(page.locator('.water-units')).toContainText('3 × 250 ml', { timeout: 10_000 });
		const rows = await readRows(
			'water_intake by user_id',
			admin.from('water_intake').select('day, ml').eq('user_id', USER_A.id).in('day', [browserDate(), browserDate(-1)]),
		);
		expect(Object.fromEntries(rows.map((r) => [r.day, r.ml]))).toEqual({ [browserDate()]: 750, [browserDate(-1)]: 1000 });
		expect(await page.evaluate((key) => localStorage.getItem(key), waterStorageKey(USER_A.id))).toBeNull();

		await admin.from('water_intake').delete().eq('user_id', USER_A.id).in('day', [browserDate(), browserDate(-1)]);
	});

	test('a manual entry with no slot picked defaults to Breakfast', async ({ page }) => {
		const admin = getAdminClient();
		const stamp = Date.now();
		const item = `E2E Default ${stamp}`;

		await page.goto('/nutrition');
		await page.getByTestId('log-food').click();
		const modal = page.getByRole('dialog');
		await expect(modal).toBeVisible();

		// Do NOT touch the meal-slot select — it defaults to breakfast.
		await modal.getByRole('button', { name: 'Enter manually' }).click();
		await modal.getByTestId('manual-name').fill(item);
		const manual = modal.getByTestId('manual-entry');
		await manual.locator('input[type="number"]').nth(0).fill('275');
		await manual.getByRole('button', { name: 'Add' }).click();

		await expect(modal).toBeHidden();
		const row = page.locator('.meal-list li', { hasText: item });
		await expect(row).toBeVisible({ timeout: 10_000 });

		const created = await readRows(
			'food_log by user_id+item_name',
			admin
				.from('food_log')
				.select('id, meal_slot')
				.eq('user_id', USER_A.id)
				.eq('item_name', item)
		);
		expect(created.length).toBe(1);
		expect(created![0].meal_slot).toBe('breakfast');

		await admin.from('food_log').delete().eq('id', created![0].id);
	});
});
