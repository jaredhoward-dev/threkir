import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRaceListing, deleteRun, insertRaceListing } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * The signed-in race detail page, /races/[id] (race_calendar.md).
 *
 * A calendar card opens it from anywhere but its own actions. Before race day the page offers training
 * and the race's own page but no import, and says when the import opens; the
 * calendar card hides the import the same way. From race day on the import is
 * offered, and a pasted result lands under "Your runs at this race" without a
 * reload. A listing that no longer exists reads as not found, not as an error.
 */

test.describe('/races/[id] — race detail', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const listings: string[] = [];

	test.afterEach(async () => {
		const runs = await readRows(
			'detail runs',
			getAdminClient()
				.from('runs')
				.select('id')
				.eq('user_id', USER_A.id)
				.in('race_listing_id', listings.length ? listings : ['00000000-0000-0000-0000-000000000000'])
		);
		for (const r of runs) {
			try {
				await deleteRun(r.id as string);
			} catch (_) {
				/* best-effort */
			}
		}
		for (const id of listings.splice(0)) {
			try {
				await deleteRaceListing(id);
			} catch (_) {
				/* best-effort */
			}
		}
	});

	test('a future race: the card opens it, it offers training and the race page, not an import', async ({
		page
	}) => {
		const raceName = `E2E Detail Future ${Date.now()}`;
		const entryUrl = 'https://runsignup.com/Race/UT/Moab/E2EDetailFuture';
		const id = await insertRaceListing({
			provider: 'runsignup',
			name: raceName,
			race_date: browserDate(60),
			distance_m: 42_195,
			entry_url: entryUrl
		});
		listings.push(id);

		await page.goto('/races');
		await page.getByTestId('races-search').fill(raceName);
		const card = page.getByTestId('race-card').filter({ hasText: raceName });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await expect(card.getByTestId('race-import')).toHaveCount(0);
		await card.getByTestId('race-detail-link').click();

		await expect(page).toHaveURL(new RegExp(`/races/${id}$`));
		await expect(page.getByTestId('race-detail-name')).toHaveText(raceName);
		await expect(page.getByTestId('race-detail-source')).toHaveText('Listed on RunSignUp');
		// The icon box hides its overflow, so a line shorter than the glyph cuts it.
		const cut = await page.getByTestId('provenance-badge').locator('.material-symbols').evaluate((el) => {
			const style = getComputedStyle(el);
			return parseFloat(style.fontSize) - parseFloat(style.lineHeight);
		});
		expect(cut, 'the source icon is drawn whole').toBeLessThanOrEqual(0);
		// The race's own page and Share are the header's two page actions, so
		// they stand as its labelled buttons, outside the row of things to do.
		const pageActions = page.getByTestId('race-actions');
		await expect(pageActions.getByTestId('race-detail-register')).toHaveAttribute('href', entryUrl);
		await expect(pageActions.getByTestId('race-detail-register')).toHaveAccessibleName('Race page');
		await expect(pageActions.getByTestId('race-detail-share')).toHaveAccessibleName('Share');
		await expect(page.getByTestId('race-actions-trigger')).toHaveCount(0);
		await expect(page.locator('.actions').getByTestId('race-detail-register')).toHaveCount(0);
		await expect(page.locator('main .btn-primary')).toHaveCount(1);
		await expect(page.getByTestId('race-detail-train')).toBeVisible();
		await expect(page.getByTestId('race-detail-import')).toHaveCount(0);
		await expect(page.getByTestId('race-detail-import-later')).toBeVisible();
		await expect(page.getByTestId('race-detail-no-runs')).toBeVisible();

		await page.getByTestId('race-detail-back').click();
		await expect(page).toHaveURL(/\/races$/);
	});

	test('the whole card opens the race, and its actions stay their own targets', async ({
		page
	}) => {
		const raceName = `E2E Detail Card ${Date.now()}`;
		const id = await insertRaceListing({
			provider: 'manual',
			name: raceName,
			race_date: browserDate(0),
			distance_m: 10_000,
			is_verified: false
		});
		listings.push(id);

		await page.goto('/races');
		await page.getByTestId('races-search').fill(raceName);
		const card = page.getByTestId('race-card').filter({ hasText: raceName });
		await expect(card).toBeVisible({ timeout: 15_000 });

		await card.getByTestId('race-import').click();
		await expect(page.getByRole('dialog')).toContainText(raceName);
		await expect(page).toHaveURL(/\/races$/);
		await page.keyboard.press('Escape');
		await expect(page.getByRole('dialog')).toHaveCount(0);

		// The stretched link sits over the card body, so Playwright's own click
		// would refuse the badge as covered; a pointer at the badge's spot is
		// what a runner does.
		const badge = await card.getByTestId('race-unverified').boundingBox();
		if (!badge) throw new Error('the unverified badge has no box');
		await page.mouse.click(badge.x + badge.width / 2, badge.y + badge.height / 2);
		await expect(page).toHaveURL(new RegExp(`/races/${id}$`));
		await expect(page.getByTestId('race-detail-name')).toHaveText(raceName);
	});

	test('race day: a pasted result shows under your runs at this race', async ({ page }) => {
		const raceName = `E2E Detail Today ${Date.now()}`;
		const id = await insertRaceListing({
			provider: 'manual',
			name: raceName,
			race_date: browserDate(0),
			distance_m: 10_000
		});
		listings.push(id);

		await page.goto(`/races/${id}`);
		await expect(page.getByTestId('race-detail-name')).toHaveText(raceName, { timeout: 15_000 });
		await expect(page.getByTestId('race-detail-source')).toHaveText('Added by a runner');
		await expect(page.getByTestId('race-detail-import-later')).toHaveCount(0);
		await expect(page.getByTestId('race-detail-no-runs')).toBeVisible();

		await page.getByTestId('race-detail-import').click();
		await page.getByTestId('paste-bib').fill('7001');
		await page.getByTestId('paste-chip').fill('45:12');
		await page.getByTestId('paste-save').click();
		await expect(page.getByText('Official result imported.')).toBeVisible({ timeout: 15_000 });

		const runs = page.getByTestId('race-detail-runs');
		await expect(runs).toBeVisible({ timeout: 15_000 });
		await expect(runs).toContainText('45:12');
		await expect(page.getByTestId('race-detail-no-runs')).toHaveCount(0);
	});

	test('a failed read says so, and Retry loads the race and hands focus to its name', async ({ page }) => {
		const raceName = `E2E Detail Retry ${Date.now()}`;
		const id = await insertRaceListing({
			provider: 'manual',
			name: raceName,
			race_date: browserDate(30),
			distance_m: 10_000
		});
		listings.push(id);

		let fail = true;
		await page.route('**/rest/v1/public_race_listings*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.fallback(),
		);
		await page.goto(`/races/${id}`);
		const error = page.getByTestId('race-detail-error');
		await expect(error).toBeVisible({ timeout: 15_000 });

		fail = false;
		await error.getByRole('button', { name: 'Retry' }).click();
		const name = page.getByTestId('race-detail-name');
		await expect(name).toHaveText(raceName, { timeout: 15_000 });
		await expect(error).toHaveCount(0);
		await expect(name).toBeFocused();
	});

	test('a race with its own page and results keeps them and Share in the header menu, with one filled button', async ({
		page
	}) => {
		const raceName = `E2E Detail Menu ${Date.now()}`;
		const entryUrl = 'https://runsignup.com/Race/UT/Moab/E2EDetailMenu';
		const resultsUrl = 'https://runsignup.com/Race/Results/E2EDetailMenu';
		const id = await insertRaceListing({
			provider: 'runsignup',
			name: raceName,
			race_date: browserDate(60),
			distance_m: 21_097,
			entry_url: entryUrl
		});
		listings.push(id);
		const { error } = await getAdminClient().from('race_listings').update({ results_url: resultsUrl }).eq('id', id);
		if (error) throw new Error(`results_url update failed: ${error.message}`);

		await page.goto(`/races/${id}`);
		await expect(page.getByTestId('race-detail-name')).toHaveText(raceName, { timeout: 15_000 });
		// Three page actions: none is a labelled button until the menu opens.
		await expect(page.getByTestId('race-detail-register')).toHaveCount(0);
		await expect(page.getByTestId('race-detail-results')).toHaveCount(0);
		await expect(page.getByTestId('race-detail-share')).toHaveCount(0);
		await expect(page.locator('main .btn-primary')).toHaveCount(1);
		await expect(page.getByTestId('race-detail-train')).toHaveClass(/btn-primary/);

		const trigger = page.getByTestId('race-actions-trigger');
		await expect(trigger).toHaveAccessibleName(/Race actions/);
		await trigger.click();
		const menu = page.getByRole('menu', { name: 'Race actions' });
		await expect(menu.getByRole('menuitem')).toHaveCount(3);
		await expect(menu.getByTestId('race-detail-register')).toHaveAttribute('href', entryUrl);
		await expect(menu.getByTestId('race-detail-register')).toHaveAttribute('target', '_blank');
		await expect(menu.getByTestId('race-detail-results')).toHaveAttribute('href', resultsUrl);
		await expect(menu.getByTestId('race-detail-results')).toHaveAccessibleName('View results');

		// No share sheet in the test browser: Share copies the link and says so.
		await page.evaluate(() => {
			Object.defineProperty(navigator, 'share', { value: undefined, configurable: true });
			Object.defineProperty(navigator, 'clipboard', {
				value: { writeText: async () => {} },
				configurable: true
			});
		});
		await menu.getByTestId('race-detail-share').click();
		await expect(page.getByText('Link copied.')).toBeVisible();
		await expect(page.getByRole('menu')).toHaveCount(0);
	});

	test('a listing that no longer exists reads as not found', async ({ page }) => {
		await page.goto('/races/00000000-0000-4000-8000-000000000000');
		await expect(page.getByTestId('race-detail-not-found')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('race-detail-error')).toHaveCount(0);
	});
});
