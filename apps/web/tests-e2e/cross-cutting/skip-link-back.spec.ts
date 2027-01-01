import { expect, test } from '../fixtures/test';

import { skipToMain } from '../fixtures/helpers';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * The skip link adds a history entry for the page it is on. A page's own back
 * control goes past it on the first press (`src/lib/util/step_back.ts`).
 */
test.describe('one press of a back link leaves the page after the skip link', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a run goes back to the list it was opened from', async ({ page }) => {
		const id = await insertRun({ user_id: USER_A.id, distance_m: 5_000, duration_s: 1_500 });
		try {
			await page.goto('/runs');
			await page.locator(`a[href="/runs/${id}"]`).first().click({ timeout: 15_000 });
			await page.waitForURL(`**/runs/${id}`);
			await expect(page.getByRole('heading', { level: 1 })).toBeVisible({ timeout: 15_000 });
			await skipToMain(page);
			await page.locator('a.panel-back').click();
			await expect(page).toHaveURL(/\/runs$/);
		} finally {
			await deleteRun(id);
		}
	});

	for (const skipped of [false, true]) {
		test(`a second press while the first is still leaving goes no further${skipped ? ', after the skip link' : ''}`, async ({
			page,
		}) => {
			const id = await insertRun({ user_id: USER_A.id, distance_m: 5_000, duration_s: 1_500 });
			try {
				await page.goto('/dashboard');
				await page.goto('/runs');
				const row = page.locator(`a[href="/runs/${id}"]`).first();
				await row.click({ timeout: 15_000 });
				await page.waitForURL(`**/runs/${id}`);
				await expect(page.getByRole('heading', { level: 1 })).toBeVisible({ timeout: 15_000 });
				if (skipped) await skipToMain(page);
				// The address has changed and the old page is still on screen.
				const pressed = await page.locator('a.panel-back').evaluate(
					(link: HTMLElement) =>
						new Promise<boolean>((done) => {
							const here = location.pathname;
							link.click();
							addEventListener('popstate', function again() {
								if (location.pathname === here) return;
								removeEventListener('popstate', again);
								done(link.isConnected);
								link.click();
							});
						}),
				);
				expect(pressed).toBe(true);
				await expect(row).toBeVisible({ timeout: 15_000 });
				await expect(page).toHaveURL(/\/runs$/);
			} finally {
				await deleteRun(id);
			}
		});
	}

	test('a run opened cold still goes to the runs list', async ({ page }) => {
		const id = await insertRun({ user_id: USER_A.id, distance_m: 5_000, duration_s: 1_500 });
		try {
			await page.goto(`/runs/${id}`);
			await expect(page.getByRole('heading', { level: 1 })).toBeVisible({ timeout: 15_000 });
			await skipToMain(page);
			await page.locator('a.panel-back').click();
			await expect(page).toHaveURL(/\/runs$/);
		} finally {
			await deleteRun(id);
		}
	});

	for (const unsaved of [false, true]) {
		test(`the route builder ${unsaved ? 'asks about unsaved points, once, then' : 'with nothing drawn'} leaves`, async ({
			page,
		}) => {
			await page.goto('/clubs/richmond-run-club?tab=routes');
			await page.getByRole('link', { name: 'New route' }).click({ timeout: 15_000 });
			await expect(page).toHaveURL(/\/routes\/new\?club=/, { timeout: 10_000 });
			const back = page.getByRole('link', { name: 'My routes' });
			const dialog = page.getByTestId('unsaved-changes-dialog');
			if (unsaved) {
				await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });
				const points = page.locator('.builder-stat-value').nth(2);
				await expect(async () => {
					await page.locator('.toolbar-group .btn', { hasText: 'Add point' }).click();
					await expect(points).not.toHaveText('0', { timeout: 1_000 });
				}).toPass({ timeout: 15_000 });
				await skipToMain(page);
				await back.click();
				await expect(dialog).toBeVisible();
				await dialog.getByRole('button', { name: 'Cancel' }).click();
				await expect(dialog).toHaveCount(0);
				await expect(page).toHaveURL(/\/routes\/new\?club=/);
				await expect(points).not.toHaveText('0');
				await back.click();
				await dialog.getByRole('button', { name: 'Discard' }).click();
			} else {
				await skipToMain(page);
				await back.click();
			}
			await expect(page).toHaveURL(/\/clubs\/richmond-run-club\?tab=routes$/);
			await expect(dialog).toHaveCount(0);
		});
	}
});
