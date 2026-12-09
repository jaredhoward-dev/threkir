import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

// Scoped to each provider's search path: MapTiler serves tiles from the same
// host, and a host-wide pattern would spend the injected failure on a tile.
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

// Which provider a build dispatches to depends on PUBLIC_MAPTILER_KEY, so the
// canned hit takes the shape of whichever one was asked.
function oneHitBody(url: string): string {
	return new URL(url).hostname === 'api.maptiler.com'
		? JSON.stringify({ features: [{ place_name: 'Richmond, Virginia', center: [-77.436, 37.5407] }] })
		: JSON.stringify([{ display_name: 'Richmond, Virginia', lat: '37.5407', lon: '-77.4360' }]);
}

test.describe('/routes/new — place search in the map search bar', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the place search sits in the shared bar; a failed lookup says so there, and its retry finds the place', async ({
		page,
		mockRoute,
	}) => {
		let fail = true;
		await mockRoute(page, GEOCODER, (route) =>
			fail
				? route.abort('failed')
				: route.fulfill({
						status: 200,
						contentType: 'application/json',
						body: oneHitBody(route.request().url()),
					}),
		);
		await page.goto('/routes/new');

		const bar = page.locator('.map-search-bar');
		const field = bar.getByRole('searchbox', { name: 'Search for a place' });
		await expect(field).toBeVisible({ timeout: 15_000 });
		await field.fill('Richmond');

		const unavailable = bar.getByTestId('builder-search-unavailable');
		await expect(unavailable).toBeVisible({ timeout: 10_000 });
		await expect(unavailable).toContainText('Place search is unavailable right now');

		fail = false;
		await unavailable.getByRole('button', { name: 'Try again' }).click();
		await expect(bar.getByRole('button', { name: 'Richmond, Virginia' })).toBeVisible({ timeout: 10_000 });
		await expect(unavailable).toHaveCount(0);
	});
});
