import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import type { MockRoute } from '../fixtures/mock-route';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Parks near you from a place the runner looks up (issue #1586 S4, decisions
 * § 2940): a town or postcode is looked up, only places with a park in reach
 * are offered, and picking one lists the parks around it. The place stays in
 * the page; nothing is written anywhere. The geocoder is answered here in the
 * shape of the provider the build asks (MapTiler with a key, Nominatim
 * without), so no lookup leaves the machine.
 *
 * The planted park sits at (58.30, -134.42), which no seed row or other spec
 * touches.
 */

const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;
const PARK_AT = { lat: 58.3, lng: -134.42 };

interface FakePlace {
	name: string;
	lat: number;
	lng: number;
}

function geocoderBody(url: string, places: FakePlace[]): string {
	return new URL(url).hostname === 'api.maptiler.com'
		? JSON.stringify({ features: places.map((p) => ({ place_name: p.name, center: [p.lng, p.lat] })) })
		: JSON.stringify(places.map((p) => ({ display_name: p.name, lat: String(p.lat), lon: String(p.lng) })));
}

// One handler for the whole case, so the case can make the geocoder fail and
// then recover; mockRoute fails the case if the pattern is never asked.
async function answerPlaces(page: Page, mockRoute: MockRoute, answer: () => FakePlace[] | 'fail') {
	await mockRoute(page, GEOCODER, (route) => {
		const places = answer();
		return places === 'fail'
			? route.fulfill({ status: 503, contentType: 'text/plain', body: 'down' })
			: route.fulfill({ status: 200, contentType: 'application/json', body: geocoderBody(route.request().url(), places) });
	});
}

