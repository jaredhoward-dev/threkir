import { expect, test } from '../fixtures/test';

import { readCount } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The saved place on `/collections` (issue #1586 S7, decisions § 2953). Seed
 * opens the `saved_place` gate, so the controls render: the runner saves the
 * device's fix, the database keeps it to two decimals and nothing else, the
 * next visit starts from it, and forgetting it removes the row. A looked-up
 * place keeps only its coordinates too: its name is a geocoded result that can
 * be a street address, and the row has nowhere to hold it. With the gate shut
 * (production today) the page shows no saved-place control and never reads
 * the row; the browser half is the last case here, the source half is
 * `src/lib/parks/saved_place.test.ts` and the server half
 * `saved_place_park_local_test.sql`.
 */

// The planted park for the looked-up case sits at (63.55, -145.8), which no
// seed row or other spec touches; the geocoder is answered in the shape of the
// provider the build asks (MapTiler with a key, Nominatim without).
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;
const PARK_AT = { lat: 63.55, lng: -145.8 };
const STREET = { name: '12 Elm Street, Zzyzxburg, Alaska, United States', lat: 63.5612, lng: -145.7834 };

function geocoderBody(url: string): string {
	return new URL(url).hostname === 'api.maptiler.com'
		? JSON.stringify({ features: [{ place_name: STREET.name, center: [STREET.lng, STREET.lat] }] })
		: JSON.stringify([{ display_name: STREET.name, lat: String(STREET.lat), lon: String(STREET.lng) }]);
}

test.describe('saved place on Collections (web)', () => {
	test.use({
		storageState: USER_A.storageStatePath,
		geolocation: { latitude: 37.33412, longitude: -78.20367 },
		permissions: ['geolocation'],
	});

	const specStartedAt = new Date().toISOString();

	async function clear() {
		const admin = getAdminClient();
		await admin.from('user_saved_places').delete().eq('user_id', USER_A.id);
		await admin
			.from('achievements')
			.delete()
			.eq('user_id', USER_A.id)
			.eq('badge_key', 'park_local')
			.gte('earned_at', specStartedAt);
	}

	test.beforeEach(clear);
	test.afterAll(clear);

	const parkSlug = `e2e-saved-place-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
	let parkId: string | null = null;

	test.beforeAll(async () => {
		const { data, error } = await getAdminClient()
			.from('parks')
			.insert({
				slug: parkSlug,
				name: `E2E Saved Place Park ${parkSlug}`,
				agency: 'state',
				region_code: 'US-AK',
				country_code: 'US',
				timezone: 'America/Anchorage',
				centroid_lat: PARK_AT.lat,
				centroid_lng: PARK_AT.lng,
			})
			.select('id')
			.single();
		if (error) throw error;
		parkId = data.id;
	});

	test.afterAll(async () => {
		if (parkId) await getAdminClient().from('parks').delete().eq('id', parkId).then(() => {}, () => {});
	});

	test('a looked-up street address is saved coarse and without its name', async ({ page, mockRoute }) => {
		await mockRoute(page, GEOCODER, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: geocoderBody(route.request().url()) }),
		);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await near.getByTestId('collections-near-place').fill('12 elm street');
		await near.getByTestId('collections-near-place-suggestion').getByRole('button').click();
		await expect(near.getByTestId('collections-near-from')).toContainText('Elm Street');

		await page.getByTestId('collections-saved-place-save').click();
		await expect(page.getByTestId('collections-saved-place-saved')).toHaveText('Place saved.');
		await expect(near.getByTestId('collections-near-from')).not.toContainText('Elm Street');

		const { data: row, error } = await getAdminClient()
			.from('user_saved_places')
			.select('*')
			.eq('user_id', USER_A.id)
			.single();
		expect(error).toBeNull();
		expect(row).toMatchObject({ lat: 63.56, lng: -145.78 });
		expect(Object.keys(row ?? {}).sort()).toEqual(['lat', 'lng', 'updated_at', 'user_id']);
	});

	test('save the fix, come back to it, then forget it', async ({ page }) => {
		await page.goto('/collections');
		await expect(page.getByTestId('collections-saved-place')).toBeVisible();
		await expect(page.getByTestId('collections-saved-place-save')).toHaveCount(0);

		await page.getByTestId('collections-near-locate').click();
		await page.getByTestId('collections-saved-place-save').click();
		await expect(page.getByTestId('collections-saved-place-saved')).toHaveText('Place saved.');

		const { data: row, error } = await getAdminClient()
			.from('user_saved_places')
			.select('lat, lng')
			.eq('user_id', USER_A.id)
			.single();
		expect(error).toBeNull();
		expect(row).toEqual({ lat: 37.33, lng: -78.2 });
		await expect(page.getByTestId('collections-near-from')).toContainText('From your saved place');

		await page.reload();
		await expect(page.getByTestId('collections-near-from')).toContainText('From your saved place');
		await expect(page.getByTestId('collections-saved-place-save')).toHaveCount(0);

		await page.getByTestId('collections-saved-place-forget').click();
		await expect(page.getByTestId('collections-saved-place-forget')).toHaveCount(0);
		await expect(page.getByTestId('collections-near-from')).toHaveCount(0);
		const count = await readCount(
			'saved places left for the runner',
			getAdminClient()
				.from('user_saved_places')
				.select('user_id', { count: 'exact', head: true })
				.eq('user_id', USER_A.id),
		);
		expect(count).toBe(0);
	});

	test('with the gate shut there is no save control and no saved-place read', async ({ page, mockRoute }) => {
		// The gate is answered in the browser rather than flipped in the shared
		// database, which every other worker's spec reads.
		await mockRoute(page, /\/rest\/v1\/rpc\/saved_place_enabled/, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: 'false' }),
		);
		const rowReads: string[] = [];
		page.on('request', (req) => {
			if (req.url().includes('/rest/v1/user_saved_places')) rowReads.push(req.url());
		});
		await page.goto('/collections');
		await expect(page.getByTestId('collections-near')).toBeVisible();
		await page.getByTestId('collections-near-locate').click();
		await expect(page.getByTestId('collections-near-from')).toBeVisible();
		await expect(page.getByTestId('collections-saved-place')).toHaveCount(0);
		await expect(page.getByTestId('collections-saved-place-save')).toHaveCount(0);
		expect(rowReads).toEqual([]);
	});
});
