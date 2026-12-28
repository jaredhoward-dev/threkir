import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * Use my location on Events, Races & courses and Collections (decisions
 * § 3493): each says why it found nothing in the words the maps use, a
 * position that answers after the reader typed a place sets nothing, and the
 * active filter reads "Near me", or "Near" and the place typed (§ 3514). The browser's geolocation is replaced by one
 * the case answers by hand; no place lookup leaves the page.
 */

const REFUSED = "Location is blocked for this site. Allow it in your browser's site settings (the icon beside the address), then try again.";
const NOT_FOUND = "Couldn't find your location. Try again outdoors or in a moment.";
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

type Waiting = { ok: PositionCallback; fail: PositionErrorCallback };
type GeoWindow = Window & { __waiting: Waiting[] };

async function holdGeolocation(page: Page) {
	await page.addInitScript(() => {
		const waiting: Waiting[] = [];
		(window as unknown as GeoWindow).__waiting = waiting;
		Object.defineProperty(navigator, 'geolocation', {
			configurable: true,
			value: {
				getCurrentPosition: (ok: PositionCallback, fail: PositionErrorCallback) => waiting.push({ ok, fail }),
				watchPosition: () => 0,
				clearWatch: () => {},
			},
		});
	});
}

async function answer(page: Page, code: 0 | 1 | 3) {
	await expect.poll(() => page.evaluate(() => (window as unknown as GeoWindow).__waiting.length)).toBe(1);
	await page.evaluate((c) => {
		const next = (window as unknown as GeoWindow).__waiting.shift()!;
		if (c === 0) {
			next.ok({ coords: { latitude: 37.5, longitude: -77.5, accuracy: 10 }, timestamp: Date.now() } as GeolocationPosition);
		} else {
			next.fail({ code: c, PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3, message: 'no' } as GeolocationPositionError);
		}
	}, code);
}

test.use({ storageState: USER_A.storageStatePath });

const FILTER_PAGES = [
	{ name: 'Events', url: '/social?tab=events', prefix: 'discover' },
	{ name: 'Races & courses', url: '/races', prefix: 'races' },
] as const;

for (const { name, url, prefix } of FILTER_PAGES) {
	test(`${name}: a refusal and a missing position each say so, and the filter then reads Near me`, async ({ page }) => {
		await holdGeolocation(page);
		await page.goto(url);
		await page.getByTestId(`${prefix}-filters-toggle`).click();
		const button = page.getByTestId(`${prefix}-use-location`);

		await button.click();
		await expect(button).toHaveAttribute('aria-busy', 'true');
		await answer(page, 1);
		await expect(page.getByText(REFUSED)).toBeVisible();

		await button.click();
		await answer(page, 3);
		await expect(page.getByText(NOT_FOUND)).toBeVisible();
		await expect(page.getByText(REFUSED)).toHaveCount(0);

		await button.click();
		await answer(page, 0);
		await expect(page.getByText(NOT_FOUND)).toHaveCount(0);
		const chip = page.getByTestId(`${prefix}-near-clear`);
		await expect(chip).toContainText('Near me');
		await expect(chip).not.toContainText('Near:');
	});

	test(`${name}: a position that answers after a place was typed sets nothing`, async ({ page, mockRoute }) => {
		await holdGeolocation(page);
		await mockRoute(page, GEOCODER, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: new URL(route.request().url()).hostname === 'api.maptiler.com' ? '{"features":[]}' : '[]',
			}),
		);
		await page.goto(url);
		await page.getByTestId(`${prefix}-filters-toggle`).click();
		const button = page.getByTestId(`${prefix}-use-location`);
		await button.click();
		await expect(button).toHaveAttribute('aria-busy', 'true');

		const place = page.getByTestId(`${prefix}-near`);
		await place.fill('zzyzxville');
		await expect(button).toHaveAttribute('aria-busy', 'false');
		await answer(page, 0);
		await expect(page.getByText("Couldn't find that place")).toBeVisible();
		await expect(place).toHaveValue('zzyzxville');
		await expect(page.getByTestId(`${prefix}-active-filters`).getByTestId(`${prefix}-near-clear`)).toHaveCount(0);
	});

	test(`${name}: an active typed place reads Near and the place, as on the phone`, async ({ page, mockRoute }) => {
		await mockRoute(page, GEOCODER, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body:
					new URL(route.request().url()).hostname === 'api.maptiler.com'
						? JSON.stringify({ features: [{ place_name: 'Zzyzxville', center: [-77.5, 37.5] }] })
						: JSON.stringify([{ display_name: 'Zzyzxville', lat: '37.5', lon: '-77.5' }]),
			}),
		);
		await page.goto(url);
		await page.getByTestId(`${prefix}-filters-toggle`).click();
		await page.getByTestId(`${prefix}-near`).fill('Zzyzxville');
		await expect(page.getByTestId(`${prefix}-active-filters`).getByTestId(`${prefix}-near-clear`)).toContainText('Near Zzyzxville');
	});
}

test('Collections: a refusal and a missing position each say so', async ({ page }) => {
	await holdGeolocation(page);
	await page.goto('/collections');
	const button = page.getByTestId('collections-near-locate');
	const note = page.getByTestId('collections-near-locate-failed');
	await button.click();
	await answer(page, 1);
	await expect(note).toHaveText(REFUSED);
	await button.click();
	await answer(page, 3);
	await expect(note).toHaveText(NOT_FOUND);
});
