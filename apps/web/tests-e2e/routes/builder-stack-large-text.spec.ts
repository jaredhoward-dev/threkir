import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expectStackOnVisibleMap } from '../fixtures/map-stack';
import { USER_A } from '../fixtures/users';

/**
 * The route builder's map buttons stay clear of its place search on a short
 * map and at the browser's large text sizes (decisions § 3673): the map grows
 * rather than let them meet or lose the zoom pair.
 */

// The search paths only: MapTiler serves tiles from the same host.
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

const STACK = { map: '.map-wrapper', idPrefix: 'route-builder', clearOf: ['.map-search-bar'], scrolls: true };

test.describe('/routes/new: the map buttons and the place search', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	for (const [width, height] of [
		[568, 320],
		[640, 360],
		[844, 390],
		[320, 568],
		[390, 844],
	]) {
		for (const px of [16, 24, 32]) {
			const what = `${width}x${height} at ${(px / 16) * 100}% browser text`;

			test(`${what}: every map button is on the map, clear of the search`, async ({ page }) => {
				await page.setViewportSize({ width, height });
				await openAtTextSize(page, '/routes/new', px, '.map-wrapper .maplibregl-canvas');
				await expect(page.getByTestId('route-builder-zoom-in')).toBeAttached({ timeout: 10_000 });
				await expectStackOnVisibleMap(page, STACK, what);
			});
		}
	}

	test('568x320: results opening in the bar cover no button and do not resize the map', async ({
		page,
		mockRoute,
	}) => {
		await mockRoute(page, GEOCODER, (route) => route.abort('failed'));
		await page.setViewportSize({ width: 568, height: 320 });
		await page.goto('/routes/new');
		await expect(page.getByTestId('route-builder-zoom-in')).toBeVisible({ timeout: 10_000 });
		const height = () => page.locator('.map-wrapper').evaluate((el) => el.clientHeight);
		const before = await height();

		await page.locator('.map-search-bar input').fill('Richmond');
		const answer = page.getByTestId('builder-search-unavailable');
		await expect(answer).toBeVisible({ timeout: 10_000 });
		expect(await height()).toBe(before);
		const bar = (await page.locator('.map-search-bar').boundingBox())!;
		for (const part of ['zoom-in', 'zoom-out', 'locate']) {
			const button = page.getByTestId(`route-builder-${part}`);
			if (await button.isVisible()) expect((await button.boundingBox())!.y, part).toBeGreaterThanOrEqual(bar.y + bar.height);
		}
	});
});
