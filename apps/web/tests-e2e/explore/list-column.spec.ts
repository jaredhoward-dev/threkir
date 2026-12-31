import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';
import { openExploreAt, settleOnFeature } from '../fixtures/heatmap';

/**
 * The list column of Explore under the Routes tab (issue #1642). On a wide
 * screen the list beside the map is the page's content: its rows are cards
 * (`ListCard`), a pick opens the same card the row opened, and an empty view
 * is one short state naming the closest route or segment, with a way to show
 * it on the map and "Build a route here". The search's routes and places and
 * the "Which one?" list of overlapping pins are the same cards. A phone keeps
 * the map-first page and the sheet's plain rows, whatever the link says.
 *
 * The routes in view, the search and the nearest read are stubbed, so nothing
 * depends on what the seed has near the camera.
 */

const START: [number, number] = [-104.99, 39.74];
const EMPTY_AT: [number, number] = [-45, 30];
const ROUTES_VIEW = '/explore?show=routes&under=routes';
const SEGMENTS_VIEW = '/explore?show=segments&under=routes';
const IN_VIEW = /\/rest\/v1\/rpc\/discoverable_routes_in_bbox\b/;
const NEAREST = /\/rest\/v1\/rpc\/explore_nearest\b/;

const PINS = [
	{
		id: '00000000-0000-4000-8000-00000000e101',
		name: 'Cherry Creek Trail',
		slug: null,
		is_featured: false,
		distance_m: 12500,
		elevation_m: 80,
		surface: 'trail',
		run_count: 9,
		lng: START[0],
		lat: START[1],
		is_official: false,
	},
	{
		id: '00000000-0000-4000-8000-00000000e102',
		name: 'Wash Park Loop',
		slug: null,
		is_featured: false,
		distance_m: 4200,
		elevation_m: 12,
		surface: 'road',
		run_count: 2,
		lng: START[0] + 0.008,
		lat: START[1] - 0.006,
		is_official: false,
	},
];

const FAR_LOOP = [
	{ layer: 'routes', id: '00000000-0000-4000-8000-00000000e103', name: 'Far Loop', lng: -44, lat: 30, distance_m: 96_000 },
];

// Two routes that start on one point: no zoom parts them, so a tap on the
// pin lists both.
const SHARED_START = PINS.map((p) => ({ ...p, lng: START[0], lat: START[1] }));

const FOUND_ROUTE = {
	...PINS[0],
	id: '00000000-0000-4000-8000-00000000e104',
	name: 'Richmond Canal Loop',
	distance_m: 6200,
	surface: 'road',
	user_id: null,
	description: null,
	tags: [],
	created_at: '2026-01-01T00:00:00Z',
};
const FOUND_PLACE = 'Richmond, Virginia';
const SEARCH_ROUTES = /\/rest\/v1\/public_routes\b/;
const CLIP = /\/rest\/v1\/rpc\/clip_route_for_viewer\b/;
// Whichever geocoder the build calls (MapTiler with a key, Nominatim
// without), anchored to its search path so no tile request is caught.
const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;

function placeBody(url: string): string {
	return new URL(url).hostname === 'api.maptiler.com'
		? JSON.stringify({ features: [{ place_name: FOUND_PLACE, center: [-77.436, 37.5407] }] })
		: JSON.stringify([{ display_name: FOUND_PLACE, lat: '37.5407', lon: '-77.4360' }]);
}

const LINE = [
	{ lat: START[1], lng: START[0] },
	{ lat: START[1] + 0.01, lng: START[0] + 0.01 },
];

const json = (body: unknown) => ({ status: 200, contentType: 'application/json', body: JSON.stringify(body) });

