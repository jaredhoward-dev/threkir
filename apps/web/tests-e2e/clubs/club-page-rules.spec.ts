import { expect, test } from '../fixtures/test';
import type { Page } from '@playwright/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { expectFilled } from '../fixtures/map-page-rules';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * /clubs/[slug] and /clubs/[slug]/events/new against the map page layout
 * rules (issue #1631). Both reach a map only through EventEditor, whose lines
 * editor needs a saved event, so a new event draws none and there is no stack
 * to seat. What is left is the page itself: one filled button whichever tab
 * is open and whoever reads it (rule 6), its actions in one menu (rule 5).
 *
 * Richmond Run Club (seed slug `richmond-run-club`) is owned by USER_A;
 * USER_B is a plain member.
 */

const CLUB_PATH = '/clubs/richmond-run-club';
const TABS = ['Feed', 'Events', 'Routes', 'Templates', 'Photos', 'Members'] as const;

async function openClub(page: Page) {
	await page.goto(CLUB_PATH);
	await expect(page.getByRole('heading', { level: 1, name: /Richmond Run Club/ })).toBeVisible({ timeout: 15_000 });
}

async function openTab(page: Page, name: string) {
	const tab = page.getByRole('tab', { name: new RegExp(`^${name}`) });
	await tab.click();
	await expect(tab).toHaveAttribute('aria-selected', 'true');
}

async function expectNoMapWithACourse(page: Page) {
	await page.getByTestId('event-add-course').click();
	await expect(page.getByTestId('event-courses').locator('input').first()).toBeVisible();
	await expect(page.getByTestId('event-timing-lines')).toHaveCount(0);
	await expect(page.locator('.maplibregl-map')).toHaveCount(0);
	await expect(page.getByTestId('course-gate-map-controls')).toHaveCount(0);
}

test.describe('the club page at 390 px', () => {
	test.use({ viewport: { width: 390, height: 844 } });

	test.describe('as its owner', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test('New event is the one filled button on every tab, and the page actions are one menu', async ({ page }) => {
			await openClub(page);
			for (const name of TABS) {
				await openTab(page, name);
				await expectFilled(page, [/New event/], `the ${name} tab`);
			}
			await page.getByTestId('club-actions-trigger').click();
			await expect(page.getByRole('menu').getByRole('menuitem').first()).toBeVisible();
			const panel = (await page.getByRole('menu').boundingBox())!;
			expect(panel.x).toBeGreaterThanOrEqual(0);
			expect(panel.x + panel.width).toBeLessThanOrEqual(390);
		});

		test('the New event dialog fills its own Create and draws no map', async ({ page }) => {
			await openClub(page);
			await page.getByRole('button', { name: /New event/ }).click();
			const dialog = page.getByRole('dialog');
			await expect(dialog.locator('form.event-editor')).toBeVisible();
			await expect(dialog.locator('.btn-primary:visible')).toHaveCount(1);
			await expectNoMapWithACourse(page);
		});

		test('/clubs/[slug]/events/new fills its Create alone and draws no map', async ({ page }) => {
			await page.goto(`${CLUB_PATH}/events/new`);
			await expect(page.locator('form.event-editor')).toBeVisible({ timeout: 15_000 });
			await expectFilled(page, [/Create/], 'a new event');
			await expectNoMapWithACourse(page);
		});
	});

	test.describe('as a member', () => {
		test.use({ storageState: USER_B.storageStatePath });

		test('Post is the one filled button on the feed, and no other tab fills one', async ({ page }) => {
			await openClub(page);
			await openTab(page, 'Feed');
			await expectFilled(page, [/Post/], 'the Feed tab');
			for (const name of TABS.slice(1)) {
				await openTab(page, name);
				await expectFilled(page, [], `the ${name} tab`);
			}
		});
	});

	test('a signed-out reader has Join as the one filled button on every tab', async ({ browser }) => {
		const ctx = await browser.newContext({
			storageState: { cookies: [], origins: [] },
			viewport: { width: 390, height: 844 },
		});
		await acceptCookieConsent(ctx);
		try {
			const page = await ctx.newPage();
			await openClub(page);
			for (const name of TABS) {
				await openTab(page, name);
				await expectFilled(page, [/Join/], `the ${name} tab, signed out`);
			}
		} finally {
			await ctx.close();
		}
	});
});
