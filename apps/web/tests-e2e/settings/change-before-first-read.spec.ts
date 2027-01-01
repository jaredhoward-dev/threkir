import type { BrowserContext, Page } from '@playwright/test';

import { noonOnBrowserDay } from '../fixtures/dates';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';

/**
 * A change made before the account's settings were ever read on this browser
 * must not pass for the account's settings. It did while the change was still
 * being sent: Privacy said "No privacy zones yet" over a stored zone, adding
 * one replaced it, and Safety said "Off" over a stored overdue alert.
 */
const HOME = { lat: -37.8136, lng: 144.9631, radius_m: 200 };

let runner: SagaUser;

test.beforeAll(async () => {
	[runner] = await createSagaUsers(1, { displayNames: ['Settings First Read'] });
	for (const d of [1, 3, 5, 7, 9, 11]) {
		await insertRun({ user_id: runner.id, started_at: noonOnBrowserDay(-d), distance_m: 8000, duration_s: 2700 });
	}
});

test.afterAll(async () => {
	if (runner) await deleteSagaUsers([runner]);
});

async function storedPrefs(): Promise<Record<string, unknown>> {
	const { data } = await getAdminClient().from('user_settings').select('prefs').eq('user_id', runner.id).maybeSingle();
	return (data?.prefs as Record<string, unknown> | null) ?? {};
}

test.describe('a change made before the settings were ever read', () => {
	let context: BrowserContext;
	let page: Page;
	let readsFail: boolean;
	let answer: () => void;

	/// Progress opens on a failed settings read, a group is hidden there, and
	/// that change is still being sent.
	test.beforeEach(async ({ browser, mockRoute }) => {
		const seed = await getAdminClient()
			.from('user_settings')
			.upsert(
				{ user_id: runner.id, prefs: { privacy_zones: [HOME], safety_overdue_minutes: 60 } },
				{ onConflict: 'user_id' },
			);
		expect(seed.error).toBeNull();
		readsFail = true;
		const held = new Promise<void>((resolve) => {
			answer = resolve;
		});
		context = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(context);
		page = await context.newPage();
		await setStorageOnLoad(page, { removeLocalPrefixes: ['settings_cache_'] });
		await mockRoute(page, '**/rest/v1/user_settings?*', (route) =>
			readsFail && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback(),
		);
		await mockRoute(page, '**/rest/v1/rpc/merge_my_settings*', async (route) => {
			await held;
			await route.fallback();
		});
		await page.goto('/dashboard/progress');
		const sent = page.waitForRequest('**/rest/v1/rpc/merge_my_settings*');
		await page.getByRole('button', { name: 'Hide Volume from Progress' }).click({ timeout: 15_000 });
		await sent;
	});

	test.afterEach(async () => {
		answer();
		await context.close();
	});

	const openSettings = async (path: string): Promise<void> => {
		await page.locator('a[href^="/settings"]:visible').first().click();
		await page.locator(`.settings-nav a[href="${path}"]`).first().click();
		await expect(page).toHaveURL(new RegExp(`${path}$`));
	};

	test('a zone added in the picker joins the stored ones', async () => {
		readsFail = false;
		await openSettings('/settings/privacy');
		await expect(page.getByRole('button', { name: /Add a zone/ })).toBeVisible({ timeout: 15_000 });
		await expect(page.locator('.zone-list .zone-row')).toHaveCount(1);

		await page.getByRole('button', { name: /Add a zone/ }).click();
		const modal = page.locator('.modal', { hasText: 'Add a privacy zone' });
		const canvas = modal.locator('.maplibregl-canvas');
		await expect(canvas).toBeVisible({ timeout: 10_000 });
		const box = await canvas.boundingBox();
		await canvas.click({ position: { x: box!.width / 2, y: box!.height / 2 } });
		await modal.getByRole('button', { name: 'Add zone' }).click();
		await expect(modal).toHaveCount(0);

		answer();
		await expect(page.locator('.zone-list .zone-row')).toHaveCount(2);
		await expect.poll(async () => (await storedPrefs()).privacy_zones).toHaveLength(2);
		expect((await storedPrefs()).privacy_zones).toContainEqual(HOME);
		expect((await storedPrefs()).dashboard_hidden_cards).toEqual(['volume']);
	});

	test('Safety shows the stored overdue alert', async () => {
		readsFail = false;
		await openSettings('/settings/safety');
		await expect(page.getByTestId('safety-overdue-select')).toHaveValue('60', { timeout: 15_000 });
	});

	test('while the read still fails, neither page draws a control to save from', async () => {
		await openSettings('/settings/privacy');
		await expect(page.getByTestId('prefs-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByRole('button', { name: /Add a zone/ })).toHaveCount(0);

		await page.locator('.settings-nav a[href="/settings/safety"]').first().click();
		await expect(page.getByTestId('safety-choices-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('safety-overdue-select')).toHaveCount(0);

		for (const width of [320, 390]) {
			await page.setViewportSize({ width, height: 800 });
			await expect
				.poll(
					async () => {
						const card = await page.getByTestId('safety-overdue-card').boundingBox();
						const retry = await page.getByTestId('safety-choices-retry').boundingBox();
						return card!.x + card!.width - retry!.x - retry!.width;
					},
					{ message: `Retry stays inside its card at ${width} px` },
				)
				.toBeGreaterThan(0);
		}

		readsFail = false;
		await page.getByTestId('safety-choices-retry').click();
		await expect(page.getByTestId('safety-overdue-select')).toHaveValue('60', { timeout: 15_000 });
		await expect(page.getByTestId('safety-overdue-select')).toBeFocused();

		// A refused save goes back to the choice the Retry read, not to Off.
		await page.route('**/rest/v1/rpc/merge_my_settings**', (route) =>
			route.fulfill({
				status: 400,
				contentType: 'application/json',
				body: '{"code":"23514","message":"simulated refusal"}',
			}),
		);
		await page.getByTestId('safety-overdue-select').selectOption('30');
		await expect(page.getByText('Could not save setting:')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('safety-overdue-select')).toHaveValue('60');
	});
});

test('daily targets say the settings could not be read, not "moderate" and "maintain"', async ({ browser, mockRoute }) => {
	const seed = await getAdminClient()
		.from('user_settings')
		.upsert(
			{ user_id: runner.id, prefs: { nutrition_activity_level: 'active', nutrition_goal: 'lose' } },
			{ onConflict: 'user_id' },
		);
	expect(seed.error).toBeNull();
	const context = await browser.newContext({ storageState: runner.storageStatePath });
	try {
		await acceptCookieConsent(context);
		const page = await context.newPage();
		await setStorageOnLoad(page, { removeLocalPrefixes: ['settings_cache_'] });
		let readsFail = true;
		await mockRoute(page, '**/rest/v1/user_settings?*', (route) =>
			readsFail && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback(),
		);
		await page.goto('/nutrition/targets');
		await expect(page.getByTestId('targets-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('targets-activity-level')).toHaveCount(0);

		readsFail = false;
		await page.getByTestId('targets-load-error').getByRole('button').click();
		await expect(page.getByTestId('targets-activity-level')).toHaveValue('active', { timeout: 15_000 });
		await expect(page.getByTestId('targets-weight-goal')).toHaveValue('lose');
	} finally {
		await context.close();
	}
});
