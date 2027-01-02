import type { Locator, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { STATIC_ROUTES } from '../fixtures/reflow';
import { deleteRun, insertLivePings, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * The "could not be read" messages of decisions § 3672 on a 320 px screen with
 * the browser's text at 200%: nothing in one is drawn past the screen's edge.
 * The share pages' and the follow lists' own are in share/unread.spec.ts and
 * u/follow-check-failed.spec.ts.
 */

const down = { status: 500, contentType: 'application/json', body: '{"message":"simulated"}' };

test.use({ viewport: { width: 320, height: 640 } });

/**
 * Start the app with no saved settings. Deleting them later is too late: a
 * settings read already under way holds the copy it found when it began.
 */
async function startWithoutSavedSettings(page: Page) {
	await page.addInitScript(() => {
		for (const key of Object.keys(localStorage)) {
			if (key.startsWith('settings_cache_universal_')) localStorage.removeItem(key);
		}
	});
}

/** Follow a link inside the app, so the sign-in's own reads are already done. */
async function followLink(page: Page, href: string) {
	await page.evaluate((to) => {
		const a = document.createElement('a');
		a.href = to;
		document.body.append(a);
		a.click();
		a.remove();
	}, href);
}

async function expectFits(page: Page, message: Locator) {
	await expect(message).toBeVisible({ timeout: 15_000 });
	const found = await itemsWiderThanScreen(page);
	const past = await message.evaluate((el) => {
		const edge = document.documentElement.getBoundingClientRect().right + 1;
		return [el, ...el.querySelectorAll('*')]
			.filter((e) => e.getBoundingClientRect().right > edge || e.scrollWidth > e.clientWidth + 1 && e.clientWidth > 0)
			.map((e) => `${e.tagName}.${e.className}`);
	});
	expect(past, JSON.stringify(found)).toEqual([]);
}

test.describe('signed out', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('a live run that could not be read', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/public_runs*', (route) => route.fulfill(down));
		await openAtTextSize(page, '/live/7f3d2b10-5c1e-4a86-9b0d-3e2f1a4c5d6e', 32, page.getByTestId('live-run-error'));
		await expectFits(page, page.getByTestId('live-run-error'));
	});
});

test.describe('signed in', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a return-time alert that could not be read', async ({ page, mockRoute }) => {
		const runId = await insertRun({
			user_id: USER_A.id,
			started_at: new Date(Date.now() - 10 * 60_000).toISOString(),
			distance_m: 0,
			duration_s: 0,
			is_public: true,
			metadata: { in_progress: true }
		});
		try {
			await insertLivePings({
				run_id: runId,
				user_id: USER_A.id,
				points: [{ lat: -37.816, lng: 144.97, distance_m: 900, elapsed_s: 300, at: new Date().toISOString() }]
			});
			await mockRoute(page, '**/rest/v1/runs?*select=metadata*', (route) => route.fulfill(down));
			await openAtTextSize(page, '/runs', 32, STATIC_ROUTES['/runs']);
			await followLink(page, `/live/${runId}`);
			await expectFits(page, page.getByTestId('expected-return-unread'));
		} finally {
			await deleteRun(runId).catch(() => {});
		}
	});

	test('an age grade whose inputs could not be read', async ({ page, mockRoute }) => {
		await startWithoutSavedSettings(page);
		const runId = await insertRun({ user_id: USER_A.id, distance_m: 5_000, duration_s: 1_500 });
		await mockRoute(page, '**/rest/v1/user_settings*', (route) =>
			route.request().method() === 'GET' ? route.fulfill(down) : route.fallback()
		);
		await mockRoute(page, '**/rest/v1/rpc/get_my_profile*', async (route) => {
			const response = await route.fetch();
			const body = await response.json();
			for (const row of Array.isArray(body) ? body : [body]) row.gender = 'female';
			await route.fulfill({ response, json: body });
		});
		try {
			await openAtTextSize(page, '/runs', 32, STATIC_ROUTES['/runs']);
			await followLink(page, `/runs/${runId}`);
			await expectFits(page, page.getByTestId('run-age-grade-error'));
		} finally {
			await deleteRun(runId).catch(() => {});
		}
	});

	test('an AI consent that could not be read', async ({ page, mockRoute }) => {
		let fail = false;
		await mockRoute(page, '**/rest/v1/rpc/get_my_profile*', (route) =>
			fail ? route.fulfill(down) : route.fallback()
		);
		await openAtTextSize(page, '/messages', 32, page.getByTestId('inbox-coach-row'));
		fail = true;
		await followLink(page, '/messages/coach');
		await expectFits(page, page.getByTestId('coach-consent-unread'));
	});

	test('a Coach allowance that could not be read', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/get_coach_usage*', (route) => route.fulfill(down));
		const message = page.getByText(/send a message to confirm your allowance/);
		await openAtTextSize(page, '/messages/coach', 32, message);
		await expectFits(page, message);
	});
});
