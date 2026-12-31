import type { ElementHandle, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { expectStackSeat } from '../fixtures/map-seat';
import { USER_A } from '../fixtures/users';

/**
 * The course page's map can show where the reader is (issue #1584): a Show my
 * location button under the zoom and Whole course buttons asks the browser on
 * the click, marks the place with a dot and never zooms out from a closer
 * view; Whole course still returns to the course. A browser that refuses says
 * so in a note under the map, with no dot. The browser's geolocation is
 * replaced by one the test answers. The park page's map has the same button
 * in its control stack, with the note above the map, where a picked course's
 * floating card on a phone cannot cover it.
 *
 * The course map draws the shared control stack (zoom pair, then Show my
 * location) and no MapLibre navigation group, so it has no compass.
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

/// `held` leaves the request open until the test calls `window.__answerLocation()`,
/// so the button can be seen while it waits.
async function answerGeolocation(page: Page, answer: { lat: number; lng: number } | 'refused' | 'held') {
	await page.addInitScript((given) => {
		Object.defineProperty(navigator, 'geolocation', {
			configurable: true,
			value: {
				getCurrentPosition(ok: PositionCallback, fail?: PositionErrorCallback) {
					if (given === 'held') {
						(window as unknown as { __answerLocation: () => void }).__answerLocation = () =>
							ok({
								coords: { latitude: 36.1, longitude: -81.3, accuracy: 10 },
								timestamp: Date.now(),
							} as GeolocationPosition);
						return;
					}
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

	test('the zoom pair zooms the course map, which has no MapLibre compass or zoom group', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		const map = page.locator('.run-map');
		const startTag = map.getByRole('button', { name: 'Show the start on the map' });
		await expect(startTag).toBeVisible({ timeout: 15_000 });
		await expect(map.locator('.maplibregl-ctrl-compass')).toHaveCount(0);
		await expect(map.locator('.maplibregl-ctrl-zoom-in')).toHaveCount(0);
		await expect(map.getByTestId('run-map-controls')).toBeVisible();
		await expectStackSeat(map.getByTestId('run-map-controls'));

		await startTag.click();
		await expect(map).toHaveAttribute('data-map-target', 'start', { timeout: 10_000 });
		const start = Number(await map.getAttribute('data-map-zoom'));

		await map.getByTestId('run-map-zoom-out').click();
		await expect.poll(async () => Number(await map.getAttribute('data-map-zoom')), { timeout: 10_000 }).toBeLessThan(start);
		const out = Number(await map.getAttribute('data-map-zoom'));
		await map.getByTestId('run-map-zoom-in').click();
		await expect.poll(async () => Number(await map.getAttribute('data-map-zoom')), { timeout: 10_000 }).toBeGreaterThan(out);
	});

	test('Show my location is busy while the browser answers', async ({ page }) => {
		await answerGeolocation(page, 'held');
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		const map = page.locator('.run-map');
		const locate = map.getByTestId('run-map-locate');
		await expect(locate).toHaveAccessibleName('Show my location', { timeout: 15_000 });
		await expect(locate).toHaveAttribute('aria-busy', 'false');
		await locate.click();
		await expect(locate).toHaveAttribute('aria-busy', 'true');
		await expect(locate).toBeDisabled();
		await page.waitForFunction(() => '__answerLocation' in window);
		await page.evaluate(() => (window as unknown as { __answerLocation: () => void }).__answerLocation());
		await expect(map.getByTestId('map-reader-place')).toBeVisible({ timeout: 10_000 });
		await expect(locate).toHaveAttribute('aria-busy', 'false');
		await expect(locate).toBeEnabled();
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

test.describe('park page map: where I am', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('Show my location marks the place on the park map without zooming out', async ({ page }) => {
		await answerGeolocation(page, { lat: LAT + 400 / M_PER_DEG_LAT, lng: LNG });
		await page.goto(`/parks/us-va/${PARK_SLUG}`);
		const map = page.getByTestId('park-overview-map');
		await expect(map).toBeVisible({ timeout: 15_000 });
		await expect(map.locator('canvas')).toBeVisible({ timeout: 15_000 });
		await expect(map.getByTestId('map-reader-place')).toHaveCount(0);
		const locate = page.getByTestId('park-overview-map-locate');
		await expect(locate).toHaveAccessibleName('Show my location');
		await locate.click();
		await expect(map.getByTestId('map-reader-place')).toBeVisible({ timeout: 10_000 });
		await expect(locate).toHaveAttribute('aria-busy', 'false');
		await expect(page.getByTestId('park-locate-note')).toHaveCount(0);
	});

	test('a refused location is a note above the map, clear of the floating card on a phone', async ({ page }) => {
		await page.setViewportSize({ width: 390, height: 844 });
		await answerGeolocation(page, 'refused');
		await page.goto(`/parks/us-va/${PARK_SLUG}?course=5k`);
		const card = page.getByTestId('park-course-preview');
		await expect(card).toBeVisible({ timeout: 15_000 });
		const locate = page.getByTestId('park-overview-map-locate');
		await expect(locate).toBeVisible({ timeout: 15_000 });
		await locate.click();
		const note = page.getByTestId('park-locate-note');
		await expect(note).toContainText('Location is blocked for this site');
		await expect(note).toBeInViewport({ ratio: 1 });
		await expect
			.poll(async () => {
				const noteBox = await note.boundingBox();
				const cardBox = await card.boundingBox();
				return noteBox && cardBox ? cardBox.y - (noteBox.y + noteBox.height) : -1;
			})
			.toBeGreaterThanOrEqual(0);
		await expect(page.getByTestId('park-overview-map').getByTestId('map-reader-place')).toHaveCount(0);

		await page.getByTestId('park-course-preview-close').click();
		await expect(note).toHaveCount(0);
	});
});

/**
 * A locate the reader starts and then walks away from (decisions § 2938): the
 * browser's answer arrives after a client-side navigation has destroyed the
 * map that asked. The held request survives the navigation (`window` is the
 * same document, which `__answerLocation` still being there proves), and the
 * answer is released on the next page. It must land nowhere: no dot and no
 * camera move on the new page's map, and no error from the destroyed one.
 *
 * The new page's map never sees the old closure, so its assertions alone
 * would pass with the `destroyed` guard gone. The old map is watched too: a
 * handle on its canvas container (where MapLibre's `Marker.addTo` appends
 * the dot, and which outlives `map.remove()` detached) is taken before
 * leaving, and must still hold no dot once the answer has been handled.
 */
test.describe('a locate answered after its map page is left', () => {
	test.use({ storageState: USER_A.storageStatePath });

	type Held = { __answerLocation?: () => void };

	/// From the browser's callback to the dot, a map's showWhereIAm only
	/// resolves and awaits promises, so the whole of it runs in the microtasks
	/// the answer queues; those drain before the next animation frame, which
	/// is what this waits for.
	async function releaseAndSettle(page: Page) {
		expect(await page.evaluate(() => typeof (window as unknown as Held).__answerLocation)).toBe('function');
		await page.evaluate(async () => {
			(window as unknown as Held).__answerLocation!();
			await new Promise((r) => requestAnimationFrame(r));
		});
	}

	async function holdsDot(canvas: ElementHandle<HTMLElement | SVGElement>) {
		return canvas.evaluate((el) => el.querySelector('[data-testid="map-reader-place"]') !== null);
	}

	test('the course map (RunMap) drops the answer once the reader is back on the park page', async ({ page }) => {
		const errors: string[] = [];
		page.on('pageerror', (e) => errors.push(e.message));
		await answerGeolocation(page, 'held');
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		const courseMap = page.locator('.run-map');
		const locate = courseMap.getByTestId('run-map-locate');
		await expect(locate).toHaveAccessibleName('Show my location', { timeout: 15_000 });
		await locate.click();
		await expect(locate).toHaveAttribute('aria-busy', 'true');
		const oldCanvas = (await courseMap.locator('.maplibregl-canvas-container').elementHandle())!;

		await page.getByTestId('park-course-back').click();
		await expect(page).toHaveURL(new RegExp(`/parks/us-va/${PARK_SLUG}\\?course=5k$`));
		const parkMap = page.getByTestId('park-overview-map');
		await expect(parkMap.locator('canvas')).toBeVisible({ timeout: 15_000 });
		await expect(page.locator('.run-map')).toHaveCount(0);

		await releaseAndSettle(page);

		expect(await holdsDot(oldCanvas), 'the left course map drew the answer').toBe(false);
		await expect(page.getByTestId('map-reader-place')).toHaveCount(0);
		await expect(page.locator('[data-map-target="me"]')).toHaveCount(0);
		await expect(page.getByTestId('park-overview-map-locate')).toHaveAttribute('aria-busy', 'false');
		await expect(page.getByTestId('park-locate-note')).toHaveCount(0);
		expect(errors).toEqual([]);
	});

	test('the park map (ParkCoursesMap) drops the answer once the reader has opened a course', async ({ page }) => {
		const errors: string[] = [];
		page.on('pageerror', (e) => errors.push(e.message));
		await answerGeolocation(page, 'held');
		await page.goto(`/parks/us-va/${PARK_SLUG}?course=5k`);
		const parkMap = page.getByTestId('park-overview-map');
		await expect(parkMap.locator('canvas')).toBeVisible({ timeout: 15_000 });
		const locate = page.getByTestId('park-overview-map-locate');
		await expect(locate).toHaveAccessibleName('Show my location', { timeout: 15_000 });
		await locate.click();
		await expect(locate).toHaveAttribute('aria-busy', 'true');
		const oldCanvas = (await parkMap.locator('.maplibregl-canvas-container').elementHandle())!;

		await page.getByTestId('park-course-preview-open').click();
		await expect(page.getByRole('heading', { level: 1, name: COURSE_NAME })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-overview-map')).toHaveCount(0);
		const courseMap = page.locator('.run-map');
		await expect(courseMap.getByRole('button', { name: 'Show the start on the map' })).toBeVisible({ timeout: 15_000 });

		await releaseAndSettle(page);

		expect(await holdsDot(oldCanvas), 'the left park map drew the answer').toBe(false);
		await expect(page.getByTestId('map-reader-place')).toHaveCount(0);
		await expect(courseMap).not.toHaveAttribute('data-map-target', 'me');
		await expect(courseMap.getByTestId('run-map-locate')).toHaveAttribute('aria-busy', 'false');
		await expect(page.getByTestId('park-course-locate-note')).toHaveCount(0);
		expect(errors).toEqual([]);
	});
});