test.describe('Explore list column on a wide screen', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 1300, height: 900 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('the routes in view are cards, and a card opens what the row opened', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json(PINS)));
		await mockRoute(page, CLIP, (route) => route.fulfill(json(LINE)));
		await openExploreAt(page, ROUTES_VIEW, START, 13);
		await expect(page.getByTestId('explore-run-surface')).toBeVisible({ timeout: 15_000 });

		const cards = page.getByTestId('explore-cards');
		await expect(cards.locator('.list-card')).toHaveCount(2, { timeout: 15_000 });
		const wash = page.getByTestId(`explore-row-routes-${PINS[1].id}`);
		await expect(wash.locator('.list-card-title')).toHaveText('Wash Park Loop');
		await expect(wash.locator('.list-card-subtitle')).toContainText('Road');
		await expect(page.getByTestId('explore-list').locator('button.row')).toHaveCount(0);

		await wash.getByRole('button').click();
		await expect(page.getByTestId('explore-card-title')).toHaveText('Wash Park Loop');
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${PINS[1].id}?from=explore&under=routes`);
		await page.goBack();
		await expect(page.getByTestId('explore-card')).toHaveCount(0);
		await expect(cards.locator('.list-card')).toHaveCount(2);
	});

	test('the search results are cards, and each still does what its row did', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json(PINS)));
		await mockRoute(page, SEARCH_ROUTES, (route) => route.fulfill(json([FOUND_ROUTE])));
		await mockRoute(page, GEOCODER, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: placeBody(route.request().url()) }),
		);
		await mockRoute(page, CLIP, (route) => route.fulfill(json(LINE)));
		await openExploreAt(page, ROUTES_VIEW, START, 13);

		const search = page.getByTestId('explore-search');
		await search.fill('Richmond');
		const results = page.getByTestId('explore-results');
		const found = results.getByTestId('explore-search-result');
		const place = results.getByTestId('explore-place-result');
		await expect(found).toHaveCount(1, { timeout: 10_000 });
		await expect(place).toHaveCount(1, { timeout: 10_000 });

		await expect(results.locator('.list-card')).toHaveCount(2);
		await expect(results.locator('button.row')).toHaveCount(0);
		await expect(found).toHaveClass(/list-card/);
		await expect(found.locator('.list-card-title')).toHaveText('Richmond Canal Loop');
		await expect(found.locator('.list-card-subtitle')).toContainText('Road');
		await expect(place).toHaveClass(/list-card/);
		await expect(place.locator('.list-card-title')).toHaveText(FOUND_PLACE);
		// The headings still part the two lists, and each card is one button
		// named by what it shows.
		await expect(results.getByRole('heading', { level: 3 })).toHaveText(['Routes anywhere', 'Places']);
		await expect(results.getByRole('listitem')).toHaveCount(2);
		const placeButton = results.getByRole('button', { name: FOUND_PLACE });
		await expect(placeButton).toHaveCount(1);

		// A place goes there and lets the search go, from the keyboard too.
		await placeButton.focus();
		await page.keyboard.press('Enter');
		await expect(search).toHaveValue('');
		await expect(results).toHaveCount(0);

		await search.fill('Richmond');
		await expect(found).toHaveCount(1, { timeout: 10_000 });
		await found.getByRole('button', { name: /Richmond Canal Loop/ }).click();
		await expect(page.getByTestId('explore-card-title')).toHaveText('Richmond Canal Loop');
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${FOUND_ROUTE.id}?from=explore&under=routes`);
	});

	test('overlapping pins list as cards under Which one?, and a card opens that route', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json(SHARED_START)));
		await mockRoute(page, CLIP, (route) => route.fulfill(json(LINE)));
		await openExploreAt(page, ROUTES_VIEW, START, 16);
		await expect(page.getByTestId('explore-cards').locator('.list-card')).toHaveCount(2, { timeout: 15_000 });
		const screen = await settleOnFeature(page, START, 16, 'explore-routes-pin');

		await page.mouse.click(screen.x, screen.y);
		const which = page.getByTestId('explore-card');
		await expect(which.getByRole('heading', { level: 2 })).toHaveText('Which one?', { timeout: 5000 });
		await expect(which.locator('.list-card')).toHaveCount(2);
		await expect(which.locator('button.row')).toHaveCount(0);
		await expect(which.getByRole('listitem')).toHaveCount(2);
		const wash = which.getByTestId(`explore-pick-routes-${PINS[1].id}`);
		await expect(wash).toHaveClass(/list-card/);
		await expect(wash.locator('.list-card-title')).toHaveText('Wash Park Loop');
		await expect(wash.locator('.list-card-subtitle')).toContainText('Road');

		await wash.getByRole('button', { name: /Wash Park Loop/ }).click();
		await expect(page.getByTestId('explore-card-title')).toHaveText('Wash Park Loop');
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `/routes/${PINS[1].id}?from=explore&under=routes`);
	});

	test('an empty view names the closest route, shows it on the map, and offers to build a route here', async ({
		page,
		mockRoute,
	}) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json([])));
		await mockRoute(page, NEAREST, (route) => route.fulfill(json(FAR_LOOP)));
		await openExploreAt(page, ROUTES_VIEW, EMPTY_AT, 9);

		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		await expect(empty.getByRole('heading', { level: 3 })).toHaveText('No routes in this part of the map');
		await expect(empty).toContainText('The closest route is Far Loop');
		await expect(page.getByTestId('explore-closest')).toHaveCount(0);

		const build = page.getByTestId('explore-build-here');
		await expect(build).toHaveAttribute('href', /^\/routes\/new\?at=30%2C-45%2C9$/);
		// One filled primary on the page's content: the way to the closest route.
		await expect(page.getByTestId('explore').locator('.btn-primary')).toHaveCount(1);
		await expect(build).not.toHaveClass(/btn-primary/);

		await page.getByTestId('explore-list-show-closest').click();
		// The map goes to the route, so "Build a route here" now names that place.
		await expect(build).toHaveAttribute('href', /^\/routes\/new\?at=30%2C-44%2C13$/, { timeout: 15_000 });
	});

	test('a failed nearest read leaves a plain empty message', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json([])));
		await mockRoute(page, NEAREST, (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: JSON.stringify({ message: 'boom' }) }),
		);
		await openExploreAt(page, ROUTES_VIEW, EMPTY_AT, 9);

		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		await expect(empty).toContainText('Move the map or zoom out to see more.');
		await expect(page.getByTestId('explore-list-show-closest')).toHaveCount(0);
		await expect(page.getByTestId('explore').locator('.btn-primary')).toHaveCount(0);
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
	});

	test('the Segments view has the same empty state, worded for segments', async ({ page }) => {
		await openExploreAt(page, SEGMENTS_VIEW, EMPTY_AT, 9);
		await expect(page.getByTestId('routes-explore-segments')).toHaveAttribute('aria-current', 'page', { timeout: 15_000 });
		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		await expect(empty.getByRole('heading', { level: 3 })).toHaveText('No segments in this part of the map');
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
	});
});

