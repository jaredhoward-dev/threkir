import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { expectHeadingRowAboveMap } from '../fixtures/map-page-rules';
import { expectStackSeat } from '../fixtures/map-seat';

/**
 * Famous-segment catalogue BROWSE journey — the discovery half of the
 * catalogue shipped in decisions §233, which until now could only be reached
 * by already having run one of its segments.
 *
 *   1. A curator plants two catalogue segments sharing a unique token, in
 *      different regions and on different surfaces, with different lengths
 *      and one accented name.
 *   2. /segments lists both. Searching the shared token narrows the page to
 *      exactly those two, so the assertions below are independent of whatever
 *      else the seeded catalogue holds (and of a concurrently-running spec).
 *   3. The accent fold is exercised end-to-end: an ASCII query reaches the
 *      accented name.
 *   4. Sorting by longest reorders the pair; the region filter narrows to one.
 *   5. A query that matches nothing shows the filtered-empty copy, NOT the
 *      empty-catalogue copy — the two states are distinct on purpose.
 *   6. The Map button opens Explore's Segments layer with the search.
 *   7. A card opens /segments/[id]; its back-link returns to the catalogue
 *      rather than the dashboard.
 *
 * Teardown removes both catalogue rows.
 */

const M_PER_DEG_LAT = 111_320;

function line(baseLat: number, lng: number, lengthM: number) {
	return [
		{ lat: baseLat, lng },
		{ lat: baseLat + lengthM / M_PER_DEG_LAT, lng }
	];
}

/// The browser's geolocation, replaced by one the test answers, as in
/// parks/park-course-where-i-am.spec.ts.
async function answerGeolocation(page: Page, answer: { lat: number; lng: number } | 'refused') {
	await page.addInitScript((given) => {
		Object.defineProperty(navigator, 'geolocation', {
			configurable: true,
			value: {
				getCurrentPosition(ok: PositionCallback, fail?: PositionErrorCallback) {
					if (given === 'refused') {
						fail?.({ code: 1, PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3, message: 'refused' } as GeolocationPositionError);
						return;
					}
					ok({
						coords: { latitude: given.lat, longitude: given.lng, accuracy: 10 },
						timestamp: Date.now()
					} as GeolocationPosition);
				},
				watchPosition() {
					return 0;
				},
				clearWatch() {}
			}
		});
	}, answer);
}

async function plantSegment(name: string, baseLat: number, lng: number) {
	const { data, error } = await getAdminClient()
		.from('global_segments')
		.insert({
			name,
			waypoints: line(baseLat, lng, 800),
			distance_m: 800,
			elevation_m: 10,
			surface: 'road',
			region: 'Seat, AU',
			country_code: 'AU'
		})
		.select('id')
		.single();
	if (error) throw error;
	return (data as { id: string }).id;
}

