import { expect, test } from '../fixtures/test';

import { loadSupabaseEnv } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { setStorageOnLoad } from '../fixtures/helpers';

/**
 * The popular-routes heatmap is Explore's Heat layer now (issue #1558):
 * `/routes/heatmap` and `/routes?tab=heatmap` open Explore with routes,
 * races, the heat and club pins, and `/routes?tab=explore` opens Explore's
 * routes view under the Routes tab.
 *
 * Heat is backed by the `heatmap_points_in_bbox` PostGIS RPC (migration
 * 20260828_001), drawn as a `heatmap` paint layer over Explore's map.
 *
 * Real MapTiler tile rendering needs a key; these tests pin the control
 * surface and the RPC plumbing without driving the canvas:
 *
 *   - The old URLs reach Explore with the layers their page showed.
 *   - The map container mounts, with the search and the locate button.
 *   - The PostGIS RPC returns a non-error response (the migration's
 *     `search_path = public, extensions` fix is the load-bearing
 *     precondition).
 */

const POPULAR = '/explore?show=routes%2Craces%2Cheat&clubs=1';

test.describe('the routes heatmap opens Explore', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test("/routes?tab=explore opens Explore's routes view under the Routes tab", async ({ page }) => {
		await page.setViewportSize({ width: 1300, height: 900 });
		await page.goto('/routes?tab=explore');
		await page.waitForURL(/\/explore\?show=routes&under=routes$/, { timeout: 10_000 });
		// The run surface's header and tabs stay above it on a wide screen, as
		// when the Routes tab's own Explore link opens it.
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 10_000 });
	});

	test('/routes?tab=explore keeps the search and the list view', async ({ page }) => {
		await page.goto('/routes?tab=explore&view=list&q=oak');
		await page.waitForURL(/\/explore\?show=routes&under=routes&q=oak&view=list$/, { timeout: 10_000 });
	});

	test('/routes/heatmap opens Explore with routes, races, heat and club pins', async ({ page }) => {
		await page.goto('/routes/heatmap');
		await page.waitForURL(/\/explore\?show=routes%2Craces%2Cheat&clubs=1$/, { timeout: 10_000 });
		await expect(page.getByTestId('explore-summary')).toHaveText('Routes · Races · Heat', {
			timeout: 10_000,
		});
		await expect(page.getByTestId('explore-map')).toBeVisible({ timeout: 15_000 });
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-clubs')).toBeChecked();
	});

	test('the legacy ?tab=heatmap URL opens the same Explore map', async ({ page }) => {
		await page.goto('/routes?tab=heatmap');
		await page.waitForURL(/\/explore\?show=routes%2Craces%2Cheat&clubs=1$/, { timeout: 10_000 });
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });
	});

	test('Explore mounts a maplibregl map', async ({ page }) => {
		// MapLibre adds `.maplibregl-map` to the container once the map is
		// constructed, with or without a MapTiler key.
		await page.goto(POPULAR);
		await expect(page.getByTestId('explore-map')).toHaveClass(/maplibregl-map/, { timeout: 15_000 });
	});

	test('Explore shows a search box and a locate button', async ({ page }) => {
		await page.goto(POPULAR);
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });

		await expect(page.getByRole('searchbox', { name: 'Search by name or place' })).toBeVisible();
		const locate = page.getByTestId('explore-locate');
		await expect(locate).toBeVisible();
		await expect(locate).toHaveAccessibleName('Show my location');
	});

	test('typing in the search box does not throw', async ({ page }) => {
		// Smoke: the search wires through to the public-route search and the
		// place geocoder. The result rows are not asserted (the public
		// geocoder is rate-limited), only that typing throws nothing and the
		// results open in the sheet.
		const errors: string[] = [];
		page.on('pageerror', (e) => errors.push(e.message));

		await page.goto(POPULAR);
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });

		const input = page.getByTestId('explore-search');
		await input.fill('Richmond');
		await expect(input).toHaveValue('Richmond');
		await expect(page.getByTestId('explore-results')).toBeVisible({ timeout: 10_000 });
		expect(errors, `page errors during search-input flow: ${errors.join(' | ')}`).toHaveLength(0);
	});

	test('heatmap_points_in_bbox RPC returns a 2xx for a sane bbox', async ({ page }) => {
		// Direct PostGIS-RPC smoke: a regression that dropped the extensions
		// schema from the function's search_path would 500 here.
		const { url, anonKey } = loadSupabaseEnv();
		const res = await page.evaluate(
			async ({ url, anonKey }) => {
				const r = await fetch(`${url}/rest/v1/rpc/heatmap_points_in_bbox`, {
					method: 'POST',
					headers: {
						'Content-Type': 'application/json',
						apikey: anonKey,
					},
					body: JSON.stringify({
						p_min_lng: -0.2,
						p_min_lat: 51.4,
						p_max_lng: 0.0,
						p_max_lat: 51.6,
						p_max_points: 100,
					}),
				});
				return { status: r.status, body: await r.text() };
			},
			{ url, anonKey },
		);
		// The function has no auth check and the migration grants EXECUTE to
		// anon; anything in the 5xx range is a regression.
		expect(res.status).toBeGreaterThanOrEqual(200);
		expect(res.status).toBeLessThan(500);
	});

	test('Mine is the current view on /routes, and Explore links out to the map', async ({ page }) => {
		// The views are links: Mine is this page (aria-current="page"), Explore
		// opens Explore with Routes on, and back returns to Mine.
		await page.goto('/routes');
		const nav = page.getByTestId('routes-view-nav');
		const current = nav.locator('[aria-current]');
		await expect(current).toHaveCount(1, { timeout: 10_000 });
		await expect(current).toHaveText('Mine');
		await nav.getByRole('link', { name: 'Explore', exact: true }).click();
		await expect(page).toHaveURL(/\/explore\?show=routes&under=routes$/);
		await page.goBack();
		await expect(page).toHaveURL(/\/routes$/);
		await expect(current).toHaveCount(1);
		await expect(current).toHaveText('Mine');
	});
});