const uniq = () => `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;

type FixCallbacks = { ok: (pos: GeolocationPosition) => void; fail: (err: GeolocationPositionError) => void };
type FixWindow = Window & { __pendingFixes: FixCallbacks[] };

// A geolocation the case answers by hand, so a fix can fail, or land after
// the runner has already picked a place, exactly when the case says.
async function heldGeolocation(page: Page) {
	await page.addInitScript(() => {
		const pending: FixCallbacks[] = [];
		(window as unknown as FixWindow).__pendingFixes = pending;
		Object.defineProperty(navigator, 'geolocation', {
			configurable: true,
			value: {
				getCurrentPosition: (ok: FixCallbacks['ok'], fail: FixCallbacks['fail']) => pending.push({ ok, fail }),
				watchPosition: () => 0,
				clearWatch: () => {},
			},
		});
	});
}

async function pendingFixes(page: Page): Promise<number> {
	return page.evaluate(() => (window as unknown as FixWindow).__pendingFixes.length);
}

async function answerFix(page: Page, fix: { lat: number; lng: number } | 'fail') {
	await expect.poll(() => pendingFixes(page)).toBe(1);
	await page.evaluate((f) => {
		const next = (window as unknown as FixWindow).__pendingFixes.shift()!;
		if (f === 'fail') {
			next.fail({ code: 1, message: 'denied', PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 } as GeolocationPositionError);
		} else {
			next.ok({ coords: { latitude: f.lat, longitude: f.lng, accuracy: 10 }, timestamp: Date.now() } as GeolocationPosition);
		}
	}, fix);
}

const ALASKA_TOWN = { name: 'Zzyzxville, Alaska, United States', lat: PARK_AT.lat + 0.1, lng: PARK_AT.lng };

async function pickAlaskaTown(page: Page) {
	const near = page.getByTestId('collections-near');
	await near.getByTestId('collections-near-place').fill('zzyzxville');
	await near.getByTestId('collections-near-place-suggestion').getByRole('button').click();
	await expect(near.getByTestId('collections-near-from')).toContainText('From Zzyzxville, Alaska');
}

test.describe('park collections: Parks near a place (web)', () => {
	// /collections is a signed-in page; signed out it sends the reader to sign in.
	test.use({ storageState: USER_A.storageStatePath });
	const tag = uniq();
	const parkSlug = `e2e-near-place-${tag}`;
	const parkName = `E2E Near Place Park ${tag}`;
	let parkId: string | null = null;

	test.beforeAll(async () => {
		const { data, error } = await getAdminClient()
			.from('parks')
			.insert({
				slug: parkSlug,
				name: parkName,
				agency: 'state',
				region_code: 'US-AK',
				country_code: 'US',
				timezone: 'America/Juneau',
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

	test('a looked-up town is offered only when a park is in reach, and picking it lists the parks around it', async ({
		page,
		mockRoute,
	}) => {
		await answerPlaces(page, mockRoute, () => [
			{ name: 'Zzyzxville, New South Wales, Australia', lat: -33.9, lng: 151.2 },
			{ name: 'Zzyzxville, Alaska, United States', lat: PARK_AT.lat + 0.1, lng: PARK_AT.lng },
		]);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await near.getByTestId('collections-near-place').fill('zzyzxville');

		const suggestions = near.getByTestId('collections-near-place-suggestion');
		await expect(suggestions).toHaveCount(1);
		await expect(suggestions).toContainText('Parks near Zzyzxville, Alaska');
		await suggestions.getByRole('button').click();

		await expect(near.getByTestId('collections-near-from')).toContainText('From Zzyzxville, Alaska');
		await expect(near.getByTestId('collections-near-place')).toHaveValue('');
		const park = near.getByTestId('collections-near-park').filter({ hasText: parkName });
		await expect(park).toBeVisible();
		await expect(park).toContainText(/ away/);

		await near.getByTestId('collections-near-clear').click();
		await expect(near.getByTestId('collections-near-from')).toHaveCount(0);
		await expect(near.getByTestId('collections-near-locate')).toBeFocused();
		await expect(near.getByTestId('collections-near-park')).toHaveCount(0);
	});

	test('a town with no park in reach says so', async ({ page, mockRoute }) => {
		await answerPlaces(page, mockRoute, () => [{ name: 'Zzyzxville, New South Wales, Australia', lat: -33.9, lng: 151.2 }]);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await near.getByTestId('collections-near-place').fill('zzyzxville');
		await expect(near.getByTestId('collections-near-place-empty')).toBeVisible();
		await expect(near.getByTestId('collections-near-place-suggestion')).toHaveCount(0);
	});

	test('a failed lookup says so, not "no place", and Retry recovers', async ({ page, mockRoute }) => {
		let down = true;
		await answerPlaces(page, mockRoute, () =>
			down ? 'fail' : [{ name: 'Zzyzxville, Alaska, United States', lat: PARK_AT.lat + 0.1, lng: PARK_AT.lng }],
		);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await near.getByTestId('collections-near-place').fill('zzyzxville');
		await expect(near.getByTestId('collections-near-place-failed')).toBeVisible();
		await expect(near.getByTestId('collections-near-place-empty')).toHaveCount(0);

		down = false;
		await near.getByTestId('collections-near-place-retry').click();
		await expect(near.getByTestId('collections-near-place-suggestion')).toContainText('Parks near Zzyzxville, Alaska');
		await expect(near.getByTestId('collections-near-place-results')).toBeFocused();
	});

	test('Use my location failing after a pick says so and keeps the picked place and its parks', async ({ page, mockRoute }) => {
		await heldGeolocation(page);
		await answerPlaces(page, mockRoute, () => [ALASKA_TOWN]);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await pickAlaskaTown(page);

		await near.getByTestId('collections-near-locate').click();
		await answerFix(page, 'fail');
		await expect(near.getByTestId('collections-near-locate-failed')).toBeVisible();
		await expect(near.getByTestId('collections-near-from')).toContainText('From Zzyzxville, Alaska');
		await expect(near.getByTestId('collections-near-park').filter({ hasText: parkName })).toBeVisible();

		await near.getByTestId('collections-near-clear').click();
		await expect(near.getByTestId('collections-near-locate-failed')).toHaveCount(0);
		await expect(near.getByTestId('collections-near-from')).toHaveCount(0);
	});

	test('a fix that lands after a later pick changes nothing: the pick wins', async ({ page, mockRoute }) => {
		await heldGeolocation(page);
		await answerPlaces(page, mockRoute, () => [ALASKA_TOWN]);
		await page.goto('/collections');
		const near = page.getByTestId('collections-near');
		await near.getByTestId('collections-near-locate').click();
		await expect.poll(() => pendingFixes(page)).toBe(1);

		await pickAlaskaTown(page);
		await expect(near.getByTestId('collections-near-locate')).toBeEnabled();
		// Sydney: no planted park near it, so a fix that won would empty the list.
		await answerFix(page, { lat: -33.9, lng: 151.2 });
		await expect(near.getByTestId('collections-near-from')).toContainText('From Zzyzxville, Alaska');
		await expect(near.getByTestId('collections-near-park').filter({ hasText: parkName })).toBeVisible();
		await expect(near.getByTestId('collections-near-locate-failed')).toHaveCount(0);
	});
});