test.describe('famous-segment catalogue browse', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('browse, search, filter, sort, then open a catalogue segment', async ({ page }) => {
		const admin = getAdminClient();
		const token = `e2ecat${Date.now().toString(36)}`;
		const shortName = `Côte du ${token}`;
		const longName = `Boulevard ${token}`;
		const shortRegion = `Chamonix ${token}, FR`;
		const longRegion = `Sydney ${token}, AU`;

		let shortId = '';
		let longId = '';

		try {
			await test.step('a curator plants two catalogue segments', async () => {
				const { data, error } = await admin
					.from('global_segments')
					.insert([
						{
							name: shortName,
							waypoints: line(-37.51, 144.51, 600),
							distance_m: 600,
							elevation_m: 90,
							surface: 'trail',
							region: shortRegion,
							country_code: 'FR'
						},
						{
							name: longName,
							waypoints: line(-37.52, 144.52, 3000),
							distance_m: 3000,
							elevation_m: 5,
							surface: 'road',
							region: longRegion,
							country_code: 'AU'
						}
					])
					.select('id, name');
				if (error) throw error;
				const rows = (data ?? []) as { id: string; name: string }[];
				shortId = rows.find((r) => r.name === shortName)!.id;
				longId = rows.find((r) => r.name === longName)!.id;
			});

			// The catalogue is a list; its map is Explore's Segments layer (issue
			// #1558), and a card opens the segment's page.
			const list = () => page.getByTestId('segment-catalogue-list');
			const cards = () => list().locator('[data-testid^="segment-card-"]');
			const order = () => cards().evaluateAll((els) => els.map((el) => el.getAttribute('data-testid')));

			await test.step('the browse page lists the catalogue', async () => {
				await page.goto('/segments');
				await expect(list()).toBeVisible({ timeout: 15_000 });
				await expect(page.getByTestId(`segment-card-${shortId}`)).toBeVisible();
				await expect(page.getByTestId(`segment-card-${longId}`)).toBeVisible();
			});

			await test.step('search narrows to the planted pair, newest count reported', async () => {
				await page.getByTestId('segment-catalogue-search').fill(token);
				await expect(cards()).toHaveCount(2);
				await expect(page.getByTestId('segment-catalogue-count')).toHaveText('2 segments');
			});

			await test.step('the Map button opens Explore with Segments on and the search', async () => {
				await expect(page.getByTestId('segment-catalogue-map')).toHaveAttribute(
					'href',
					`/explore?under=routes&show=segments&q=${token}`
				);
			});

			await test.step('the query folds accents — an ASCII spelling reaches Côte', async () => {
				await page.getByTestId('segment-catalogue-search').fill(`Cote du ${token}`);
				await expect(cards()).toHaveCount(1);
				await expect(page.getByTestId(`segment-card-${shortId}`)).toBeVisible();
				await expect(page.getByTestId('segment-catalogue-count')).toHaveText('1 segment');
			});

			await test.step('longest-first reorders the pair', async () => {
				await page.getByTestId('segment-catalogue-search').fill(token);
				await page.getByTestId('segment-catalogue-sort').selectOption('longest');
				expect(await order()).toEqual([`segment-card-${longId}`, `segment-card-${shortId}`]);

				await page.getByTestId('segment-catalogue-sort').selectOption('shortest');
				expect(await order()).toEqual([`segment-card-${shortId}`, `segment-card-${longId}`]);
			});

			await test.step('the region filter narrows to one', async () => {
				// The region filter lives in the Filters sheet; its changes apply at
				// once, so the list behind it is already right.
				await page.getByTestId('segment-catalogue-filters-toggle').click();
				await page.getByTestId('segment-catalogue-region').selectOption(longRegion);
				await page.getByTestId('segment-catalogue-filters-done').click();
				await expect(page.getByTestId('segment-catalogue-filters-toggle')).toContainText('Filters, 1 on');
				await expect(cards()).toHaveCount(1);
				await expect(page.getByTestId(`segment-card-${longId}`)).toBeVisible();
			});

			await test.step('a filter that matches nothing is not reported as an empty catalogue', async () => {
				await page.getByTestId('segment-catalogue-search').fill(`${token}-no-such-segment`);
				await expect(page.getByTestId('segment-catalogue-no-matches')).toBeVisible();
				await expect(page.getByTestId('segment-catalogue-empty')).toHaveCount(0);
			});

			await test.step('clearing restores the full catalogue', async () => {
				await page.getByTestId('segment-catalogue-no-matches').getByRole('button', { name: 'Clear filters' }).click();
				await expect(page.getByTestId(`segment-card-${shortId}`)).toBeVisible();
				await expect(page.getByTestId(`segment-card-${longId}`)).toBeVisible();
			});

			await test.step('Reset in the Filters sheet goes with its press and hands focus to Done', async () => {
				await page.getByTestId('segment-catalogue-filters-toggle').click();
				await page.getByTestId('segment-catalogue-region').selectOption(longRegion);
				await page.getByTestId('segment-catalogue-reset').click();
				await expect(page.getByTestId('segment-catalogue-reset')).toHaveCount(0);
				await expect(page.getByTestId('segment-catalogue-filters-done')).toBeFocused();
				await page.getByTestId('segment-catalogue-filters-done').click();
			});

			await test.step('a card opens the segment, whose back-link returns to the catalogue', async () => {
				await expect(page.getByTestId(`segment-card-${shortId}`)).toHaveAttribute('href', `/segments/${shortId}`);
				await page.getByTestId(`segment-card-${shortId}`).click();
				await page.waitForURL(`**/segments/${shortId}`);
				await expect(page.locator('h1', { hasText: shortName })).toBeVisible({ timeout: 10_000 });

				await page.locator('a.back-link').click();
				await page.waitForURL('**/segments');
				await expect(list()).toBeVisible({ timeout: 15_000 });
			});
		} finally {
			for (const id of [shortId, longId]) {
				if (!id) continue;
				try {
					await admin.from('global_segments').delete().eq('id', id);
				} catch {
					// Best-effort teardown: a failure here must not mask the assertion
					// that already failed above.
				}
			}
		}
	});

	test("a segment's map takes the shared control stack at its seat, with no MapLibre zoom group or compass", async ({ page }) => {
		const admin = getAdminClient();
		const name = `Seat ${Date.now().toString(36)}`;
		const { data, error } = await admin
			.from('global_segments')
			.insert({
				name,
				waypoints: line(-37.53, 144.53, 800),
				distance_m: 800,
				elevation_m: 10,
				surface: 'road',
				region: 'Seat, AU',
				country_code: 'AU'
			})
			.select('id')
			.single();
		if (error) throw error;
		const id = (data as { id: string }).id;
		try {
			await page.goto(`/segments/${id}`);
			await expect(page.locator('h1', { hasText: name })).toBeVisible({ timeout: 15_000 });
			const map = page.getByTestId('segment-map');
			await expect(map.locator('.maplibregl-canvas')).toBeVisible({ timeout: 15_000 });
			await expectStackSeat(map.getByTestId('run-map-controls'));
			await expectHeadingRowAboveMap(map);
			await expect(map.locator('.maplibregl-ctrl-compass')).toHaveCount(0);
			await expect(map.locator('.maplibregl-ctrl-zoom-in')).toHaveCount(0);
			await expect(page.locator('main .btn-primary:visible')).toHaveCount(0);
		} finally {
			await admin.from('global_segments').delete().eq('id', id);
		}
	});

	test("Show my location marks the reader's place on a segment's map and sends it nowhere", async ({ page }) => {
		const lat = -37.54;
		const lng = 144.54;
		const here = { lat: -37.5373, lng: 144.5412 };
		const name = `Locate ${Date.now().toString(36)}`;
		const id = await plantSegment(name, lat, lng);
		const carried: string[] = [];
		const place = ['37.537', '144.541'];
		page.on('request', (request) => {
			const sent = `${request.url()} ${request.postData() ?? ''}`;
			if (place.some((n) => sent.includes(n))) carried.push(request.url());
		});
		try {
			await answerGeolocation(page, here);
			await page.goto(`/segments/${id}`);
			await expect(page.locator('h1', { hasText: name })).toBeVisible({ timeout: 15_000 });
			const map = page.getByTestId('segment-map');
			await expect(map.locator('.maplibregl-canvas')).toBeVisible({ timeout: 15_000 });
			await expect(map.getByTestId('map-reader-place')).toHaveCount(0);
			const locate = map.getByTestId('run-map-locate');
			await expect(locate).toHaveAccessibleName('Show my location', { timeout: 15_000 });
			carried.length = 0;

			await locate.click();
			await expect(map.getByTestId('map-reader-place')).toBeVisible({ timeout: 10_000 });
			await expect(map.locator('.run-map')).toHaveAttribute('data-map-target', 'me', { timeout: 10_000 });
			await expect(locate).toHaveAttribute('aria-busy', 'false');
			await expect(locate).toBeEnabled();
			await expect(page.getByTestId('segment-locate-note')).toHaveCount(0);
			await expectStackSeat(map.getByTestId('run-map-controls'));

			await map.getByRole('button', { name: 'Show the whole route' }).click();
			await expect(map.locator('.run-map')).toHaveAttribute('data-map-target', 'course', { timeout: 10_000 });
			await expect(map.getByTestId('map-reader-place')).toBeVisible();
			expect(carried, "a request carried the reader's place").toEqual([]);
		} finally {
			await getAdminClient().from('global_segments').delete().eq('id', id);
		}
	});

	test('a refused location is a note under the segment map, and no dot', async ({ page }) => {
		const name = `Refused ${Date.now().toString(36)}`;
		const id = await plantSegment(name, -37.55, 144.55);
		try {
			await answerGeolocation(page, 'refused');
			await page.goto(`/segments/${id}`);
			await expect(page.locator('h1', { hasText: name })).toBeVisible({ timeout: 15_000 });
			const map = page.getByTestId('segment-map');
			const locate = map.getByTestId('run-map-locate');
			await locate.click({ timeout: 15_000 });
			const note = page.getByTestId('segment-locate-note');
			await expect(note).toContainText('Location is blocked for this site');
			// The region is mounted ahead of the note, which arrives inside it.
			await expect(page.locator('[role="status"]', { has: note })).toHaveCount(1);
			await expect(map.getByTestId('map-reader-place')).toHaveCount(0);
			await expect(locate).toBeEnabled();
		} finally {
			await getAdminClient().from('global_segments').delete().eq('id', id);
		}
	});
});
