import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import { skipToMain } from '../fixtures/helpers';
import { openExploreAt, settleOnFeature, waitForExploreSettled } from '../fixtures/heatmap';

/**
 * Route-discovery lens (`p_filter` on `discoverable_routes_in_bbox`, added
 * 20261113_001), on Explore's Routes layer (issue #1558; this was the
 * heatmap's filters spec).
 *
 * The routes read switches between lenses so the map reads as a route
 * browser, not one undifferentiated blob:
 *
 *   • popular     — featured OR run_count > 0 (the default).
 *   • featured    — admin-curated only.
 *   • friends     — public routes created by users the caller
 *                   follows (user_follows graph, via auth.uid()).
 *   • hidden_gems — un-run public routes past a >=1km sanity floor.
 *
 * Backend-contract tests assert each lens over seed data + a couple of
 * inserted fixtures (the seed has no un-run or followee-owned public
 * routes). The web tests prove Explore's Filters sheet swaps the lens and
 * the distance, and that the listed routes track the RPC.
 */

const VA_BBOX = {
	p_min_lng: -83.7,
	p_min_lat: 36.5,
	p_max_lng: -75.2,
	p_max_lat: 39.5,
	p_limit: 100,
};

// A remote box clear of every seeded route (seed lat range is
// ~ -38..39, so lat 48 is empty) for the inserted fixtures.
const FIX_BBOX = {
	p_min_lng: 7.5,
	p_min_lat: 47.5,
	p_max_lng: 8.5,
	p_max_lat: 48.5,
	p_limit: 100,
};

type Pin = {
	id: string;
	is_featured: boolean;
	run_count: number;
	distance_m: number;
};

const ROUTES_IN_VIEW = '/explore?show=routes';
const ROUTES_UNDER_TAB = '/explore?show=routes&under=routes';
const UNDER_TAB_HREF = /^\/explore\?show=routes&under=routes/;
/// Virginia, where the seeded routes live, at a zoom that keeps all six
/// (they span ~4° of longitude) inside the map beside the list.
const VA: [number, number] = [-78, 37.9];

const ROUTE_READ = '/rest/v1/rpc/discoverable_routes_in_bbox';

/// The route rows Explore lists for the view.
function routeRows(page: Page) {
	return page.locator('[data-testid^="explore-row-routes-"]');
}

async function routeRowIds(page: Page): Promise<string[]> {
	const ids = await routeRows(page).evaluateAll((els) => els.map((e) => e.getAttribute('data-testid') ?? ''));
	return ids.map((id) => id.replace('explore-row-routes-', ''));
}

/// Change a facet in the open Filters sheet and wait until the routes read
/// it owes has landed; returns the rows that read answered with.
async function setFacet(page: Page, testid: string, value: string): Promise<Pin[]> {
	const read = page.waitForResponse((r) => r.url().includes(ROUTE_READ) && r.status() === 200, {
		timeout: 10_000,
	});
	await page.getByTestId(testid).selectOption(value);
	const rows = (await (await read).json()) as Pin[];
	await waitForExploreSettled(page);
	return rows;
}

/// The largest `point_count` among the route-pin source's clusters.
function maxPointCount(page: Page) {
	return page.evaluate(() => {
		const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
		let mx = 0;
		for (const f of m?.querySourceFeatures('explore-routes') ?? []) {
			const c = Number(f.properties?.point_count ?? 0);
			if (c > mx) mx = c;
		}
		return mx;
	});
}

/// LineString features drawn as the selected item's line.
function selectedLineCount(page: Page) {
	return page.evaluate(() => {
		const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
		if (!m) return -1;
		return m
			.querySourceFeatures('explore-selected-line')
			.filter((f: { geometry?: { type?: string } }) => f.geometry?.type === 'LineString').length;
	});
}