test.describe("Explore opens on the reader's location", () => {
	// Granted geolocation + a fixed position: Explore reads the location only
	// when it is already granted, so opening never asks.
	test.use({
		storageState: USER_A.storageStatePath,
		permissions: ['geolocation'],
		geolocation: { latitude: 37.5407, longitude: -77.436 },
	});

	test('with location granted and no remembered view, the map opens on it', async ({ page }) => {
		await setStorageOnLoad(page, { local: { explore_map_last_view: null } });
		await page.goto(POPULAR);
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });
		await page.waitForFunction(
			() => {
				const m = (
					window as unknown as {
						__exploreMap?: { getCenter: () => { lng: number; lat: number }; getZoom: () => number };
					}
				).__exploreMap;
				if (!m) return false;
				const c = m.getCenter();
				return Math.abs(c.lat - 37.5407) < 0.01 && Math.abs(c.lng + 77.436) < 0.01 && m.getZoom() >= 11;
			},
			undefined,
			{ timeout: 15_000 },
		);
	});
});

test.describe('Explore — a failed locate', () => {
	test.use({ storageState: USER_A.storageStatePath });

	// Force getCurrentPosition to fail with POSITION_UNAVAILABLE (code 2), the
	// real-world Brave/VPN case where the browser has a geolocation API but no
	// backend that can resolve a fix. Deterministic, and independent of
	// Playwright's permission state.
	test.beforeEach(async ({ context }) => {
		await context.addInitScript(() => {
			const geo = navigator.geolocation;
			if (geo) {
				geo.getCurrentPosition = (_success: PositionCallback, error?: PositionErrorCallback | null) => {
					error?.({
						code: 2,
						message: 'forced unavailable (test)',
						PERMISSION_DENIED: 1,
						POSITION_UNAVAILABLE: 2,
						TIMEOUT: 3,
					} as GeolocationPositionError);
				};
			}
		});
	});

	test('the failure is surfaced in the sheet, not swallowed', async ({ page }) => {
		await page.goto(POPULAR);
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 15_000 });
		await page.getByTestId('explore-locate').click();
		// The note's own sentence: its region also holds the dismiss button.
		const note = page.getByTestId('explore-sheet').getByTestId('explore-note').locator('p');
		await expect(note).toHaveText("Couldn't find your location. Try again outdoors or in a moment.", {
			timeout: 15_000,
		});

		await page.getByTestId('explore-note').getByRole('button', { name: 'Close' }).click();
		await expect(note).toHaveCount(0);
		await expect(page.getByTestId('explore-peek')).toBeFocused();
	});
});
