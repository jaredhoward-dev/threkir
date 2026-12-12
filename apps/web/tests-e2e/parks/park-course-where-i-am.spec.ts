import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The course page's map can show where the reader is (issue #1584): a Show my
 * location button under the zoom and Whole course buttons asks the browser on
 * the click, marks the place with a dot and never zooms out from a closer
 * view; Whole course still returns to the course. A browser that refuses says
 * so in a note under the map, with no dot. The browser's geolocation is
 * replaced by one the test answers.
 *
 * The course is planted (service role) at (36.1, -81.3), which no seed row or
 * other spec uses, and removed afterwards.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 36.1;
const LNG = -81.3;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-where-park-${TAG}`;
const COURSE_NAME = `Where I am 5 km ${TAG}`;
let parkId: string | null = null;
let segmentId: string | null = null;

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
						timestamp: Date.now(),
					} as GeolocationPosition);
				},
				watchPosition() {
					return 0;
				},
				clearWatch() {},
			},
		});
	}, answer);
}

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: `E2E Where Park ${TAG}`,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	const seg = await admin
		.from('global_segments')
		.insert({
			name: COURSE_NAME,
			description: 'Run it clockwise.',
			waypoints: [
				{ lat: LAT, lng: LNG },
				{ lat: LAT + 1000 / M_PER_DEG_LAT, lng: LNG },
			],
			distance_m: 5_000,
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
		slug: '5k',
		course_shape: 'loop',
		geometry_source: 'osm',
		checkpoints: [{ lat: LAT + 500 / M_PER_DEG_LAT, lng: LNG }],
		laps: 1,
	});
	if (course.error) throw course.error;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
});

test.describe('park course map: where I am', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('Show my location marks the place, keeps a closer zoom, and Whole course returns', async ({ page }) => {
		await answerGeolocation(page, { lat: LAT + 400 / M_PER_DEG_LAT, lng: LNG });
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		const map = page.locator('.run-map');
		const startTag = map.getByRole('button', { name: 'Show the start on the map' });
		await expect(startTag).toBeVisible({ timeout: 15_000 });
		await expect(map.getByTestId('map-reader-place')).toHaveCount(0);

		await startTag.click();
		await expect(map).toHaveAttribute('data-map-target', 'start', { timeout: 10_000 });
		const close = Number(await map.getAttribute('data-map-zoom'));

		const locate = map.getByRole('button', { name: 'Show my location' });
		await locate.click();
		await expect(map.getByTestId('map-reader-place')).toBeVisible({ timeout: 10_000 });
		await expect(map).toHaveAttribute('data-map-target', 'me', { timeout: 10_000 });
		expect(Number(await map.getAttribute('data-map-zoom'))).toBeGreaterThanOrEqual(close);
		await expect(locate).toBeEnabled();
		await expect(page.getByTestId('park-course-locate-note')).toHaveCount(0);

		await map.getByRole('button', { name: 'Show the whole course' }).click();
		await expect(map).toHaveAttribute('data-map-target', 'course', { timeout: 10_000 });
		await expect(map.getByTestId('map-reader-place')).toBeVisible();
	});

	test('a refused location is a note under the map, and no dot', async ({ page }) => {
		await answerGeolocation(page, 'refused');
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		const map = page.locator('.run-map');
		await map.getByRole('button', { name: 'Show my location' }).click({ timeout: 15_000 });
		await expect(page.getByTestId('park-course-locate-note')).toContainText('Location is blocked for this site');
		await expect(map.getByTestId('map-reader-place')).toHaveCount(0);
		await expect(map.getByRole('button', { name: 'Show my location' })).toBeEnabled();
	});
});