test.describe('discoverable_routes_in_bbox p_filter (backend contract)', () => {
	test('featured lens returns only featured routes, a subset of popular', async () => {
		const admin = getAdminClient();
		const popular = (
			await admin.rpc('discoverable_routes_in_bbox', { ...VA_BBOX, p_filter: 'popular' })
		).data as Pin[];
		const featured = (
			await admin.rpc('discoverable_routes_in_bbox', { ...VA_BBOX, p_filter: 'featured' })
		).data as Pin[];

		expect(featured.length).toBeGreaterThanOrEqual(3);
		for (const p of featured) {
			expect(p.is_featured, `route ${p.id} under featured lens must be featured`).toBe(true);
		}
		// Every featured route is also "popular" (popular = featured OR run_count>0).
		const popularIds = new Set(popular.map((p) => p.id));
		for (const p of featured) expect(popularIds.has(p.id)).toBe(true);
		// Popular is the strictly broader set here (it also has run_count>0 routes).
		expect(popular.length).toBeGreaterThan(featured.length);
	});

	test('hidden_gems lens surfaces un-run routes past the 1km floor, never popular ones', async () => {
		const admin = getAdminClient();
		const gemId = crypto.randomUUID();
		const tinyId = crypto.randomUUID();
		try {
			// A genuine un-run route (>=1km) and a sub-floor scribble.
			// start_point is trigger-derived from waypoints[0], so the
			// fixtures carry real waypoints rather than an explicit point.
			await admin.from('routes').insert([
				{
					id: gemId,
					user_id: USER_A.id,
					name: 'hidden gem fixture',
					distance_m: 5000,
					is_public: true,
					surface: 'trail',
					waypoints: [
						{ lng: 8.0, lat: 48.0 },
						{ lng: 8.01, lat: 48.01 },
					],
				},
				{
					id: tinyId,
					user_id: USER_A.id,
					name: 'sub-floor scribble',
					distance_m: 500,
					is_public: true,
					surface: 'trail',
					waypoints: [
						{ lng: 8.1, lat: 48.1 },
						{ lng: 8.11, lat: 48.11 },
					],
				},
			]);

			const gems = (
				await admin.rpc('discoverable_routes_in_bbox', { ...FIX_BBOX, p_filter: 'hidden_gems' })
			).data as Pin[];
			const gemIds = gems.map((p) => p.id);
			expect(gemIds, 'the >=1km un-run route is a hidden gem').toContain(gemId);
			expect(gemIds, 'the 500m scribble is below the floor').not.toContain(tinyId);
			for (const p of gems) {
				expect(p.is_featured).toBe(false);
				expect(p.run_count).toBe(0);
				expect(p.distance_m).toBeGreaterThanOrEqual(1000);
			}

			// An un-run, non-featured route must NOT appear under popular.
			const popular = (
				await admin.rpc('discoverable_routes_in_bbox', { ...FIX_BBOX, p_filter: 'popular' })
			).data as Pin[];
			expect(popular.map((p) => p.id)).not.toContain(gemId);
		} finally {
			await admin.from('routes').delete().in('id', [gemId, tinyId]);
		}
	});

	test('friends lens shows a followee route, and only with the follower authenticated', async () => {
		const admin = getAdminClient();
		// runner (USER_A) follows alex (USER_B) in the seed; give alex a
		// public, un-run route so it can only surface via the friends lens.
		const friendRouteId = crypto.randomUUID();
		try {
			await admin.from('routes').insert({
				id: friendRouteId,
				user_id: USER_B.id,
				name: "alex's route fixture",
				distance_m: 6000,
				is_public: true,
				surface: 'road',
				waypoints: [
					{ lng: 8.2, lat: 48.2 },
					{ lng: 8.21, lat: 48.21 },
				],
			});

			const runner = await getUserClient({ email: USER_A.email, password: USER_A.password });
			const friends = (
				await runner.rpc('discoverable_routes_in_bbox', { ...FIX_BBOX, p_filter: 'friends' })
			).data as Pin[];
			expect(friends.map((p) => p.id), "runner sees a followee's route").toContain(friendRouteId);

			// run_count 0 + not featured → never under popular.
			const popular = (
				await runner.rpc('discoverable_routes_in_bbox', { ...FIX_BBOX, p_filter: 'popular' })
			).data as Pin[];
			expect(popular.map((p) => p.id)).not.toContain(friendRouteId);

			// Fail-closed: the service-role client has no auth.uid(), so the
			// followee set is empty and the friends lens returns nothing.
			const anonFriends = (
				await admin.rpc('discoverable_routes_in_bbox', { ...FIX_BBOX, p_filter: 'friends' })
			).data as Pin[];
			expect(anonFriends.length, 'no caller identity → no friend routes').toBe(0);
		} finally {
			await admin.from('routes').delete().eq('id', friendRouteId);
		}
	});

	test('distance bands filter to the selected windows in any combination', async () => {
		const admin = getAdminClient();
		const all = (
			await admin.rpc('discoverable_routes_in_bbox', { ...VA_BBOX, p_filter: 'popular' })
		).data as Pin[];

		// Single band: every result falls in [4000, 6000).
		const fiveK = (
			await admin.rpc('discoverable_routes_in_bbox', {
				...VA_BBOX,
				p_filter: 'popular',
				p_dist_min: [4000],
				p_dist_max: [6000],
			})
		).data as Pin[];
		for (const p of fiveK) {
			expect(p.distance_m).toBeGreaterThanOrEqual(4000);
			expect(p.distance_m).toBeLessThan(6000);
		}
		expect(fiveK.length).toBeLessThanOrEqual(all.length);

		// Two bands OR together: the 5k∪10k result is exactly the union of
		// each band taken alone (no double counting, no drops).
		const tenK = (
			await admin.rpc('discoverable_routes_in_bbox', {
				...VA_BBOX,
				p_filter: 'popular',
				p_dist_min: [8000],
				p_dist_max: [12000],
			})
		).data as Pin[];
		const union = (
			await admin.rpc('discoverable_routes_in_bbox', {
				...VA_BBOX,
				p_filter: 'popular',
				p_dist_min: [4000, 8000],
				p_dist_max: [6000, 12000],
			})
		).data as Pin[];
		const expected = new Set([...fiveK, ...tenK].map((p) => p.id));
		expect(new Set(union.map((p) => p.id))).toEqual(expected);

		// Open-ended upper bound (ultra) via a NULL hi.
		const ultra = (
			await admin.rpc('discoverable_routes_in_bbox', {
				...VA_BBOX,
				p_filter: 'popular',
				p_dist_min: [44500],
				p_dist_max: [null],
			})
		).data as Pin[];
		for (const p of ultra) expect(p.distance_m).toBeGreaterThanOrEqual(44500);
	});
});

