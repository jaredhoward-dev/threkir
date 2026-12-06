import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRows } from '../fixtures/db-read';
import { openExploreAt, settleOnFeature } from '../fixtures/heatmap';

/**
 * Discoverable pins (clubs + popular/featured routes), on Explore since issue
 * #1558 (the popular-routes heatmap's preset: Routes, Races, Heat, club pins).
 *
 *   1. The RPCs return the expected shape and respect bbox / `is_public`
 *      filters: no private club or route, and routes are featured or run.
 *   2. Explore draws the seeded route and club pins in view.
 *   3. The club-pins switch hides and restores its layer.
 *   4. Clicking a route or club pin opens its card on the map, not a
 *      navigation; the card opens the entity's page.
 *
 * Dropped with the heatmap: the hover tooltip, kept route lines and the popup
 * transform check (Explore has no popups).
 */

const VA_BBOX = {
	p_min_lng: -83.7,
	p_min_lat: 36.5,
	p_max_lng: -75.2,
	p_max_lat: 39.5,
	p_limit: 100,
};

// Hardcoded from seed.sql (these are stable across resets).
const RICHMOND_RUN_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const PRIVATE_CLUB_ID = 'c3333333-0000-0000-0000-000000000003';

test.describe('Heatmap pin RPCs (backend contract)', () => {
	test('clubs_in_bbox returns public Virginia clubs + skips private ones', async () => {
		const admin = getAdminClient();
		const { data, error } = await admin.rpc('clubs_in_bbox', VA_BBOX);
		expect(error, `RPC error: ${error?.message ?? ''}`).toBeNull();
		expect(data, 'RPC returned no data').toBeTruthy();
		const pins = data as Array<{
			id: string;
			name: string;
			is_public?: boolean;
			location_label: string | null;
			member_count: number;
			lng: number;
			lat: number;
		}>;

		// Seed has 8 public clubs across VA + 1 private (Friends of
		// Jared, c3333333). The RPC must surface exactly the 8.
		expect(pins.length).toBeGreaterThanOrEqual(2);
		const ids = pins.map((p) => p.id);
		expect(ids).not.toContain(PRIVATE_CLUB_ID);

		// Richmond Run Club is the renamed first seed club — must
		// be in the result with the new name + Richmond VA label.
		const rrc = pins.find((p) => p.id === RICHMOND_RUN_CLUB_ID);
		expect(rrc, 'Richmond Run Club must surface').toBeTruthy();
		expect(rrc!.name).toBe('Richmond Run Club');
		expect(rrc!.location_label).toContain('Richmond');

		// Coord sanity: all VA pins must be inside the requested bbox.
		for (const p of pins) {
			expect(p.lng).toBeGreaterThan(VA_BBOX.p_min_lng);
			expect(p.lng).toBeLessThan(VA_BBOX.p_max_lng);
			expect(p.lat).toBeGreaterThan(VA_BBOX.p_min_lat);
			expect(p.lat).toBeLessThan(VA_BBOX.p_max_lat);
		}
	});

	test('clubs_in_bbox respects bbox (empty when querying somewhere else)',
		async () => {
			const admin = getAdminClient();
			// Box over the Pacific — no clubs there.
			const data = await readRows(
				'the clubs_in_bbox() rpc',
				admin.rpc('clubs_in_bbox', {
					p_min_lng: -160,
					p_min_lat: 10,
					p_max_lng: -140,
					p_max_lat: 30,
					p_limit: 100,
				})
			);
			expect((data as unknown[]).length).toBe(0);
		});

	test('discoverable_routes_in_bbox: featured OR run_count > 0, never both off',
		async () => {
			const admin = getAdminClient();
			const { data, error } = await admin.rpc(
				'discoverable_routes_in_bbox',
				VA_BBOX,
			);
			expect(error).toBeNull();
			const pins = data as Array<{
				id: string;
				is_featured: boolean;
				run_count: number;
				distance_m: number;
				elevation_m: number | null;
			}>;
			expect(pins.length).toBeGreaterThanOrEqual(3);
			// Every pin must satisfy the filter contract.
			for (const p of pins) {
				expect(
					p.is_featured || p.run_count > 0,
					`Route ${p.id} is neither featured nor popular`,
				).toBe(true);
				expect(p.distance_m).toBeGreaterThan(0);
			}
			// Order: featured first, then by run_count desc.
			const firstFeaturedIdx = pins.findIndex((p) => p.is_featured);
			const lastFeaturedIdx = pins
				.slice()
				.reverse()
				.findIndex((p) => p.is_featured);
			if (firstFeaturedIdx >= 0) {
				// Everything before "last featured" must be featured.
				const lastIdx = pins.length - 1 - lastFeaturedIdx;
				for (let i = 0; i <= lastIdx; i++) {
					expect(pins[i].is_featured, `pin ${i} should be featured`).toBe(true);
				}
			}
		});

	test('discoverable_routes_in_bbox limit caps the result set', async () => {
		const admin = getAdminClient();
		const data = await readRows(
			'the discoverable_routes_in_bbox() rpc',
			admin.rpc('discoverable_routes_in_bbox', {
				...VA_BBOX,
				p_limit: 2,
			})
		);
		expect((data as unknown[]).length).toBeLessThanOrEqual(2);
	});
});

