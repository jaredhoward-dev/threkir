import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';
import { openExploreAt } from '../fixtures/heatmap';

/**
 * Official content (issue #1190, migration 20271021000030 + 031): a route
 * published by a verified club's owner reads as official. Explore's Official
 * lens keeps it and its card says Official (issue #1558), and the route page
 * carries the badge; a public route by the same person outside the club does
 * not.
 *
 * The fixtures live at (10, 50), a spot no seed route or other spec's
 * fixture touches, inside a club this spec creates and verifies with the
 * service-role client (the only writer `clubs.is_verified` accepts).
 */

const CLUB_ID = crypto.randomUUID();
const OFFICIAL_ID = crypto.randomUUID();
const PERSONAL_ID = crypto.randomUUID();
const OFFICIAL_NAME = `Official course ${CLUB_ID.slice(0, 8)}`;
const PERSONAL_NAME = `Personal loop ${CLUB_ID.slice(0, 8)}`;
const PARK_ROUTE_ID = crypto.randomUUID();
const PARK_ROUTE_NAME = `Park course route ${CLUB_ID.slice(0, 8)}`;
let parkId: string | null = null;
let segmentId: string | null = null;

test.describe('official content (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeAll(async () => {
		const admin = getAdminClient();
		const club = await admin.from('clubs').insert({
			id: CLUB_ID,
			owner_id: USER_B.id,
			name: `Official org ${CLUB_ID.slice(0, 8)}`,
			slug: `official-org-${CLUB_ID.slice(0, 8)}`,
			is_public: true,
		});
		if (club.error) throw club.error;
		const verified = await admin.from('clubs').update({ is_verified: true }).eq('id', CLUB_ID);
		if (verified.error) throw verified.error;
		const routes = await admin.from('routes').insert([
			{
				id: OFFICIAL_ID,
				user_id: USER_B.id,
				club_id: CLUB_ID,
				name: OFFICIAL_NAME,
				distance_m: 10000,
				is_public: true,
				is_featured: false,
				surface: 'road',
				waypoints: [
					{ lng: 10.0, lat: 50.0 },
					{ lng: 10.01, lat: 50.01 },
				],
			},
			{
				id: PERSONAL_ID,
				user_id: USER_B.id,
				name: PERSONAL_NAME,
				distance_m: 8000,
				is_public: true,
				is_featured: true,
				surface: 'road',
				waypoints: [
					{ lng: 10.02, lat: 50.02 },
					{ lng: 10.03, lat: 50.03 },
				],
			},
		]);
		if (routes.error) throw routes.error;

		// A park course's route: official like any club route, and its badge
		// must name Threkir so it cannot read as the park's own.
		const parkRoute = await admin.from('routes').insert({
			id: PARK_ROUTE_ID,
			user_id: USER_B.id,
			club_id: CLUB_ID,
			name: PARK_ROUTE_NAME,
			distance_m: 5000,
			is_public: true,
			is_featured: false,
			surface: 'trail',
			waypoints: [
				{ lng: 10.04, lat: 50.04 },
				{ lng: 10.05, lat: 50.05 },
			],
		});
		if (parkRoute.error) throw parkRoute.error;
		const seg = await admin
			.from('global_segments')
			.insert({
				name: PARK_ROUTE_NAME,
				waypoints: [
					{ lat: 50.04, lng: 10.04 },
					{ lat: 50.05, lng: 10.05 },
				],
				distance_m: 5000,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentId = seg.data.id;
		const park = await admin
			.from('parks')
			.insert({
				slug: `e2e-official-park-${CLUB_ID.slice(0, 8)}`,
				name: `E2E Official Park ${CLUB_ID.slice(0, 8)}`,
				agency: 'state',
				region_code: 'US-VA',
				country_code: 'US',
				timezone: 'America/New_York',
			})
			.select('id')
			.single();
		if (park.error) throw park.error;
		parkId = park.data.id;
		const course = await admin.from('park_courses').insert({
			park_id: parkId,
			global_segment_id: segmentId,
			slug: 'official-loop',
			course_shape: 'loop',
			geometry_source: 'osm',
			checkpoints: [],
			route_id: PARK_ROUTE_ID,
		});
		if (course.error) throw course.error;
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		if (parkId) await admin.from('parks').delete().eq('id', parkId);
		if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
		await admin.from('routes').delete().in('id', [OFFICIAL_ID, PERSONAL_ID, PARK_ROUTE_ID]);
		await admin.from('clubs').delete().eq('id', CLUB_ID);
	});

	test('the Official lens keeps the verified club route, and its card says Official', async ({ page }) => {
		await openExploreAt(page, '/explore?show=routes', [10.015, 50.015], 12);

		const officialRow = page.getByTestId(`explore-row-routes-${OFFICIAL_ID}`);
		const personalRow = page.getByTestId(`explore-row-routes-${PERSONAL_ID}`);
		await expect(officialRow).toHaveCount(1, { timeout: 10_000 });
		await expect(personalRow).toHaveCount(1);

		await officialRow.click();
		await expect(page.getByTestId('explore-card-official')).toHaveText('Official course');
		await page.getByTestId('explore-card-close').click();
		await personalRow.click();
		await expect(page.getByTestId('explore-card-official')).toHaveCount(0);
		await page.getByTestId('explore-card-close').click();

		await page.getByTestId('explore-filters-toggle').click();
		await page.getByTestId('explore-filter-lens').selectOption('official');
		await expect(page).toHaveURL(/route_lens=official/);
		await page.getByTestId('explore-filters-done').click();
		await expect(personalRow).toHaveCount(0, { timeout: 10_000 });
		await expect(officialRow).toHaveCount(1);
	});

	test('the route page carries the badge only on official content', async ({ page }) => {
		await page.goto(`/routes/${OFFICIAL_ID}`);
		await expect(page.getByRole('heading', { level: 1, name: OFFICIAL_NAME })).toBeVisible({
			timeout: 15_000,
		});
		const badge = page.locator('.detail-header').getByTestId('official-badge');
		await expect(badge).toBeVisible();
		await expect(badge).toHaveAttribute('title', 'Official: published by a verified organiser');

		await page.goto(`/routes/${PERSONAL_ID}`);
		await expect(page.getByRole('heading', { level: 1, name: PERSONAL_NAME })).toBeVisible({
			timeout: 15_000,
		});
		await expect(page.locator('.detail-header').getByTestId('official-badge')).toHaveCount(0);
	});

	test('a park course route is its park on Explore, and reads "Official Threkir course" on its page', async ({
		page,
	}) => {
		// Explore draws a park course as its park, never as a route (issue #1558).
		await openExploreAt(page, '/explore?show=routes', [10.045, 50.045], 12);
		await expect(page.getByTestId('explore-sheet')).not.toHaveAttribute('data-state', 'error');
		await expect(page.getByTestId(`explore-row-routes-${PARK_ROUTE_ID}`)).toHaveCount(0);

		await page.goto(`/routes/${PARK_ROUTE_ID}`);
		await expect(page.getByRole('heading', { level: 1, name: PARK_ROUTE_NAME })).toBeVisible({
			timeout: 15_000,
		});
		const badge = page.locator('.detail-header').getByTestId('official-badge');
		await expect(badge.locator('.provenance-label')).toHaveText('Official Threkir course');
		await expect(badge).toHaveAttribute(
			'title',
			'Official Threkir course: published by Threkir, not by the park',
		);
	});
});