test.describe('Explore Filters: lens and distance (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the Filters button opens the sheet; the lens swaps the result set', async ({ page }) => {
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);

		// Relationship-based, not a magic number, so adding seed routes in
		// VA doesn't break it: popular has routes.
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const popularN = await routeRows(page).count();

		// The Filters sheet is closed until the button is pressed.
		await expect(page.getByTestId('explore-filters-panel')).toBeHidden();
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filters-panel')).toBeVisible();
		const lens = page.getByTestId('explore-filter-lens');
		await expect(lens).toHaveValue('popular');

		// Featured is a non-default lens (badge = 1) and a subset of popular,
		// so its count is >=1 and never exceeds the popular count.
		await setFacet(page, 'explore-filter-lens', 'featured');
		await expect(lens).toHaveValue('featured');
		await expect(page).toHaveURL(/route_lens=featured/);
		await expect(page.getByTestId('explore-filter-count')).toHaveText('1');
		await expect.poll(() => routeRows(page).count(), { timeout: 6000 }).toBeLessThanOrEqual(popularN);
		expect(await routeRows(page).count()).toBeGreaterThanOrEqual(1);
	});

	test('the distance choice narrows the routes to that band, and Any clears it', async ({ page }) => {
		// Explore offers one distance band at a time (the union of several
		// bands is pinned by the backend contract above).
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await page.getByTestId('explore-filters-toggle').click();

		const short = await setFacet(page, 'explore-filter-distance', 'short');
		await expect(page.getByTestId('explore-filter-count')).toHaveText('1');
		for (const p of short) expect(p.distance_m, `route ${p.id} under 5 km`).toBeLessThan(5000);
		const shortIds = new Set(short.map((p) => p.id));
		for (const id of await routeRowIds(page)) expect(shortIds.has(id), `listed ${id} came from the read`).toBe(true);

		const medium = await setFacet(page, 'explore-filter-distance', 'medium');
		for (const p of medium) {
			expect(p.distance_m).toBeGreaterThanOrEqual(5000);
			expect(p.distance_m).toBeLessThan(10000);
		}
		const mediumIds = new Set(medium.map((p) => p.id));
		for (const id of await routeRowIds(page)) expect(mediumIds.has(id)).toBe(true);

		await setFacet(page, 'explore-filter-distance', 'any');
		await expect(page.getByTestId('explore-filter-count')).toHaveCount(0);
		await expect(page).not.toHaveURL(/distance=/);
	});
});

