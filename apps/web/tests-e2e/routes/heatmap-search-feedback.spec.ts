import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * Explore's place search (issue #1558; it was the heatmap's) must
 * distinguish "no such place" from "the search failed".
 *
 * Both used to collapse into an empty array in `searchPlacesWithKey`, and a
 * failed geocoder lookup produced NO feedback at all — a runner typing a real
 * place name on a flaky connection was told nothing whatsoever.
 *
 * These tests force each provider outcome at the network boundary and
 * assert the states the Places part of Explore's search results has:
 * results, none, and unavailable — plus that a result page whose hits share
 * a coordinate renders every row instead of crashing the keyed list, and
 * that searching again once the geocoder recovers shows the results.
 */

// Both providers are intercepted regardless of which one the build
// dispatches to (MapTiler when PUBLIC_MAPTILER_KEY is set, Nominatim
// otherwise), so the spec doesn't depend on the local env's key.
//
// Anchored at the scheme so it can only match these two origins — an
// unanchored host pattern also matches a URL that merely contains the
// string. Scoped to each provider's SEARCH path for a second reason:
// MapTiler serves map tiles from the same host, and a host-wide pattern
// intercepts those too, so the failure this spec injects gets spent on a
// tile fetch instead of the geocoding call under test.
const GEOCODER_GLOB =
	/^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

const MAPTILER_HOST = 'api.maptiler.com';

// Compares the parsed hostname rather than substring-matching the URL, for
// the same reason.
function isMapTiler(url: string): boolean {
	return new URL(url).hostname === MAPTILER_HOST;
}

// The two providers disagree on response shape, and which one a build
// dispatches to depends on whether PUBLIC_MAPTILER_KEY is set. Canning one
// shape would make a passing spec depend on the local env's key — so pick
// the shape off the intercepted URL instead.
function oneHitBody(url: string): string {
	return isMapTiler(url)
		? JSON.stringify({
			features: [{ place_name: 'Richmond, Virginia', center: [-77.436, 37.5407] }],
		})
		: JSON.stringify([
			{ display_name: 'Richmond, Virginia', lat: '37.5407', lon: '-77.4360' },
		]);
}

// A place and the area it labels can share one centre, and neither provider
// promises distinct coordinates across a result page — so two hits on one
// point is a real response, not a contrived one.
function twoHitsOnOnePointBody(url: string): string {
	return isMapTiler(url)
		? JSON.stringify({
			features: [
				{ place_name: 'Richmond, Virginia', center: [-77.436, 37.5407] },
				{ place_name: 'Richmond City, Virginia', center: [-77.436, 37.5407] },
			],
		})
		: JSON.stringify([
			{ display_name: 'Richmond, Virginia', lat: '37.5407', lon: '-77.4360' },
			{ display_name: 'Richmond City, Virginia', lat: '37.5407', lon: '-77.4360' },
		]);
}

function emptyBody(url: string): string {
	return isMapTiler(url) ? JSON.stringify({ features: [] }) : '[]';
}

test.describe('Explore place-search feedback', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const UNAVAILABLE = "Place search isn't available right now.";

	// Deliberately does NOT wait on `.maplibregl-map`: the search lives in
	// the bar over the map and its results in the sheet, and their contract
	// holds whether or not the tile layer came up.
	async function openExploreAndSearch(page: import('@playwright/test').Page, query = 'Richmond') {
		await page.goto('/explore');
		const input = page.getByTestId('explore-search');
		await expect(input).toBeVisible({ timeout: 15_000 });
		await input.fill(query);
		const results = page.getByTestId('explore-results');
		await expect(results).toBeVisible({ timeout: 10_000 });
		return { input, results };
	}

	test('a failed geocoder lookup says place search is unavailable', async ({ page }) => {
		await page.route(GEOCODER_GLOB, (route) => route.abort('failed'));

		const { results } = await openExploreAndSearch(page);

		await expect(results.getByRole('alert').filter({ hasText: UNAVAILABLE })).toBeVisible({
			timeout: 10_000,
		});
		// The failure must never be dressed up as an empty result set.
		await expect(page.getByTestId('explore-place-result')).toHaveCount(0);
	});

	test('a 429 from the geocoder reads as unavailable, not as no-results', async ({ page }) => {
		// The rate-limited case is the one most likely to be hit in
		// production, and the one an empty-list fallback misrepresents most
		// badly: a throttled search claiming the place does not exist.
		await page.route(GEOCODER_GLOB, (route) => route.fulfill({ status: 429, body: 'rate limited' }));

		const { results } = await openExploreAndSearch(page);

		await expect(results.getByRole('alert').filter({ hasText: UNAVAILABLE })).toBeVisible({
			timeout: 10_000,
		});
	});

	test('a genuinely empty result set lists no places and does not claim a failure', async ({ page, mockRoute }) => {
		let answered = false;
		await mockRoute(page, GEOCODER_GLOB, (route) => {
			answered = true;
			return route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: emptyBody(route.request().url()),
			});
		});

		const { results } = await openExploreAndSearch(page);

		await expect.poll(() => answered, { timeout: 10_000 }).toBe(true);
		await expect(results).toContainText('Places');
		await expect(page.getByTestId('explore-place-result')).toHaveCount(0);
		await expect(results.getByText(UNAVAILABLE)).toHaveCount(0);
	});

	test('two hits on the same coordinates both render without crashing the page', async ({ page }) => {
		// The heatmap's dropdown keyed each hit on `lat:lng`, so this response
		// threw Svelte's each_key_duplicate and took the page into the 500
		// boundary mid-search.
		const errors: string[] = [];
		page.on('pageerror', (e) => errors.push(e.message));
		page.on('console', (m) => {
			if (m.type() === 'error' && m.text().includes('each_key_duplicate')) {
				errors.push(m.text());
			}
		});
		await page.route(GEOCODER_GLOB, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: twoHitsOnOnePointBody(route.request().url()),
			}),
		);

		await openExploreAndSearch(page);

		const rows = page.getByTestId('explore-place-result');
		await expect(rows).toHaveCount(2, { timeout: 10_000 });
		await expect(rows.nth(0)).toHaveText(/Richmond, Virginia/);
		await expect(rows.nth(1)).toHaveText(/Richmond City, Virginia/);
		await expect(page.getByText('Internal Error')).toHaveCount(0);
		expect(errors, `page errors during search: ${errors.join(' | ')}`).toEqual([]);
	});

	test('searching again after the geocoder recovers shows the results', async ({ page }) => {
		// Explore has no Retry button on the note: the next search is the
		// retry. Proves the unavailable state does not stick once the
		// geocoder answers again.
		let failNext = true;
		await page.route(GEOCODER_GLOB, (route) => {
			if (failNext) {
				failNext = false;
				return route.abort('failed');
			}
			return route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: oneHitBody(route.request().url()),
			});
		});

		const { input, results } = await openExploreAndSearch(page);
		const unavailable = results.getByRole('alert').filter({ hasText: UNAVAILABLE });
		await expect(unavailable).toBeVisible({ timeout: 10_000 });

		await input.fill('Richmond VA');

		await expect(page.getByTestId('explore-place-result').filter({ hasText: 'Richmond, Virginia' })).toBeVisible({
			timeout: 10_000,
		});
		await expect(unavailable).toHaveCount(0);
	});
});