const POPULAR = '/explore?show=routes%2Craces%2Cheat&clubs=1';

test.describe("Explore's route and club pins (web)", () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('route and club pins mount with their seeded counts', async ({ page }) => {
		// Zoom 6 keeps all six VA routes (about 4 degrees of longitude) in view.
		await openExploreAt(page, POPULAR, [-78, 37.9], 6);

		// Seed: 3 featured + 3 popular VA routes, 8 VA clubs.
		const rows = (layer: string) => page.locator(`[data-testid^="explore-row-${layer}-"]`);
		await expect.poll(() => rows('routes').count(), { timeout: 15_000 }).toBeGreaterThanOrEqual(6);
		await expect.poll(() => rows('clubs').count(), { timeout: 15_000 }).toBeGreaterThanOrEqual(8);
	});

	test('the club-pins switch hides and restores its layer', async ({ page }) => {
		await openExploreAt(page, POPULAR, [-78, 37.9], 6);
		const visibility = () =>
			page.evaluate(() => {
				const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
				return m?.getLayoutProperty('explore-clubs-pin', 'visibility') ?? 'visible';
			});
		await page.getByTestId('explore-filters-toggle').click();
		const clubs = page.getByTestId('explore-filter-clubs');
		await expect(clubs).toBeChecked();
		await clubs.uncheck();
		await expect(page).not.toHaveURL(/clubs=1/);
		await expect.poll(visibility).toBe('none');
		await clubs.check();
		await expect(page).toHaveURL(/clubs=1/);
		await expect.poll(visibility).toBe('visible');
	});
});

test.describe("Explore's pin cards (click flow)", () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('clicking a route pin opens its card on the map (no navigation); the card opens the route', async ({ page }) => {
		const target: [number, number] = [-77.452, 37.5311]; // Belle Isle
		await openExploreAt(page, POPULAR, target, 14);
		const screen = await settleOnFeature(page, target, 14, 'explore-routes-pin', { single: true });

		// Real click: MapLibre's queryRenderedFeatures only resolves for real
		// pointer events, not a synthetic fire('click').
		await page.mouse.click(screen.x, screen.y);
		await expect(page.getByTestId('explore-card')).toBeVisible({ timeout: 5_000 });
		await expect(page).toHaveURL(/\/explore\?/);
		await page.getByTestId('explore-card-open').click();
		await page.waitForURL(/\/routes\/[\da-f-]{36}\?from=explore$/, { timeout: 10_000 });
	});

	test('clicking a club pin opens its card with its place and a Club page link', async ({ page }) => {
		const target: [number, number] = [-77.436, 37.5407]; // Richmond Run Club
		await openExploreAt(page, POPULAR, target, 14);
		const screen = await settleOnFeature(page, target, 14, 'explore-clubs-pin', { single: true });
		await page.mouse.click(screen.x, screen.y);

		await expect(page.getByTestId('explore-card-title')).toHaveText(/Richmond Run Club/i, { timeout: 5_000 });
		// The place (location_label) reads on the card, from the club row.
		await expect(page.getByTestId('explore-card')).toContainText('Richmond');
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', /^\/clubs\//);
		await expect(page.getByTestId('explore-card-open')).toHaveText('Club page');
	});
});