test.describe('Explore route-pin clustering (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a dense pile of route pins collapses into one cluster bubble', async ({ page }) => {
		const admin = getAdminClient();
		// Four featured (→ visible under the default 'popular' lens)
		// public routes packed within ~50m of (9,49), a spot no seed
		// route touches, so they must cluster into a single bubble.
		const ids = [0, 1, 2, 3].map(() => crypto.randomUUID());
		try {
			await admin.from('routes').insert(
				ids.map((id, i) => ({
					id,
					user_id: USER_A.id,
					name: `cluster fixture ${i}`,
					distance_m: 4000,
					is_public: true,
					is_featured: true,
					surface: 'road',
					waypoints: [
						{ lng: 9.0 + i * 0.0004, lat: 49.0 + i * 0.0004 },
						{ lng: 9.001 + i * 0.0004, lat: 49.001 + i * 0.0004 },
					],
				})),
			);

			await openExploreAt(page, ROUTES_IN_VIEW, [9, 49], 12);

			const hasClusterLayer = await page.evaluate(
				() => !!(window as unknown as { __exploreMap?: any }).__exploreMap?.getLayer('explore-routes-cluster'),
			);
			expect(hasClusterLayer, 'cluster layer must be registered').toBe(true);
			await expect
				.poll(() => maxPointCount(page), { timeout: 5000, message: 'four packed pins form one cluster' })
				.toBeGreaterThanOrEqual(2);
		} finally {
			await admin.from('routes').delete().in('id', ids);
		}
	});
});

