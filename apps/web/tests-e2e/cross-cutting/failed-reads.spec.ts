import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * A failed read says so and offers Retry; it is never drawn as "there is
 * nothing" (decisions § 3416). Each case also lets the read through on Retry,
 * so the ordinary state is seen to come back.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

type MockRoute = (
	target: Page,
	url: string,
	handler: (route: import('@playwright/test').Route) => unknown
) => Promise<unknown>;

// Every matching read fails until released: the dev server can mount the page
// twice while it hydrates (decisions § 2722).
async function failUntilReleased(
	mockRoute: MockRoute,
	page: Page,
	path: string,
	marker = ''
): Promise<() => void> {
	let fail = true;
	await mockRoute(page, `**/rest/v1/${path}*`, async (route) => {
		const req = route.request();
		if (!fail || req.method() !== 'GET' || !req.url().includes(marker)) {
			await route.fallback();
			return;
		}
		await route.fulfill({
			status: 500,
			contentType: 'application/json',
			body: JSON.stringify({ message: `simulated ${path} failure` })
		});
	});
	return () => {
		fail = false;
	};
}

test.describe('failed reads are told, not drawn as empty', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const created: string[] = [];
	test.afterEach(async () => {
		for (const id of created.splice(0)) await deleteEvent(id).catch(() => {});
	});

	async function openEvent(page: Page): Promise<void> {
		const title = `e2e-failed-read ${Date.now()}`;
		const id = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			category: 'class',
			starts_at: new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString()
		});
		created.push(id);
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
	}

	test('an event whose price could not be read offers no free RSVP', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'event_pricing');
		await openEvent(page);
		await expect(page.getByTestId('club-event-instance-error')).toBeVisible();
		await expect(page.getByRole('group', { name: /RSVP/i })).toHaveCount(0);

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByRole('group', { name: /RSVP/i })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('club-event-instance-error')).toHaveCount(0);
	});

	test('event results that could not be read leave RSVP working', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'event_results_redacted');
		await openEvent(page);
		await expect(page.getByText("Couldn't load the results.")).toBeVisible();
		await expect(page.getByRole('group', { name: /RSVP/i })).toBeVisible();

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByText(/^No results yet/)).toBeVisible({ timeout: 10_000 });
	});

	// The markers pick the tab's own list: the club's header also reads
	// `club_members`, and failing that fails the whole page.
	for (const { tab, path, marker } of [
		{ tab: /^Feed/, path: 'club_posts', marker: 'parent_post_id=is.null' },
		{ tab: /^Events/, path: 'events', marker: 'club_id=eq.' },
		{ tab: /^Members/, path: 'club_members', marker: 'order=joined_at' }
	]) {
		test(`club ${path} shows the failure with Retry`, async ({ page, mockRoute }) => {
			const release = await failUntilReleased(mockRoute, page, path, marker);
			await page.goto('/clubs/richmond-run-club');
			await page.getByRole('tab', { name: tab }).click();
			const error = page.getByTestId('club-section-error');
			await expect(error).toBeVisible({ timeout: 10_000 });

			release();
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(error).toHaveCount(0, { timeout: 10_000 });
		});
	}

	test('payouts does not offer setup when the account could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'instructor_payout_accounts');
		await page.goto('/settings/payouts');
		const error = page.getByTestId('payout-account-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('button', { name: 'Set up payments' })).toHaveCount(0);

		release();
		await error.getByRole('button').click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('integrations offers no Connect when the accounts could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'integrations');
		await page.goto('/settings/integrations');
		const error = page.getByTestId('integrations-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('integration-strava')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('a failed people search is not "no match"', async ({ page, mockRoute }) => {
		await page.goto('/social?tab=people');
		const search = page.getByPlaceholder('Search runners by name');
		await expect(search).toBeVisible({ timeout: 10_000 });
		const release = await failUntilReleased(mockRoute, page, 'rpc/search_user_profiles');
		await search.fill('Alex');
		const error = page.getByTestId('people-search-error');
		await expect(error).toBeVisible({ timeout: 10_000 });

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.locator('.person-row', { hasText: 'Alex Chen' })).toBeVisible({ timeout: 10_000 });
	});
});
