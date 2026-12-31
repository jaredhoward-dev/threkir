import type { Page, Route } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { openExploreAt, settleOnFeature } from '../fixtures/heatmap';
import { deleteRun, insertLivePings, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * Reads a page or component makes itself, when they fail (decisions § 3646):
 * the page says it could not check, and Retry brings the ordinary state back.
 * The reads that go through data.ts are in failed-reads.spec.ts.
 */

type MockRoute = (
	target: Page,
	url: string,
	handler: (route: Route) => unknown
) => Promise<unknown>;

/// Refuses every matching read until released.
async function refuse(mockRoute: MockRoute, page: Page, url: string): Promise<() => void> {
	let fail = true;
	await mockRoute(page, url, (route) =>
		fail && route.request().method() !== 'PATCH'
			? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
			: route.fallback()
	);
	return () => {
		fail = false;
	};
}

const share = (metadata: Record<string, unknown> = {}) =>
	insertRun({
		user_id: USER_A.id,
		started_at: new Date(Date.now() - 10 * 60_000).toISOString(),
		distance_m: 0,
		duration_s: 0,
		is_public: true,
		metadata: { in_progress: true, ...metadata }
	});

const ping = (runId: string) =>
	insertLivePings({
		run_id: runId,
		user_id: USER_A.id,
		points: [{ lat: -37.816, lng: 144.97, distance_m: 900, elapsed_s: 300, at: new Date().toISOString() }]
	});

test.describe('live link, when the run could not be read', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('is not "not broadcasting", and Retry opens the run', async ({ page, mockRoute }) => {
		const runId = await share();
		try {
			await ping(runId);
			const release = await refuse(mockRoute, page, '**/rest/v1/public_runs*');
			await page.goto(`/live/${runId}`);
			const error = page.getByTestId('live-run-error');
			await expect(error).toBeVisible({ timeout: 15_000 });
			await expect(page.getByText("This run isn't broadcasting")).toHaveCount(0);

			release();
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(page.locator('.live-badge')).toContainText('LIVE', { timeout: 10_000 });
			await expect(error).toHaveCount(0);
		} finally {
			await deleteRun(runId).catch(() => {});
		}
	});

	test('a safety link is not called closed, and Retry gets the real answer', async ({ page, mockRoute }) => {
		const release = await refuse(mockRoute, page, '**/rest/v1/rpc/safety_live_run*');
		await page.goto(
			'/live/00000000-0000-4000-8000-00000000f001#k=00000000-0000-4000-8000-00000000f002'
		);
		const error = page.getByTestId('live-run-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('safety-link-closed')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByTestId('safety-link-closed')).toBeVisible({ timeout: 10_000 });
	});

	test('a mangled link is still "not broadcasting"', async ({ page }) => {
		await page.goto('/live/not-a-run');
		await expect(page.getByText("This run isn't broadcasting")).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('live-run-error')).toHaveCount(0);
	});
});

test.describe('signed in', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('an unread return-time alert is not "no alert"', async ({ page, mockRoute }) => {
		const runId = await share({
			expected_return_at: new Date(Date.now() + 3 * 3600_000).toISOString()
		});
		try {
			await ping(runId);
			const release = await refuse(mockRoute, page, '**/rest/v1/runs?*select=metadata*');
			await page.goto(`/live/${runId}`);
			const unread = page.getByTestId('expected-return-unread');
			await expect(unread).toContainText("Couldn't check whether a return-time alert is set.", {
				timeout: 15_000
			});
			release();
			await unread.getByRole('button', { name: 'Retry' }).click();
			await expect(page.getByTestId('expected-return-active')).toBeVisible({ timeout: 10_000 });
			await expect(unread).toHaveCount(0);
		} finally {
			await deleteRun(runId).catch(() => {});
		}
	});

	test('the Coach does not quote an allowance, "No runs" or "No HR zones" it could not read', async ({
		page,
		mockRoute
	}) => {
		await refuse(mockRoute, page, '**/rest/v1/rpc/get_coach_usage*');
		await refuse(mockRoute, page, '**/rest/v1/runs?*select=id&user_id=*');
		await refuse(mockRoute, page, '**/rest/v1/user_settings?*');
		await page.goto('/messages/coach');
		await expect(page.locator('.context-strip')).toBeVisible({ timeout: 20_000 });
		await expect(page.getByRole('button', { name: /recent runs/i })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByText(/send a message to confirm your allowance/)).toBeVisible();
		await expect(page.getByText(/messages? remaining today/)).toHaveCount(0);
		await expect(page.getByText('No runs', { exact: true })).toHaveCount(0);
		await expect(page.getByRole('link', { name: /No HR zones set/ })).toHaveCount(0);
	});

	test('an unread AI consent is not asked for again, and the chat stays shut', async ({ page, mockRoute }) => {
		let fail = false;
		await mockRoute(page, '**/rest/v1/rpc/get_my_profile*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback()
		);
		// Signed in first: with the sign-in's own profile read refused the page
		// waits and never asks.
		await page.goto('/messages');
		await page.waitForLoadState('networkidle');
		fail = true;
		await page.evaluate(() => {
			const a = document.createElement('a');
			a.href = '/messages/coach';
			document.body.append(a);
			a.click();
			a.remove();
		});
		const unread = page.getByTestId('coach-consent-unread');
		await expect(unread).toBeVisible({ timeout: 15_000 });
		await expect(page.getByRole('dialog')).toHaveCount(0);
		await expect(page.locator('#main-content textarea')).toHaveCount(0);

		fail = false;
		await unread.getByRole('button', { name: 'Retry' }).click();
		await expect(page.locator('#main-content textarea')).toBeVisible({ timeout: 10_000 });
	});
});

test.describe('Explore', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test("a route's bookmark claims nothing while the saved routes are unread", async ({
		page,
		context,
		mockRoute
	}) => {
		await acceptCookieConsent(context);
		const at: [number, number] = [-104.99, 39.74];
		const id = '00000000-0000-4000-8000-00000000e00a';
		await mockRoute(page, '**/rest/v1/rpc/discoverable_routes_in_bbox', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{
						id, name: 'Unread Saves Loop', slug: null, is_featured: false, distance_m: 5000,
						elevation_m: 10, surface: 'road', run_count: 1, lng: at[0], lat: at[1], is_official: false
					}
				])
			})
		);
		await page.route('**/rest/v1/rpc/clip_route_for_viewer*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: '[]' })
		);
		let fail = true;
		await mockRoute(page, '**/rest/v1/saved_routes*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([{ route_id: id }]) })
		);
		await openExploreAt(page, '/explore?show=routes', at, 13);
		await expect(page.getByTestId('explore-count')).toHaveText('1 in view', { timeout: 15_000 });
		const open = async () => {
			const pin = await settleOnFeature(page, at, 13, 'explore-routes-pin', { single: true });
			await page.mouse.click(pin.x, pin.y);
		};
		await open();
		const save = page.getByTestId('explore-card-save');
		await expect(save).toBeVisible();
		await expect(save).not.toHaveAttribute('aria-pressed', /.*/);

		fail = false;
		await page.getByTestId('explore-card-close').click();
		await open();
		await expect(save).toHaveAttribute('aria-pressed', 'true', { timeout: 10_000 });
	});
});