test.describe('Explore routes list (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the list mirrors the lens; a row opens its card on the map and the card opens the route', async ({
		page,
	}) => {
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);

		await expect(page.getByTestId('explore-list')).toBeVisible();
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const popularRows = await routeRows(page).count();

		// Featured is a subset → the list narrows (or holds) but stays
		// non-empty. setFacet waits for the featured read to land, so the
		// count below is never read off the still-rendered popular set.
		await page.getByTestId('explore-filters-toggle').click();
		await setFacet(page, 'explore-filter-lens', 'featured');
		await page.getByTestId('explore-filters-done').click();
		await expect.poll(() => routeRows(page).count(), { timeout: 6000 }).toBeLessThanOrEqual(popularRows);
		expect(await routeRows(page).count()).toBeGreaterThanOrEqual(1);

		// A row opens its card over the map — it must NOT navigate, so a
		// mis-tap never yanks the reader off the map.
		const [id] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${id}`).click();
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'selected');
		await expect(page).toHaveURL(/\/explore\?/);

		// A search typed with the card open is written into the address in
		// place, which keeps the card.
		const term = (await page.getByTestId('explore-card-title').innerText()).trim();
		expect(term.length).toBeGreaterThanOrEqual(2);
		const search = page.getByTestId('explore-search');
		await search.fill(term);
		await expect.poll(() => new URL(page.url()).searchParams.get('q'), { timeout: 5_000 }).toBe(term);
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'selected');

		// The card's Open link is the only navigation.
		const open = page.getByTestId('explore-card-open');
		await expect(open).toHaveAttribute('href', `/routes/${id}?from=explore`);
		await open.click();
		await expect(page).toHaveURL(new RegExp(`/routes/${id}\\?from=explore$`));
		const back = page.locator('a.panel-back');
		await expect(back).toContainText('Explore', { timeout: 15_000 });
		await expect(back).toHaveAttribute('href', /^\/explore\?.*route_lens=featured/);

		// The entry behind the route is the Explore it was opened from, so the
		// link goes back to it: the lens, the search and the open card are kept,
		// where a fresh visit to the link's href would drop the card.
		await back.click();
		await expect(page).toHaveURL(/\/explore\?/);
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'selected', { timeout: 15_000 });
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${id}?from=explore`);
		await expect(search).toHaveValue(term);
		expect(new URL(page.url()).searchParams.get('q')).toBe(term);
		expect(new URL(page.url()).searchParams.get('route_lens')).toBe('featured');
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-lens')).toHaveValue('featured');
	});

	test('a route opened from Explore under the Routes tab goes back to it, header and tabs intact', async ({ page }) => {
		await openExploreAt(page, ROUTES_UNDER_TAB, VA, 6);
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);

		const [id] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${id}`).getByRole('button').click();
		const open = page.getByTestId('explore-card-open');
		await expect(open).toHaveAttribute('href', `/routes/${id}?from=explore&under=routes`);
		await open.click();
		await expect(page).toHaveURL(new RegExp(`/routes/${id}\\?from=explore&under=routes$`));
		const back = page.locator('a.panel-back');
		await expect(back).toHaveAttribute('href', UNDER_TAB_HREF, { timeout: 15_000 });
		await expect(back).toContainText('Routes');
		await expect(back).not.toContainText('Explore');

		await page.goBack();
		await expect(page).toHaveURL(/\/explore\?show=routes&under=routes/);
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('routes-view-nav')).toBeVisible();

		// Forward again, and the link still goes back in history: the card the
		// route was opened from is still open, which a fresh visit would close.
		await page.goForward();
		await expect(back).toHaveAttribute('href', UNDER_TAB_HREF, { timeout: 15_000 });
		await back.click();
		await expect(page).toHaveURL(/\/explore\?show=routes&under=routes/);
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('routes-view-nav')).toBeVisible();
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${id}?from=explore&under=routes`, {
			timeout: 15_000,
		});
	});

	test('a route found from the Segments view goes back to Segments, as browser Back does', async ({ page }) => {
		await openExploreAt(page, '/explore?show=routes%2Csegments&under=routes', VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const term = (await routeRows(page).first().locator('.list-card-title').innerText()).trim();
		const search = page.getByTestId('explore-search');
		await search.fill(term);
		await page.getByTestId('explore-results').getByTestId('explore-search-result').first().getByRole('button').click();
		const open = page.getByTestId('explore-card-open');
		await expect(open).toHaveAttribute('href', /^\/routes\/[\da-f-]{36}\?from=explore&under=routes$/);
		await expect(search).toHaveValue('');
		await expect.poll(() => new URL(page.url()).searchParams.get('q')).toBeNull();
		const left = new URL(page.url());
		await open.click();

		const back = page.locator('a.panel-back');
		await expect(back).toHaveAttribute('href', `${left.pathname}${left.search}`, { timeout: 15_000 });
		expect(left.searchParams.get('show')).toContain('segments');
		await expect(back).toContainText('Routes');

		await page.goBack();
		await expect(page).toHaveURL(left.href);
		await page.goForward();
		await expect(back).toHaveAttribute('href', `${left.pathname}${left.search}`, { timeout: 15_000 });
		await back.click();
		await expect(page).toHaveURL(left.href);
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
	});

	test('moving from one route page to another, each back link returns one step', async ({ page }) => {
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(2);
		const [a, b] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${a}`).click();
		await page.getByTestId('explore-card-open').click();
		const back = page.locator('a.panel-back');
		await expect(back).toContainText('Explore', { timeout: 15_000 });
		const exploreHref = await back.getAttribute('href');

		// Any link to another route, the way a route link in a page is followed.
		await page.locator('.stats-panel').evaluate((panel, href) => {
			const link = document.createElement('a');
			link.href = href;
			link.textContent = 'Another route';
			link.dataset.testid = 'other-route';
			panel.prepend(link);
		}, `/routes/${b}`);
		await page.getByTestId('other-route').click();
		await expect(page).toHaveURL(new RegExp(`/routes/${b}$`));
		await expect(back).toHaveAttribute('href', `/routes/${a}?from=explore`, { timeout: 15_000 });
		await expect(back).toHaveAccessibleName(/Back$/);

		// A reload keeps the link, and so does a trip to the roadbook.
		await page.reload();
		await expect(back).toHaveAttribute('href', `/routes/${a}?from=explore`, { timeout: 15_000 });
		await page.goto(`/routes/${a}?from=explore`);
		await expect(back).toHaveAttribute('href', ROUTES_IN_VIEW, { timeout: 15_000 });
		await page.goBack();
		await expect(back).toHaveAttribute('href', `/routes/${a}?from=explore`, { timeout: 15_000 });

		await back.click();
		await expect(page).toHaveURL(new RegExp(`/routes/${a}\\?from=explore$`));
		await expect(back).toHaveAttribute('href', exploreHref!, { timeout: 15_000 });
		await back.click();
		await expect(page).toHaveURL(/\/explore\?/);
	});

	test('a trip to the roadbook and back leaves the route page\'s back link as it was', async ({ page }) => {
		await openExploreAt(page, ROUTES_UNDER_TAB, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const [id] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${id}`).getByRole('button').click();
		await page.getByTestId('explore-card-open').click();
		const back = page.locator('a.panel-back');
		await expect(back).toHaveAttribute('href', UNDER_TAB_HREF, { timeout: 15_000 });

		await page.evaluate((href) => {
			const link = document.createElement('a');
			link.href = href;
			link.textContent = 'Roadbook';
			link.dataset.testid = 'to-roadbook';
			document.querySelector('.stats-panel')!.prepend(link);
		}, `/routes/${id}/roadbook`);
		await page.getByTestId('to-roadbook').click();
		await page.locator('.rb-header a.back').click();
		await expect(page).toHaveURL(new RegExp(`/routes/${id}\\?from=explore&under=routes$`));
		await expect(back).toHaveAttribute('href', UNDER_TAB_HREF, { timeout: 15_000 });
		await back.click();
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
	});

	test('one press of the back link leaves the page, past the skip link and in-page anchors', async ({ page }) => {
		const follow = async (within: string, href: string) => {
			await page.locator(within).evaluate((el, to) => {
				document.querySelector('[data-testid="injected-link"]')?.remove();
				const link = document.createElement('a');
				link.href = to;
				link.textContent = 'Injected';
				link.dataset.testid = 'injected-link';
				el.prepend(link);
			}, href);
			await page.getByTestId('injected-link').click();
		};
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const [id] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${id}`).click();
		await page.getByTestId('explore-card-open').click();
		const back = page.locator('a.panel-back');
		await expect(back).toContainText('Explore', { timeout: 15_000 });
		const exploreHref = (await back.getAttribute('href'))!;

		// Two anchors with the browser's Back between them, then a reload.
		await skipToMain(page);
		await follow('.stats-panel', `/routes/${id}?from=explore#elsewhere`);
		await expect(page).toHaveURL(/#elsewhere$/);
		await page.goBack();
		await expect(page).toHaveURL(/#main-content$/);
		await page.reload();
		await expect(back).toHaveAttribute('href', exploreHref, { timeout: 15_000 });

		// The roadbook's link to its route does the same from its own page.
		await follow('.stats-panel', `/routes/${id}/roadbook`);
		const toRoute = page.locator('.rb-header a.back');
		await expect(toRoute).toBeVisible({ timeout: 15_000 });
		await skipToMain(page);
		await toRoute.click();
		await expect(page).toHaveURL(new RegExp(`/routes/${id}\\?from=explore#main-content$`));

		await expect(back).toHaveAttribute('href', exploreHref, { timeout: 15_000 });
		await back.click();
		await expect(page).toHaveURL(/\/explore\?/);
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'selected');
	});

	test('the open card closes on one press after the skip link', async ({ page }) => {
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const [id] = await routeRowIds(page);
		await page.getByTestId(`explore-row-routes-${id}`).click();
		const sheet = page.getByTestId('explore-sheet');
		await expect(sheet).toHaveAttribute('data-state', 'selected');
		await skipToMain(page);
		await page.getByTestId('explore-card-close').click();
		await expect(sheet).not.toHaveAttribute('data-state', 'selected');
	});

	test('a route opened cold keeps a plain back link, which opens the Explore view fresh', async ({ page }) => {
		await openExploreAt(page, ROUTES_UNDER_TAB, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const [id] = await routeRowIds(page);

		// A tab of its own: there is no entry behind the route to go back to.
		const cold = await page.context().newPage();
		await cold.goto(`/routes/${id}?from=explore&under=routes`);
		const back = cold.locator('a.panel-back');
		await expect(back).toHaveAttribute('href', ROUTES_UNDER_TAB, { timeout: 15_000 });
		await expect(back).toContainText('Routes');
		await back.click();
		await expect(cold).toHaveURL(/\/explore\?show=routes&under=routes$/);
		await expect(cold.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });
		await expect(cold.getByTestId('explore-card-open')).toHaveCount(0);
	});

	test('a hand-edited from or under on a route link never leaves the three back links', async ({ page }) => {
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		const [id] = await routeRowIds(page);
		const back = page.locator('a.panel-back');

		await page.goto(`/routes/${id}?from=${encodeURIComponent('https://example.com/')}&under=routes`);
		await expect(back).toHaveAttribute('href', '/routes', { timeout: 15_000 });

		await page.goto(`/routes/${id}?from=explore&under=${encodeURIComponent('//example.com')}`);
		await expect(back).toHaveAttribute('href', ROUTES_IN_VIEW, { timeout: 15_000 });
	});

	test("selecting a route draws its line on the map; closing the card clears it", async ({ page }) => {
		// Explore draws a line only for the selected route (no hover
		// preview): nothing until a route is chosen, its line while its card
		// is open, nothing again once the card closes.
		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		await expect.poll(() => routeRows(page).count(), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);
		expect(await selectedLineCount(page)).toBe(0);

		await routeRows(page).first().click();
		await expect(page.getByTestId('explore-card-title')).toBeVisible();
		await expect.poll(() => selectedLineCount(page), { timeout: 10_000 }).toBeGreaterThanOrEqual(1);

		await page.getByTestId('explore-card-close').click();
		await expect(page.getByTestId('explore-sheet')).not.toHaveAttribute('data-state', 'selected');
		await expect.poll(() => selectedLineCount(page), { timeout: 5000 }).toBe(0);
	});
});

