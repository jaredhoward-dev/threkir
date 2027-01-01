import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { deleteRun, insertRun, setUserSetting } from '../fixtures/simulate';

/**
 * A run's age grade needs the owner's sex and date of birth. When either read
 * fails the page says so and offers Retry; a runner who never gave them, and
 * anyone who is not the owner, sees nothing (decisions § 3672).
 */
test.describe('/runs/[id] age grade, when its inputs could not be read', () => {
	test.describe.configure({ mode: 'serial' });
	test.use({ storageState: { cookies: [], origins: [] } });

	let users: SagaUser[] = [];
	const [GRADED, UNSET, VISITOR] = [0, 1, 2];
	const runIds: string[] = [];

	test.beforeAll(async () => {
		users = await createSagaUsers(3, {
			displayNames: ['Graded', 'Unset', 'Visitor'],
			healthConsent: true
		});
		const { error } = await getAdminClient()
			.from('user_profiles')
			.update({ gender: 'female' })
			.eq('id', users[GRADED].id);
		if (error) throw error;
		await setUserSetting(users[GRADED].id, 'date_of_birth', '1986-03-04');
		for (const owner of [GRADED, UNSET]) {
			runIds.push(
				await insertRun({
					user_id: users[owner].id,
					distance_m: 5_000,
					duration_s: 1_500,
					is_public: owner === GRADED
				})
			);
		}
	});

	test.afterAll(async () => {
		for (const id of runIds) await deleteRun(id).catch(() => {});
		await deleteSagaUsers(users);
	});

	type Mock = (
		target: Page,
		url: string,
		handler: (route: import('@playwright/test').Route) => unknown
	) => Promise<unknown>;

	async function openRun(
		page: Page,
		mockRoute: Mock,
		run: number,
		failing: string
	): Promise<() => void> {
		// The page remembers settings it has read, so theirs fail from the start.
		let fail = failing.includes('user_settings');
		await mockRoute(page, failing, (route) =>
			fail && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback()
		);
		// Signed in first and then followed as an in-app link: with its own
		// profile read refused the session never starts and no run is drawn.
		await page.goto('/runs');
		await page.waitForLoadState('networkidle');
		fail = true;
		await page.evaluate((href) => {
			for (const key of Object.keys(localStorage)) {
				if (key.startsWith('settings_cache_universal_')) localStorage.removeItem(key);
			}
			const a = document.createElement('a');
			a.href = href;
			document.body.append(a);
			a.click();
			a.remove();
		}, `/runs/${runIds[run]}`);
		await expect(page.locator('.key-stats').or(page.getByText('A run by Graded'))).toBeVisible({ timeout: 15_000 });
		return () => {
			fail = false;
		};
	}

	for (const [what, url] of [
		['profile', '**/rest/v1/rpc/get_my_profile*'],
		['settings', '**/rest/v1/user_settings*']
	]) {
		test(`an unread ${what} is said, and Retry brings the grade`, async ({ browser, mockRoute }) => {
			const ctx = await browser.newContext({ storageState: users[GRADED].storageStatePath });
			try {
				await acceptCookieConsent(ctx);
				const page = await ctx.newPage();
				const release = await openRun(page, mockRoute, 0, url);
				const error = page.getByTestId('run-age-grade-error');
				await expect(error).toBeVisible({ timeout: 15_000 });
				const grade = page.locator('.key-stat').filter({ hasText: 'Age grade' });
				await expect(grade).toHaveCount(0);

				release();
				await error.getByRole('button', { name: 'Retry' }).click();
				await expect(grade).toContainText('%', { timeout: 10_000 });
				await expect(error).toHaveCount(0);
			} finally {
				await ctx.close();
			}
		});
	}

	test('a ride over a race distance takes no grade, and misses none', async ({ browser, mockRoute }) => {
		runIds.push(
			await insertRun({
				user_id: users[GRADED].id,
				distance_m: 5_000,
				duration_s: 540,
				activity_type: 'cycle'
			})
		);
		const ride = runIds.length - 1;
		const ctx = await browser.newContext({ storageState: users[GRADED].storageStatePath });
		try {
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			const release = await openRun(page, mockRoute, ride, '**/rest/v1/rpc/get_my_profile*');
			await page.waitForLoadState('networkidle');
			await expect(page.getByTestId('run-age-grade-error')).toHaveCount(0);

			release();
			const read = page.waitForResponse('**/rest/v1/rpc/get_my_profile*');
			await page.reload();
			await read;
			await expect(page.locator('.key-stats')).toBeVisible({ timeout: 15_000 });
			await page.waitForLoadState('networkidle');
			await expect(page.locator('.key-stat').filter({ hasText: 'Age grade' })).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('a runner who gave no date of birth sees nothing new', async ({ browser, mockRoute }) => {
		const ctx = await browser.newContext({ storageState: users[UNSET].storageStatePath });
		try {
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			const failed = page.waitForEvent('console', {
				predicate: (msg) => msg.text().includes('[runs/id] profile read failed'),
				timeout: 20_000
			});
			await openRun(page, mockRoute, 1, '**/rest/v1/rpc/get_my_profile*');
			await failed;
			await expect(page.getByTestId('run-age-grade-error')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('a visitor is told nothing about it', async ({ browser, mockRoute }) => {
		const ctx = await browser.newContext({ storageState: users[VISITOR].storageStatePath });
		try {
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			await openRun(page, mockRoute, 0, '**/rest/v1/rpc/get_my_profile*');
			await page.waitForLoadState('networkidle');
			await expect(page.getByTestId('run-age-grade-error')).toHaveCount(0);
			await expect(page.locator('.key-stat').filter({ hasText: 'Age grade' })).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});
