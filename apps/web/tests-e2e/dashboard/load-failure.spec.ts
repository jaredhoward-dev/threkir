import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * /dashboard — a failed run read must not render a brand-new account.
 *
 * Every card on the dashboard derives from `fetchRunsForDashboard`, which
 * degraded to `[]` on error. During a Supabase blip the app's primary landing
 * surface therefore painted a complete and entirely convincing empty account —
 * zero runs, no PRs, no streak, an empty week — with no error and no retry.
 * A runner has no way to tell that from having actually lost their history.
 */
test.describe('/dashboard — a failed read is not an empty account', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('shows a load error with retry instead of a zeroed dashboard', async ({ page }) => {
		// Scope the failure to the dashboard's own windowed run read: it is the
		// only GET on /runs that carries the started_at window filter.
		await page.route('**/rest/v1/runs?*started_at=gte*', async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated dashboard run read failure' }),
			});
		});

		// Today and Progress run the same load, so both must say so.
		for (const path of ['/dashboard', '/dashboard/progress']) {
			await page.goto(path);

			const banner = page.getByTestId('dash-load-error');
			await expect(banner).toBeVisible({ timeout: 15_000 });
			await expect(banner).toHaveAttribute('role', 'alert');
			await expect(page.getByTestId('dash-load-retry')).toBeVisible();

			// None of the zeroed cards may render alongside the failure — that
			// is the misleading state the banner replaces.
			await expect(page.getByTestId('today-progress-summary')).toHaveCount(0);
			await expect(page.locator('.stat-card')).toHaveCount(0);
		}
	});

	test('a healthy load renders the real dashboard, not the error', async ({ page }) => {
		await page.goto('/dashboard');
		await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('dash-load-error')).toHaveCount(0);

		await page.goto('/dashboard/progress');
		await expect(page.locator('.stat-card').first()).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('dash-load-error')).toHaveCount(0);
	});

	test('a failed gym read is said on both pages, beside the runs that did load', async ({ page }) => {
		await page.route('**/rest/v1/gym_sets?*', async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			await route.fulfill({ status: 500, body: 'boom' });
		});
		// Gym counts as in use, whatever this account has logged.
		await page.route('**/rest/v1/gym_workouts?select=id&*', (route) => route.fulfill({ json: [{ id: 'x' }] }));

		await page.goto('/dashboard');
		await expect(page.getByTestId('dash-gym-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('today-progress-summary')).toBeVisible();
		await page.goto('/dashboard/progress');
		await expect(page.getByTestId('dash-gym-load-error')).toBeVisible({ timeout: 15_000 });

		await page.unroute('**/rest/v1/gym_sets?*');
		await page.getByTestId('dash-gym-load-error-retry').click();
		await expect(page.getByTestId('dash-gym-load-error')).toHaveCount(0);
	});

	test('with Gym switched off, a failed gym read is still said while it lowers the load curve', async ({ page }) => {
		await page.route('**/rest/v1/gym_sets?*', async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			await route.fulfill({ status: 500, body: 'boom' });
		});
		let excluded = false;
		await page.route('**/rest/v1/user_settings?*', async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			const response = await route.fetch();
			const body = await response.json();
			const off = (row: { prefs?: object }) => ({
				...row,
				prefs: { ...row.prefs, show_gym: false, exclude_gym_from_readiness: excluded },
			});
			await route.fulfill({ response, json: Array.isArray(body) ? [off(body[0] ?? {})] : off(body) });
		});

		for (const path of ['/dashboard', '/dashboard/progress']) {
			await page.goto(path);
			await expect(page.getByTestId('dash-gym-load-error')).toBeVisible({ timeout: 15_000 });
		}

		excluded = true;
		await page.goto('/dashboard/progress');
		await expect(page.locator('.stat-card').first()).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('dash-gym-load-error')).toHaveCount(0);
	});

	test('a failed food read is said in the place of the card, and Retry clears it', async ({ page }) => {
		// `select=*` is the day's read; the one-row presence read asks for `id`.
		await page.route('**/rest/v1/food_log?select=*&*', async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			await route.fulfill({ status: 500, body: 'boom' });
		});
		await page.route('**/rest/v1/food_log?select=id&*', (route) => route.fulfill({ json: [{ id: 'x' }] }));

		await page.goto('/dashboard');
		await expect(page.getByTestId('dash-food-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('today-progress-summary')).toBeVisible();

		await page.unroute('**/rest/v1/food_log?select=*&*');
		await page.getByTestId('dash-food-load-error-retry').click();
		await expect(page.getByTestId('dash-food-load-error')).toHaveCount(0);
	});
});
