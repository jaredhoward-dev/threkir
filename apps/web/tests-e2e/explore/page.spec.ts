import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';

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
	const course = await admin.from('park_courses').insert({
		park_id: parkId,
		global_segment_id: segmentId,
		slug: 'loop',
		course_shape: 'loop',
		geometry_source: 'osm',
		checkpoints: [],
	});
	if (course.error) throw course.error;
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

		await page.goBack();
		await expect(sheet).not.toHaveAttribute('data-state', 'selected');
		await expect(page).toHaveURL(/\/explore\?/);

		await pin.click();
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', PARK_PATH);
		await page.getByTestId('explore-card-open').click();
		await page.waitForURL(`**${PARK_PATH}`);
	});

	test('zoom + and − sit with the locate button in one stack, and each changes the zoom by a step', async ({ context, page }) => {
		await context.addInitScript(() => localStorage.setItem('explore_map_last_view', '36.45,-79.65,10'));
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

	test('every layer off is a note in the sheet with a way back', async ({ page }) => {
		await page.goto('/explore?show=none');
		await expect(page.getByTestId('explore-summary')).toHaveText('Nothing shown', { timeout: 10_000 });
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'nothing');
		await page.getByTestId('explore-reset-layers').click();
		await expect(page).toHaveURL(/\/explore$/);
		await expect(page.getByTestId('explore-summary')).toHaveText('Routes · Park courses');
	});

	test('an empty view says so in the sheet and offers the closest park', async ({ context, page }) => {
		// Open over the open Atlantic, where nothing is planted.
		await context.addInitScript(() => localStorage.setItem('explore_map_last_view', '30,-45,9'));
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		const sheet = page.getByTestId('explore-sheet');
		await expect(sheet).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-closest')).toContainText(PARK_NAME);
		// Notes are sheet content: nothing floats over the map's middle.
		await expect(page.getByTestId('explore').locator('.map-pane [role="alert"]')).toHaveCount(0);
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
});
