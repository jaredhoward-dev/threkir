import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { deleteRaceListing, insertRaceListing } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * /races/[id]: "Your runs at this race" says it is loading until the read
 * answers. A Retry used to say "No runs linked to this race yet" while the
 * read it had just asked for was still out. The rest of the page is in
 * race-detail.spec.ts.
 */

test.describe('/races/[id]: reading your runs again', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let listing: string | null = null;

	test.afterEach(async () => {
		if (listing) await deleteRaceListing(listing);
		listing = null;
	});

	test('Retry says the runs are loading, not that there are none, until the read answers', async ({
		page,
		mockRoute,
	}) => {
		const id = await insertRaceListing({
			provider: 'manual',
			name: `E2E Runs Retry ${Date.now()}`,
			race_date: browserDate(-1),
			distance_m: 10_000,
		});
		listing = id;

		let fail = true;
		let release!: () => void;
		const held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(
			page,
			(url) => url.pathname.endsWith('/rest/v1/runs') && url.searchParams.get('race_listing_id') === `eq.${id}`,
			async (route) => {
				if (fail) {
					await route.fulfill({ status: 400, contentType: 'application/json', body: '{"message":"boom"}' });
					return;
				}
				await held;
				await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
			},
		);

		await page.goto(`/races/${id}`);
		const error = page.getByTestId('race-detail-runs-error');
		await expect(error).toBeVisible({ timeout: 15_000 });

		fail = false;
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByTestId('race-detail-runs-loading')).toHaveText('Loading runs…');
		await expect(page.getByTestId('race-detail-no-runs')).toHaveCount(0);

		release();
		await expect(page.getByTestId('race-detail-no-runs')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('race-detail-runs-loading')).toHaveCount(0);
		await expect(page.locator('#race-runs-heading')).toBeFocused();
	});
});
