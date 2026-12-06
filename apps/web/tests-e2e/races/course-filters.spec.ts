import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The Courses filter on Races & courses (issue #1556): length band, surface,
 * shape and hiding closed courses narrow Run any time, each facet set shows as
 * a removable chip, and a filter that leaves nothing says so with a way out.
 *
 * One park is planted with one 5 km trail loop, found by its own name, so the
 * cases read only it whatever else the local catalogue holds.
 */

const GEOCODER = /^https:\/\/(nominatim\.openstreetmap\.org\/search|api\.maptiler\.com\/geocoding\/)/;
const M_PER_DEG_LAT = 111_320;

interface Planted {
	parkId: string;
	parkName: string;
	segmentId: string;
}

async function plantPark(): Promise<Planted> {
	const admin = getAdminClient();
	const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
	const parkName = `AAA E2E Filter Park ${tag}`;
	const start = { lat: 61.2, lng: -149.9 };
	const { data: seg, error: segErr } = await admin
		.from('global_segments')
		.insert({
			name: `E2E Filter Loop ${tag}`,
			waypoints: [
				{ lat: start.lat, lng: start.lng },
				{ lat: start.lat + 5000 / M_PER_DEG_LAT, lng: start.lng },
			],
			distance_m: 5000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (segErr) throw segErr;
	const { data: park, error: parkErr } = await admin
		.from('parks')
		.insert({
			slug: `e2e-filter-${tag}`,
			name: parkName,
			agency: 'state',
			region_code: 'US-AK',
			country_code: 'US',
			timezone: 'America/Anchorage',
		})
		.select('id')
		.single();
	if (parkErr) throw parkErr;
	const { error: courseErr } = await admin.from('park_courses').insert({
		park_id: park.id,
		global_segment_id: seg.id,
		slug: 'filter-loop',
		course_shape: 'loop',
		geometry_source: 'osm',
	});
	if (courseErr) throw courseErr;
	return { parkId: park.id, parkName, segmentId: seg.id };
}

async function teardown(p: Planted | null) {
	if (!p) return;
	const admin = getAdminClient();
	await admin.from('parks').delete().eq('id', p.parkId).then(() => {}, () => {});
	await admin.from('global_segments').delete().eq('id', p.segmentId).then(() => {}, () => {});
}

async function setFilter(page: Page, testid: string) {
	await page.getByTestId('races-filters-toggle').click();
	await page.getByTestId(testid).click();
	await page.getByTestId('races-filters-done').click();
}

test.describe('races & courses: the Courses filter', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let planted: Planted | null = null;

	test.beforeEach(async ({ page }) => {
		await page.route(GEOCODER, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: new URL(route.request().url()).hostname === 'api.maptiler.com' ? '{"features":[]}' : '[]',
			}),
		);
		planted = await plantPark();
	});

	test.afterEach(async () => {
		await teardown(planted);
		planted = null;
	});

	test('each facet narrows the parks, shows as a chip, and clears', async ({ page }) => {
		await page.goto('/races?show=courses');
		await page.getByRole('searchbox', { name: 'Search parks, courses or places…' }).fill(planted!.parkName);
		const parks = page.getByTestId('races-any-time-parks');
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1, { timeout: 15_000 });

		// A 5 km course is in the "Up to 5K" band, not "5K to 10K".
		await setFilter(page, 'races-course-dist-upTo5k');
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1);
		await expect(page.getByTestId('races-chip-course-distance')).toContainText('Up to 5K');
		await setFilter(page, 'races-course-dist-5kTo10k');
		await expect(page.getByTestId('races-any-time-no-filter-match')).toBeVisible();
		await page.getByRole('button', { name: '5K to 10K, remove filter' }).click();
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1);

		// Trail, not road.
		await setFilter(page, 'races-course-surface-road');
		await expect(page.getByTestId('races-any-time-no-filter-match')).toBeVisible();
		await page.getByTestId('races-chip-course-surface').click();
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1);

		// A loop, not point to point; the empty state's own button clears it.
		await setFilter(page, 'races-course-shape-point_to_point');
		await expect(page.getByTestId('races-filter-count')).toHaveText('1');
		await page.getByTestId('races-any-time-clear-filters').click();
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1);
		await expect(page.getByTestId('races-filter-count')).toHaveCount(0);
	});

	test('Hide closed courses drops a park whose only course is closed', async ({ page }) => {
		await getAdminClient().from('park_courses').update({ status: 'closed' }).eq('park_id', planted!.parkId);
		await page.goto('/races?show=courses');
		await page.getByRole('searchbox', { name: 'Search parks, courses or places…' }).fill(planted!.parkName);
		const parks = page.getByTestId('races-any-time-parks');
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1, { timeout: 15_000 });

		await setFilter(page, 'races-course-hide-closed');
		await expect(page.getByTestId('races-any-time-no-filter-match')).toBeVisible();
		await expect(page.getByTestId('races-chip-course-closed')).toContainText('Hide closed courses');
		await page.getByTestId('races-chip-course-closed').click();
		await expect(parks.getByTestId('races-any-time-park')).toHaveCount(1);
	});
});
