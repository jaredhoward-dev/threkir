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

/// The geocoder is down.
export async function geocoderIsDown(page: Page): Promise<void> {
	await page.unroute(GEOCODER);
	await page.route(GEOCODER, (route) => route.fulfill({ status: 503, body: 'down' }));
}

/// How many place lookups the page has sent since this was called.
export function countLookups(page: Page): () => number {
	let sent = 0;
	page.on('request', (request) => {
		if (GEOCODER.test(request.url())) sent += 1;
	});
	return () => sent;
}
