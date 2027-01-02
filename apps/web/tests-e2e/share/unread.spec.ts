import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { COOKIE_CARD } from '../fixtures/reflow';

/**
 * A share page whose read failed says it could not load, never that the thing
 * is gone, and Retry asks again (decisions § 3672). The ids belong to nothing,
 * so once the read answers, the page's own not-found card is the right one.
 */

const ID = '7f3d2b10-5c1e-4a86-9b0d-3e2f1a4c5d6e';

const PAGES = [
	{ path: `/share/run/${ID}`, read: 'public_runs' },
	{ path: `/share/profile/${ID}`, read: 'rpc/public_profile_by_id' },
	{ path: '/share/club/no-such-club', read: 'clubs' },
	{ path: `/share/event/${ID}`, read: 'events' },
	{ path: `/share/race/${ID}`, read: 'public_race_listings' },
	{ path: `/share/session/${ID}`, read: 'session_plans' },
	{ path: `/share/workout/${ID}`, read: 'public_gym_workouts' },
	{ path: `/share/plan/${ID}`, read: 'rpc/public_plan_share' },
	{ path: `/share/challenge/${ID}`, read: 'challenges' },
	{ path: '/share/course/us-va/no-such-park/no-such-course', read: 'park_courses' },
	{ path: `/share/badge/${ID}`, read: 'achievements' },
	{ path: `/recap/share/${ID}`, read: 'rpc/public_recap_by_id' }
];

/** Follow a link inside the app, so the page's read is the browser's own. */
async function followLink(page: Page, href: string) {
	await page.evaluate((to) => {
		const a = document.createElement('a');
		a.href = to;
		document.body.append(a);
		a.click();
		a.remove();
	}, href);
}

test.describe('a share page that could not be read', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	for (const { path, read } of PAGES) {
		test(`${path.replace(ID, '[id]')} says so, and Retry asks again`, async ({ page, mockRoute }) => {
			let fail = true;
			await mockRoute(page, `**/rest/v1/${read}*`, (route) =>
				fail
					? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
					: route.fallback()
			);
			await page.goto('/');
			await page.waitForLoadState('networkidle');
			await followLink(page, path);

			const unread = page.getByTestId('share-unread');
			await expect(unread).toBeVisible({ timeout: 15_000 });
			await expect(page.locator('.notfound-card, .not-found')).toHaveCount(0);

			fail = false;
			await unread.getByRole('button', { name: 'Retry' }).click();
			await expect(page.locator('.notfound-card, .not-found')).toBeVisible({ timeout: 10_000 });
			await expect(unread).toHaveCount(0);
		});
	}

	test('it fits a 320 px screen with the text at 200%', async ({ page, mockRoute }) => {
		await page.setViewportSize({ width: 320, height: 640 });
		await mockRoute(page, '**/rest/v1/clubs*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
		);
		await openAtTextSize(page, '/', 32, COOKIE_CARD);
		await followLink(page, '/share/club/no-such-club');
		await expect(page.getByTestId('share-unread')).toBeVisible({ timeout: 15_000 });
		expect(await itemsWiderThanScreen(page)).toEqual({ wide: [], cut: [] });
	});
});