test.describe('Discovery scenario testbed (Denver seed)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const DENVER = {
		p_min_lng: -105.12,
		p_min_lat: 39.64,
		p_max_lng: -104.94,
		p_max_lat: 39.78,
		p_limit: 100,
	};

	test('friends lens surfaces a followee-owned seed route; popular hides it', async () => {
		const runner = await getUserClient({ email: USER_A.email, password: USER_A.password });
		const friends = (
			await runner.rpc('discoverable_routes_in_bbox', { ...DENVER, p_filter: 'friends' })
		).data as Array<{ name: string }>;
		// Alex (a runner-followee) owns this un-run route — friends-only.
		expect(friends.map((r) => r.name)).toContain("Alex's Confluence Loop");
		const popular = (
			await runner.rpc('discoverable_routes_in_bbox', { ...DENVER, p_filter: 'popular' })
		).data as Array<{ name: string }>;
		expect(popular.map((r) => r.name)).not.toContain("Alex's Confluence Loop");
	});

	test('routes sharing an exact start collapse into one cluster bubble', async ({ page }) => {
		// Group A: three Wash Park routes share the identical start coord.
		await openExploreAt(page, ROUTES_IN_VIEW, [-105.0, 39.74], 13);
		await expect.poll(() => maxPointCount(page), { timeout: 5000 }).toBeGreaterThanOrEqual(3);
	});
});

