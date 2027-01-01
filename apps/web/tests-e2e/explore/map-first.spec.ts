import { expect, test } from '../fixtures/test';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';
import { expectStackSeat } from '../fixtures/map-seat';
import { openExploreAt, settleOnFeature } from '../fixtures/heatmap';

/**
 * Explore's Routes layer at phone width (issue #1558; this was Routes →
 * Explore, decisions § 2611): a tapped pin opens a card with the whole name
 * and the Official line, the sheet opens the routes in view as a list
 * (`?view=list`), a row there opens its card, back closes the card, and back
 * again leaves the list for the map.
 *
 * The routes in view and the selected line are stubbed, so the flow does not
 * depend on what the seed happens to have near the camera.
 */

const START: [number, number] = [-104.99, 39.74];
const LONG_NAME = 'Cherry Creek Trail out-and-back to Confluence Park and the long way home';

const PINS = [
	{
		id: '00000000-0000-4000-8000-00000000e001',
		name: LONG_NAME,
		slug: null,
		is_featured: false,
		distance_m: 12500,
		elevation_m: 80,
		surface: 'trail',
		run_count: 9,
		lng: START[0],
		lat: START[1],
		is_official: true,
	},
	{
		id: '00000000-0000-4000-8000-00000000e002',
		name: 'Wash Park Loop',
		slug: null,
		is_featured: false,
		distance_m: 4200,
		elevation_m: 12,
		surface: 'road',
		run_count: 2,
		// Inside the opening camera: at zoom 13 the phone's map is about
		// 0.027 deg of longitude wide beside the sidebar rail.
		lng: START[0] + 0.008,
		lat: START[1] - 0.006,
		is_official: false,
	},
];

