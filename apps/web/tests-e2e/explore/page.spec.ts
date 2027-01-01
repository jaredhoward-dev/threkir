import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { expectStackSeat } from '../fixtures/map-seat';
import { expectFilled, expectHeadingRowAboveMap, expectOnlyStackOverMap } from '../fixtures/map-page-rules';
import { insertEvent } from '../fixtures/simulate';

/**
 * Explore (issue #1558) is one map with layers on the shared MapBrowsePage
 * template: the layer switches live in Filters under "Show on the map", the
 * search bar names the layers that are on, the Filters badge counts only the
 * facets, a park is a park marker whose tap opens its card (back closes it)
 * and whose card opens its page, and every-layer-off and an empty view are
 * notes in the sheet, never cards over the map.
 *
 * One park with one course is planted (service role) under a unique tag at
 * (36.45, -79.65), which no seed row or other spec uses, and removed after.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 36.45;
const LNG = -79.65;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-explore-park-${TAG}`;
const PARK_NAME = `E2E Explore State Park ${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;

let parkId: string | null = null;
let segmentId: string | null = null;
let courseId: string | null = null;

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: PARK_NAME,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			centroid_lat: LAT,
			centroid_lng: LNG,
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	const seg = await admin
		.from('global_segments')
		.insert({
			name: `Explore Loop ${TAG}`,
			waypoints: [
				{ lat: LAT, lng: LNG },
				{ lat: LAT + 800 / M_PER_DEG_LAT, lng: LNG },
				{ lat: LAT + 800 / M_PER_DEG_LAT, lng: LNG + 0.005 },
				{ lat: LAT, lng: LNG },
			],
			distance_m: 2_400,
			elevation_m: 20,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (seg.error) throw seg.error;
	segmentId = seg.data.id;
	const course = await admin
		.from('park_courses')
		.insert({
			park_id: parkId,
			global_segment_id: segmentId,
			slug: 'loop',
			course_shape: 'loop',
			geometry_source: 'osm',
			checkpoints: [],
		})
		.select('id')
		.single();
	if (course.error) throw course.error;
	courseId = course.data.id;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
});

test.describe('Explore on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test('the layers are switches in Filters; the search bar names them and the badge counts only the facets', async ({
		page,
	}) => {
		await page.goto('/explore?show=parks');
		const summary = page.getByTestId('explore-summary');
		await expect(summary).toHaveText('Park courses', { timeout: 10_000 });
		await expect(page.getByTestId('explore-filter-count')).toHaveCount(0);

		await page.getByTestId('explore-filters-toggle').click();
		const panel = page.getByTestId('explore-filters-panel');
		await expect(panel.getByRole('heading', { name: 'Show on the map' })).toBeVisible();
		const routes = page.getByTestId('explore-layer-routes');
		await expect(routes).not.toBeChecked();
		await expect(page.getByTestId('explore-layer-parks')).toBeChecked();
		await routes.check();
		await expect(summary).toHaveText('Routes · Park courses');
		// Routes and Park courses are the defaults, so the plain URL holds them.
		await expect(page).toHaveURL(/\/explore$/);
		await page.getByTestId('explore-layer-races').check();
		await expect(summary).toHaveText('Routes · Park courses · Races');
		await expect(page).toHaveURL(/\/explore\?show=routes%2Cparks%2Craces$/);
		// Layers never count on the badge; a facet does.
		await expect(page.getByTestId('explore-filter-count')).toHaveCount(0);
		await page.getByTestId('explore-filter-surface').selectOption('trail');
		await expect(page.getByTestId('explore-filter-count')).toHaveText('1');
		await expect(page).toHaveURL(/surface=trail/);
		await page.getByTestId('explore-filters-done').click();

		// The URL is the state: a reload reopens the same map.
		await page.reload();
		await expect(summary).toHaveText('Routes · Park courses · Races', { timeout: 10_000 });
		await expect(page.getByTestId('explore-filter-count')).toHaveText('1');
	});

	test('a park pin opens its card, back closes the card, and the card opens the park', async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		await expect(page.getByTestId('explore-map-consent')).toHaveCount(0);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await expect(pin).toHaveCount(1, { timeout: 15_000 });
		await pin.click();
		const sheet = page.getByTestId('explore-sheet');
		await expect(sheet).toHaveAttribute('data-state', 'selected');
		await expect(page.getByTestId('explore-card-title')).toHaveText(PARK_NAME);
		await expect(page).toHaveURL(/\/explore\?/);
		// Issue #1631 rules 3, 4 and 6 on the picked card.
		await expectOnlyStackOverMap(page.getByTestId('explore-controls'), { allow: ['.map-search-bar', '[data-testid="explore-sheet"]'] });
		await expectFilled(page, [/Park page/], 'a picked park');
		await expect(sheet.locator('.btn:visible')).toHaveCount(2);
		await expect(page.getByTestId('explore-card-title').locator('xpath=ancestor-or-self::a')).toHaveAttribute('href', PARK_PATH);

		await page.goBack();
		await expect(sheet).not.toHaveAttribute('data-state', 'selected');
		await expect(page).toHaveURL(/\/explore\?/);

		await pin.click();
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', PARK_PATH);
		await page.getByTestId('explore-card-open').click();
		await page.waitForURL(`**${PARK_PATH}`);
	});

	test('the stack sits 1rem in from the end edge, above the credit and the sheet, and the sheet ends inside the screen (issue #1631)', async ({ context, page }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: '36.45,-79.65,10' } });
		await page.goto('/explore?show=parks');
		const controls = page.getByTestId('explore-controls');
		await expect(controls.getByTestId('explore-zoom-in')).toBeVisible({ timeout: 10_000 });
		await expectStackSeat(controls, { sheet: page.getByTestId('explore-sheet') });
		await expectHeadingRowAboveMap(page.locator('.maplibregl-map').first());
	});

	test('zoom + and − sit with the locate button in one stack, and each changes the zoom by a step', async ({ context, page }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: '36.45,-79.65,10' } });
		await page.goto('/explore?show=parks');
		const controls = page.getByTestId('explore-controls');
		await expect(controls.getByRole('button', { name: 'Zoom in' })).toBeVisible({ timeout: 10_000 });
		await expect(controls.getByRole('button', { name: 'Zoom out' })).toBeVisible();
		await expect(controls.getByTestId('explore-locate')).toBeVisible();
		const kept = () => page.evaluate(() => Number((localStorage.getItem('explore_map_last_view') ?? '').split(',')[2]));
		await page.getByTestId('explore-zoom-in').click();
		await expect.poll(kept, { timeout: 5_000 }).toBeCloseTo(11, 1);
		await page.getByTestId('explore-zoom-out').click();
		await page.getByTestId('explore-zoom-out').click();
		await expect.poll(kept, { timeout: 5_000 }).toBeCloseTo(9, 1);
	});

	test('locate leaves the dot with its accuracy ring in metres, resized on zoom (decisions § 2978)', async ({ context, page }) => {
		await context.grantPermissions(['geolocation']);
		await context.setGeolocation({ latitude: LAT, longitude: LNG, accuracy: 500 });
		await setStorageOnLoad(context, { local: { explore_map_last_view: `${LAT},${LNG},10` } });
		await page.goto('/explore?show=parks');
		const map = page.getByTestId('explore-map');
		await expect(page.getByTestId('explore-locate')).toBeVisible({ timeout: 10_000 });
		await expect(map.getByTestId('map-reader-place')).toHaveCount(0);

		await page.getByTestId('explore-locate').click();
		await expect(map.getByTestId('map-reader-place')).toBeVisible({ timeout: 10_000 });
		const ring = map.getByTestId('map-reader-place-ring');
		const width = () => ring.evaluate((el) => el.getBoundingClientRect().width);
		// 500 m across 1000 m at zoom 12 (LOCATE_ZOOM) and 36.45 degrees north
		// is about 65 px; the flight there settles first.
		await expect.poll(width, { timeout: 10_000 }).toBeGreaterThan(55);
		await expect.poll(width, { timeout: 10_000 }).toBeLessThan(75);
		const before = await width();
		await page.getByTestId('explore-zoom-in').click();
		await expect.poll(width, { timeout: 5_000 }).toBeGreaterThan(before * 1.8);
	});

	test('a search the link carries opens the map on what it names, over the kept view (decisions § 2971)', async ({ context, page }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		await expect(page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME })).toHaveCount(1, { timeout: 15_000 });
		await expect(page.getByTestId('explore-sheet')).not.toHaveAttribute('data-state', 'empty');
		await expect(page.getByTestId('explore-count')).toHaveText('1 in view');
	});

	test('every layer off is a note in the sheet with a way back', async ({ page }) => {
		await page.goto('/explore?show=none');
		await expect(page.getByTestId('explore-summary')).toHaveText('Nothing shown', { timeout: 10_000 });
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'nothing');
		await page.getByTestId('explore-reset-layers').click();
		await expect(page.getByTestId('explore-peek')).toBeFocused();
		await expect(page).toHaveURL(/\/explore$/);
		await expect(page.getByTestId('explore-summary')).toHaveText('Routes · Park courses');
	});

	test('an empty view says so in the sheet and offers the closest park', async ({ context, page }) => {
		// Open over the open Atlantic, where nothing is planted.
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
		await page.goto('/explore?show=parks');
		const sheet = page.getByTestId('explore-sheet');
		await expect(sheet).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		// A search typed here narrows in place: the map stays where it is.
		await page.getByTestId('explore-search').fill(TAG);
		await expect(page.getByTestId('explore-closest')).toContainText(PARK_NAME, { timeout: 10_000 });
		// Notes are sheet content: nothing floats over the map's middle.
		await expect(page.getByTestId('explore').locator('.map-pane [role="alert"]')).toHaveCount(0);
	});
});

const ROUTE_ID = '00000000-0000-4000-8000-0000000e1001';
const ROUTE_ROW = {
	id: ROUTE_ID,
	name: `Explore Search Loop ${TAG}`,
	slug: null,
	is_featured: false,
	distance_m: 6200,
	elevation_m: 40,
	surface: 'trail',
	run_count: 4,
	lng: LNG + 0.01,
	lat: LAT + 0.01,
	is_official: false,
};

test.describe('Explore does what the old map pages did', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test.beforeEach(async ({ context }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: `${LAT},${LNG},12` } });
	});

	test('the routes read sends the lens and the distance to the server', async ({ page, mockRoute }) => {
		const bodies: Record<string, unknown>[] = [];
		await mockRoute(page, '**/rest/v1/rpc/discoverable_routes_in_bbox*', async (route) => {
			bodies.push(route.request().postDataJSON() as Record<string, unknown>);
			await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
		});
		await page.goto('/explore?show=routes&route_lens=featured&distance=medium');
		await expect.poll(() => bodies.length, { timeout: 15_000 }).toBeGreaterThan(0);
		const last = bodies[bodies.length - 1];
		expect(last.p_filter).toBe('featured');
		expect(last.p_limit).toBe(100);
		expect(Array.isArray(last.p_dist_min)).toBe(true);
		expect(Array.isArray(last.p_dist_max)).toBe(true);
		// The lens narrows, so it counts on the badge with the distance.
		await expect(page.getByTestId('explore-filter-count')).toHaveText('2');
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-lens')).toHaveValue('featured');
	});

	test('a full routes read reads as 100+', async ({ page }) => {
		const rows = Array.from({ length: 100 }, (_, i) => ({
			...ROUTE_ROW,
			id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
			name: `Capped ${i}`,
			lng: LNG + (i % 10) * 0.001,
			lat: LAT + Math.floor(i / 10) * 0.001,
		}));
		await page.route('**/rest/v1/rpc/discoverable_routes_in_bbox*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(rows) }),
		);
		await page.goto('/explore?show=routes');
		await expect(page.getByTestId('explore-count')).toHaveText('100+ in view', { timeout: 15_000 });
	});

	test('search finds a route anywhere, flies to it, and its card saves it', async ({ page, mockRoute }) => {
		await page.route('**/rest/v1/public_routes*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([{ ...ROUTE_ROW, user_id: null, description: null, tags: [], created_at: new Date().toISOString() }]),
			}),
		);
		await page.route(/\/rest\/v1\/rpc\/clip_route_for_viewer/, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{ lat: ROUTE_ROW.lat, lng: ROUTE_ROW.lng },
					{ lat: ROUTE_ROW.lat + 0.01, lng: ROUTE_ROW.lng + 0.01 },
				]),
			}),
		);
		let saved = false;
		await mockRoute(page, '**/rest/v1/saved_routes*', async (route) => {
			if (route.request().method() === 'POST') saved = true;
			await route.fulfill({ status: 201, contentType: 'application/json', body: '[]' });
		});
		await page.goto('/explore?show=routes');
		await page.getByTestId('explore-search').fill('Explore Search Loop');
		const result = page.getByTestId('explore-search-result').filter({ hasText: ROUTE_ROW.name });
		await expect(result).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('explore-results')).toContainText('Places');
		await result.click();
		await expect(page.getByTestId('explore-card-title')).toHaveText(ROUTE_ROW.name);
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${ROUTE_ID}?from=explore`);
		const save = page.getByTestId('explore-card-save');
		await expect(save).toHaveAttribute('aria-pressed', 'false');
		await save.click();
		await expect(save).toHaveAttribute('aria-pressed', 'true');
		expect(saved).toBe(true);
	});

	test('the list sorts by nearest, most run or name, kept in the URL', async ({ page }) => {
		await page.route('**/rest/v1/rpc/discoverable_routes_in_bbox*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{ ...ROUTE_ROW, id: `${ROUTE_ID.slice(0, -1)}a`, name: 'Zed loop', run_count: 9 },
					{ ...ROUTE_ROW, id: `${ROUTE_ID.slice(0, -1)}b`, name: 'Alpha loop', run_count: 1, lat: LAT + 0.02 },
				]),
			}),
		);
		await page.goto('/explore?show=routes&view=list');
		const list = page.getByTestId('explore-list');
		await expect(list.getByRole('button')).toHaveCount(2, { timeout: 15_000 });
		await page.getByTestId('explore-sort').selectOption('name');
		await expect(page).toHaveURL(/sort=name/);
		await expect(list.locator('.row-name').first()).toHaveText('Alpha loop');
		await page.getByTestId('explore-sort').selectOption('most_run');
		await expect(page).toHaveURL(/sort=most_run/);
		await expect(list.locator('.row-name').first()).toHaveText('Zed loop');
	});

	test('the Events layer is off by default; on, a club pin lists its upcoming events and each opens its page (issue #1596)', async ({
		page,
	}) => {
		const CLUB_ID = '0e590000-0000-4000-8000-000000000001';
		const reads: string[] = [];
		page.on('request', (r) => {
			if (r.url().includes('/rpc/public_events_in_bbox')) reads.push(r.url());
		});
		await page.route('**/rest/v1/rpc/public_events_in_bbox*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify(
					[
						{ id: '0e590000-0000-4000-8000-0000000000e1', title: 'Saturday long run', recurrence_freq: 'weekly', recurrence_byday: ['SA'], starts_at: '2025-12-06T13:00:00Z' },
						{ id: '0e590000-0000-4000-8000-0000000000e2', title: 'Track night', recurrence_freq: null, recurrence_byday: null, starts_at: new Date(Date.now() + 2 * 86_400_000).toISOString() },
					].map((e) => ({
						...e,
						category: 'run',
						timezone: 'America/New_York',
						duration_min: 60,
						recurrence_until: null,
						recurrence_count: null,
						cancelled_starts: [],
						club_id: CLUB_ID,
						club_name: 'E2E Riverside Runners',
						club_slug: 'e2e-riverside',
						lat: LAT + 0.005,
						lng: LNG,
					})),
				),
			}),
		);
		await page.goto('/explore');
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-layer-events')).not.toBeChecked();
		expect(reads).toHaveLength(0);
		await page.goto('/explore?show=events&view=list');
		const row = page.getByTestId(`explore-row-events-${CLUB_ID}`);
		await expect(row).toBeVisible({ timeout: 15_000 });
		await expect(row).toContainText('2 events');
		await row.click();
		const events = page.getByTestId('explore-card-events');
		await expect(events.getByRole('link')).toHaveCount(2);
		await expect(page.getByTestId('explore-card-event-0e590000-0000-4000-8000-0000000000e1')).toHaveAttribute(
			'href',
			'/clubs/e2e-riverside/events/0e590000-0000-4000-8000-0000000000e1',
		);
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', '/clubs/e2e-riverside');
		await page.reload();
		await expect(page).toHaveURL(/show=events/);
	});

	test('an event that names a park course says so on its club card, and one that does not says nothing (issue #1627)', async ({
		context,
		page,
	}) => {
		const admin = getAdminClient();
		const club = await admin
			.from('clubs')
			.insert({
				owner_id: USER_A.id,
				name: `E2E Explore Club ${TAG}`,
				slug: `e2e-explore-club-${TAG}`,
				is_public: true,
				location_point: `SRID=4326;POINT(${LNG} ${LAT})`,
			})
			.select('id')
			.single();
		if (club.error) throw club.error;
		try {
			const onCourse = await insertEvent({ club_id: club.data.id, author_id: USER_A.id, title: 'E2E Explore Course Run' });
			const plain = await insertEvent({ club_id: club.data.id, author_id: USER_A.id, title: 'E2E Explore Plain Run' });
			const named = await admin.from('events').update({ park_course_id: courseId }).eq('id', onCourse);
			if (named.error) throw named.error;

			await setStorageOnLoad(context, { local: { explore_map_last_view: `${LAT},${LNG},12` } });
			await page.goto('/explore?show=events&view=list');
			await page.getByTestId(`explore-row-events-${club.data.id}`).click({ timeout: 15_000 });
			await expect(
				page.getByTestId(`explore-card-event-${onCourse}`).getByTestId('explore-card-event-course'),
			).toHaveText(`Runs Explore Loop ${TAG}`);
			await expect(page.getByTestId(`explore-card-event-${plain}`)).toBeVisible();
			await expect(
				page.getByTestId(`explore-card-event-${plain}`).getByTestId('explore-card-event-course'),
			).toHaveCount(0);
		} finally {
			await admin.from('events').delete().eq('club_id', club.data.id);
			await admin.from('clubs').delete().eq('id', club.data.id);
		}
	});

	test('Heat offers "Where you\'ve run" when signed in, and club pins', async ({ page }) => {
		const clubReads: string[] = [];
		page.on('request', (r) => {
			if (r.url().includes('/rpc/clubs_in_bbox')) clubReads.push(r.url());
		});
		await page.goto('/explore?show=heat');
		await page.getByTestId('explore-filters-toggle').click();
		const source = page.getByTestId('explore-filter-heat');
		await expect(source).toHaveValue('popular');
		await source.selectOption('mine');
		await expect(page).toHaveURL(/heat=mine/);
		await page.getByTestId('explore-filter-clubs').check();
		await expect(page).toHaveURL(/clubs=1/);
		await expect.poll(() => clubReads.length, { timeout: 10_000 }).toBeGreaterThan(0);
		// Neither narrows what is shown, so the badge stays empty.
		await expect(page.getByTestId('explore-filter-count')).toHaveCount(0);
	});

	test('an empty view names the closest route from the server and offers to build a route here', async ({ context, page }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
		await page.route('**/rest/v1/rpc/explore_nearest*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([{ layer: 'routes', id: ROUTE_ID, name: 'Far Loop', lng: -44, lat: 30, distance_m: 96_000 }]),
			}),
		);
		await page.goto('/explore?show=routes');
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-closest-routes')).toContainText('Far Loop');
		await expect(page.getByTestId('explore-build-here')).toHaveAttribute('href', /^\/routes\/new\?at=30%2C-45%2C9$/);
	});

	test('with the Events layer on, an empty view names the closest club event (issue #1596)', async ({ context, page, mockRoute }) => {
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
		const asked: unknown[] = [];
		await page.route('**/rest/v1/rpc/public_events_in_bbox*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
		);
		await mockRoute(page, '**/rest/v1/rpc/explore_nearest*', (route) => {
			asked.push(route.request().postDataJSON()?.p_layers);
			return route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{ layer: 'events', id: '0e590000-0000-4000-8000-000000000002', name: 'Far Harriers', lng: -44, lat: 30, distance_m: 96_000 },
				]),
			});
		});
		await page.goto('/explore?show=events');
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-closest-events')).toContainText('Far Harriers');
		expect(asked.some((l) => Array.isArray(l) && l.includes('events'))).toBe(true);
	});
});

test.describe('Explore signed out', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('a signed-out visitor opens the map, as the parks map always allowed', async ({ page }) => {
		await page.goto('/explore?show=parks');
		await expect(page.getByTestId('explore-summary')).toHaveText('Park courses', { timeout: 10_000 });
		await expect(page).toHaveURL(/\/explore\?show=parks$/);
	});

	test('signed out, Heat has no "Where you\'ve run" and the lens has no Friends', async ({ page }) => {
		await page.goto('/explore?show=routes,heat');
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-clubs')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('explore-filter-heat')).toHaveCount(0);
		await expect(page.getByTestId('explore-filter-lens').locator('option[value="friends"]')).toHaveCount(0);
	});
});