test.describe('Explore compute hygiene (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	function heatPointCount(page: Page) {
		return page.evaluate(() => {
			const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
			if (!m) return -1;
			return m.querySourceFeatures('explore-heat').length;
		});
	}

	test('heat density is opt-in: not fetched until the layer is on', async ({ page }) => {
		const heatReads: string[] = [];
		page.on('request', (r) => {
			if (r.url().includes('/rest/v1/rpc/heatmap_points_in_bbox')) heatReads.push(r.url());
		});
		// Belle Isle (Richmond) at street zoom — a route runs right here, so
		// the heat densifies into the viewport once it's on.
		await openExploreAt(page, '/explore', [-77.45, 37.53], 13);

		// Default layers: Heat is off → the points are never fetched, so the
		// source is empty (no wasted server densification per pan).
		expect(heatReads).toHaveLength(0);
		expect(await heatPointCount(page)).toBe(0);

		// Turn Heat on in the Filters sheet → the points fetch on demand.
		await page.getByTestId('explore-filters-toggle').click();
		const heat = page.getByTestId('explore-layer-heat');
		await expect(heat).not.toBeChecked();
		await heat.check();
		await expect.poll(() => heatReads.length, { timeout: 6000 }).toBeGreaterThan(0);
		await expect.poll(() => heatPointCount(page), { timeout: 6000 }).toBeGreaterThan(0);
	});
});