test.describe('Explore routes — map first at phone width', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('tap a pin for its card, open the list, pick a route, and back returns to the map', async ({
		page,
		mockRoute,
	}) => {
		await mockRoute(page, '**/rest/v1/rpc/discoverable_routes_in_bbox', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(PINS) }),
		);
		await mockRoute(page, /\/rest\/v1\/rpc\/clip_route_for_viewer/, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{ lat: START[1], lng: START[0] },
					{ lat: START[1] + 0.01, lng: START[0] + 0.01 },
				]),
			}),
		);

		await openExploreAt(page, '/explore?show=routes', START, 13);
		await expect(page.getByTestId('explore-count')).toHaveText('2 in view', { timeout: 15_000 });

		const pin = await settleOnFeature(page, START, 13, 'explore-routes-pin', { single: true });
		await page.mouse.click(pin.x, pin.y);
		const card = page.getByTestId('explore-card');
		await expect(card).toBeVisible();
		await expect(page.getByTestId('explore-card-title')).toHaveText(LONG_NAME);
		await expect(page.getByTestId('explore-card-official')).toHaveText(/Official course/);
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${PINS[0].id}?from=explore`);

		await page.getByTestId('explore-card-close').click();
		await expect(card).toHaveCount(0);

		await page.getByTestId('explore-sheet-toggle').click();
		await expect(page).toHaveURL(/view=list/);
		const rows = page.getByTestId('explore-list').locator('[data-testid^="explore-row-routes-"]');
		await expect(rows).toHaveCount(2);

		await page.getByTestId(`explore-row-routes-${PINS[1].id}`).click();
		await expect(page.getByTestId('explore-card-title')).toHaveText('Wash Park Loop');
		await page.goBack();
		await expect(card).toHaveCount(0);
		await expect(page).toHaveURL(/view=list/);
		await page.goBack();
		await expect(page).not.toHaveURL(/view=list/);
		await expect(page.getByTestId('explore-peek')).toBeVisible();
	});

	test('a filter changed while a card is open is kept when the card closes', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/discoverable_routes_in_bbox', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(PINS) }),
		);
		await openExploreAt(page, '/explore?show=routes&view=list', START, 13);
		await page.getByTestId(`explore-row-routes-${PINS[0].id}`).click({ timeout: 15_000 });
		const card = page.getByTestId('explore-card');
		await expect(card).toBeVisible();

		await page.getByTestId('explore-filters-toggle').click();
		await page.getByTestId('explore-filter-distance').selectOption('long');
		await expect(page).toHaveURL(/distance=long/);
		await page.getByTestId('explore-filters-done').click();

		await page.getByTestId('explore-card-close').click();
		await expect(card).toHaveCount(0);
		await expect(page).toHaveURL(/distance=long/);
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-distance')).toHaveValue('long');
	});

	test("My routes' view menu opens Explore with Routes on", async ({ page }) => {
		await page.goto('/routes');
		await page.getByTestId('routes-view-menu-button').click();
		await expect(page.getByTestId('routes-view-menu-routes')).toHaveAttribute('href', '/explore?show=routes');
		await page.getByTestId('routes-view-menu-routes').click();
		await expect(page).toHaveURL(/\/explore\?show=routes$/);
		await expect(page.getByTestId('explore-summary')).toHaveText('Routes', { timeout: 15_000 });
		const controls = page.getByTestId('explore-controls');
		await expect(controls.getByTestId('explore-zoom-in')).toBeVisible({ timeout: 10_000 });
		await expectStackSeat(controls, { sheet: page.getByTestId('explore-sheet') });
	});

	test('an empty view says so in the sheet and offers to build a route there', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/discoverable_routes_in_bbox', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
		);
		await mockRoute(page, '**/rest/v1/rpc/explore_nearest', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
		);
		const nearest = page.waitForResponse('**/rest/v1/rpc/explore_nearest');
		await openExploreAt(page, '/explore?show=routes', START, 13);
		await nearest;
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-count')).toHaveText('0 in view');
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
	});
});

/**
 * Explore's Segments layer reads the catalogue as walked previews, not full
 * lines (decisions § 2728): each row carries its stored 60-point `preview`,
 * which places the pin and draws the selected line; the detail page reads its
 * own segment whole. A planted segment with a 150-point line is found by
 * search on the map, listed, opened as a card, and its page read whole. The
 * crash net in `fixtures/test` fails the test on any uncaught page error.
 */
test.describe('Explore segments — over walked previews at phone width', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('a catalogue segment is found, listed, carded, and opened with its full line', async ({ page }) => {
		const admin = getAdminClient();
		const token = `e2eprev${Date.now().toString(36)}`;
		const name = `Preview ridge ${token}`;
		const waypoints = Array.from({ length: 150 }, (_, i) => ({
			lat: 46.5 + i * 0.0002,
			lng: 11.35 + (i % 2) * 0.0003,
		}));
		let id = '';

		const summaryBodies: unknown[][] = [];
		page.on('response', async (res) => {
			const url = new URL(res.url());
			if (!url.pathname.endsWith('/rest/v1/global_segments') || url.searchParams.has('id')) return;
			if (res.request().method() !== 'GET' || !res.ok()) return;
			try {
				summaryBodies.push((await res.json()) as unknown[]);
			} catch {
				// A body dropped by a navigation is no row; the poll below still
				// needs the read that carried the planted segment.
			}
		});

		try {
			const { data, error } = await admin
				.from('global_segments')
				.insert({
					name,
					waypoints,
					distance_m: 3300,
					elevation_m: 40,
					surface: 'trail',
					region: `Dolomites ${token}, IT`,
					country_code: 'IT',
				})
				.select('id')
				.single();
			if (error) throw error;
			id = (data as { id: string }).id;

			const catalogue = page.waitForRequest((req) => {
				const url = new URL(req.url());
				return url.pathname.endsWith('/rest/v1/global_segments') && !url.searchParams.has('id');
			});
			await openExploreAt(page, `/explore?show=segments&q=${token}&view=list`, [11.35, 46.5], 13);
			const select = new URL((await catalogue).url()).searchParams.get('select') ?? '';
			expect(select.split(',').map((c) => c.trim())).toContain('preview');
			expect(select).not.toMatch(/waypoints|\*/);

			type SummaryRow = { id?: string; preview?: { line?: unknown[] } | null };
			const summaryRow = () => summaryBodies.flat().find((r) => (r as SummaryRow).id === id) as SummaryRow | undefined;
			await expect.poll(() => summaryRow() !== undefined, { timeout: 10_000 }).toBe(true);
			const row = summaryRow()!;
			expect(row).not.toHaveProperty('waypoints');
			const previewPoints = row.preview?.line?.length ?? 0;
			expect(previewPoints).toBeGreaterThan(1);
			expect(previewPoints).toBeLessThanOrEqual(60);

			const listed = page.getByTestId(`explore-row-segments-${id}`);
			await expect(listed).toBeVisible({ timeout: 15_000 });
			await listed.click();
			await expect(page.getByTestId('explore-card-title')).toHaveText(name);

			const detail = page.waitForResponse((res) => {
				const url = new URL(res.url());
				return url.pathname.endsWith('/rest/v1/global_segments') && url.searchParams.get('id') === `eq.${id}`;
			});
			await page.getByTestId('explore-card-open').click();
			await page.waitForURL(`**/segments/${id}`);
			const whole = (await (await detail).json()) as { waypoints?: unknown[] } | { waypoints?: unknown[] }[];
			const segment = Array.isArray(whole) ? whole[0] : whole;
			expect(segment.waypoints).toHaveLength(150);
			await expect(page.locator('h1', { hasText: name })).toBeVisible({ timeout: 10_000 });
		} finally {
			if (id) {
				try {
					await admin.from('global_segments').delete().eq('id', id);
				} catch {
					// Best-effort teardown: a failure here must not mask the assertion
					// that already failed above.
				}
			}
		}
	});
});
