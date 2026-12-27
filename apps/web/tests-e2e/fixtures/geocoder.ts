import type { Page } from '@playwright/test';

/// Every place lookup the app can make: MapTiler when the build has a key,
/// Nominatim when not.
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

/// The geocoder answers, and finds nothing.
export async function geocoderFindsNothing(page: Page): Promise<void> {
	await page.unroute(GEOCODER);
	await page.route(GEOCODER, (route) =>
		route.fulfill({
			status: 200,
			contentType: 'application/json',
			body: new URL(route.request().url()).hostname === 'api.maptiler.com' ? '{"features":[]}' : '[]',
		}),
	);
}

/// The geocoder is down. Returns how many lookups were tried.
export async function geocoderIsDown(page: Page): Promise<() => number> {
	let tried = 0;
	await page.unroute(GEOCODER);
	await page.route(GEOCODER, (route) => {
		tried += 1;
		return route.fulfill({ status: 503, body: 'down' });
	});
	return () => tried;
}