test.describe('Explore overlapping route pins (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('tapping an overlapping-start cluster lists its routes; picking one opens its card', async ({ page }) => {
		// Wash Park (Denver seed): 3 routes share the EXACT same start, so
		// they always cluster and can't be zoomed apart — the "Which one?"
		// list is the only way to reach them.
		await openExploreAt(page, ROUTES_IN_VIEW, [-105.0, 39.74], 13);
		const screen = await settleOnFeature(page, [-105.0, 39.74], 13, 'explore-routes-cluster');

		await page.mouse.click(screen.x, screen.y);
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'selected');
		const picks = page.locator('[data-testid^="explore-pick-routes-"]');
		await expect.poll(() => picks.count(), { timeout: 5000 }).toBeGreaterThanOrEqual(3);

		// Picking a row opens that route's card, whose Open link names it; the
		// pick itself never navigates.
		const testid = (await picks.first().getAttribute('data-testid')) ?? '';
		const id = testid.replace('explore-pick-routes-', '');
		await picks.first().click();
		await expect(page.getByTestId('explore-card-title')).toBeVisible();
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${id}?from=explore`);
		await expect(page).toHaveURL(/\/explore\?/);
	});

	test('zoomed past clustering, overlapping pins still list (no arbitrary pick)', async ({ page }) => {
		// Zoom 16 is past clusterMaxZoom (14), so the 3 Wash Park routes
		// that share an exact start are un-clustered, overlapping leaf pins.
		// A tap must list them, not open one arbitrary route.
		await openExploreAt(page, ROUTES_IN_VIEW, [-105.0, 39.74], 16);
		const screen = await settleOnFeature(page, [-105.0, 39.74], 16, 'explore-routes-pin');

		await page.mouse.click(screen.x, screen.y);
		await expect(page.locator('[data-testid^="explore-pick-routes-"]')).toHaveCount(3, { timeout: 5000 });
		await expect(page.getByTestId('explore-card-title')).toHaveCount(0);
	});
});

// Issue #1374 FS-10: a failed routes read showed "No routes here yet", so the
// runner panned and changed filters over a map that never loaded.
test.describe('Explore — a failed routes read', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('says the read failed with Try again, not that there are no routes', async ({ page }) => {
		let fail = true;
		await page.route('**/rest/v1/rpc/discoverable_routes_in_bbox*', async (route) => {
			if (!fail) {
				await route.continue();
				return;
			}
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated discovery failure' }),
			});
		});

		await openExploreAt(page, ROUTES_IN_VIEW, VA, 6);
		const error = page.getByTestId('explore-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'error');
		await expect(page.getByTestId('explore-empty')).toHaveCount(0);

		// Try again issues a fresh read, and a read that fails again is
		// reported again.
		const retried = page.waitForRequest((req) => req.url().includes(ROUTE_READ));
		await error.getByRole('button', { name: 'Try again' }).click();
		await retried;
		await expect(error).toBeVisible();

		// Once reads succeed the error goes. A settle read may land first and
		// unmount the button, so the click is dispatched in the page rather
		// than through a locator that would wait for a button already gone.
		fail = false;
		await page.evaluate(() =>
			(document.querySelector('[data-testid="explore-error"] button') as HTMLButtonElement | null)?.click(),
		);
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('a failed reload after a good read says so, and Try again brings the routes back', async ({ page }) => {
		let fail = false;
		await page.route('**/rest/v1/rpc/discoverable_routes_in_bbox*', async (route) => {
			if (fail) {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated discovery failure' }),
				});
				return;
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{
						id: '00000000-0000-4000-8000-0000000fa110',
						name: 'Stale-list loop',
						slug: null,
						is_featured: false,
						distance_m: 5000,
						elevation_m: null,
						surface: 'road',
						run_count: 0,
						lng: 0,
						lat: 0,
						is_official: false,
					},
				]),
			});
		});

		await openExploreAt(page, ROUTES_IN_VIEW, [0, 0], 12);
		const list = page.getByTestId('explore-list');
		await expect(list.getByText('Stale-list loop')).toBeVisible({ timeout: 10_000 });

		fail = true;
		await page.getByTestId('explore-filters-toggle').click();
		await page.getByTestId('explore-filter-lens').selectOption('official');
		const error = page.getByTestId('explore-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await waitForExploreSettled(page);

		fail = false;
		await page.getByTestId('explore-filters-done').click();
		const retried = page.waitForRequest((req) => req.url().includes(ROUTE_READ));
		await error.getByRole('button', { name: 'Try again' }).click();
		await retried;
		await expect(error).toHaveCount(0, { timeout: 10_000 });
		await expect(list.getByText('Stale-list loop')).toBeVisible();
		await expect(page.getByTestId('explore-peek')).toBeFocused();
	});
});