test.describe('Explore list at phone width is unchanged', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('the Routes tab link still opens the map-first page with plain rows in the sheet', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json(PINS)));
		await openExploreAt(page, `${ROUTES_VIEW}&view=list`, START, 13);
		await expect(page.getByTestId('explore-count')).toHaveText('2 in view', { timeout: 15_000 });

		await expect(page.getByTestId('explore-run-surface')).toHaveCount(0);
		await expect(page.getByTestId('explore-toolbar')).toHaveCount(0);
		await expect(page.getByTestId('explore-cards')).toHaveCount(0);
		const sheet = page.getByTestId('explore-sheet');
		await expect(sheet.locator('.list-card')).toHaveCount(0);
		await expect(sheet.locator('button.row')).toHaveCount(2);
	});

	test('the search results stay plain rows in the sheet', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json(PINS)));
		await mockRoute(page, SEARCH_ROUTES, (route) => route.fulfill(json([FOUND_ROUTE])));
		await mockRoute(page, GEOCODER, (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: placeBody(route.request().url()) }),
		);
		await openExploreAt(page, ROUTES_VIEW, START, 13);

		await page.getByTestId('explore-search').fill('Richmond');
		const results = page.getByTestId('explore-results');
		await expect(results.locator('button.row')).toHaveCount(2, { timeout: 10_000 });
		await expect(results.locator('.list-card')).toHaveCount(0);
		await expect(results.locator('button[data-testid="explore-search-result"]')).toContainText('Richmond Canal Loop');
		await expect(results.locator('button[data-testid="explore-place-result"] .row-name')).toHaveText(FOUND_PLACE);
	});

	test('an empty view keeps the sheet’s closest rows, not the column’s empty state', async ({ page, mockRoute }) => {
		await mockRoute(page, IN_VIEW, (route) => route.fulfill(json([])));
		await mockRoute(page, NEAREST, (route) => route.fulfill(json(FAR_LOOP)));
		await openExploreAt(page, ROUTES_VIEW, EMPTY_AT, 9);

		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-closest-routes')).toContainText('Far Loop');
		await expect(page.getByTestId('explore-list-empty')).toHaveCount(0);
		await expect(page.getByTestId('explore-list-show-closest')).toHaveCount(0);
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
	});
});
