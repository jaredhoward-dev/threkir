import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Park courses are map-first at phone width (decisions § 2612): the index is
 * a map of parks with a "List · N parks" button whose list is its own view
 * (back returns to the map), and a park page opens on its map, with roomy
 * course cards under it; a card previews its course in a floating card with
 * See the route and Board, and the notices sit in About this park.
 *
 * Planted (service role) in one park under a unique slug at (36.4, -79.6),
 * which no seed row or other spec uses, and removed afterwards. Two more
 * parks, a few hundred metres apart under a tag of their own at (36.2, -79.9),
 * stand for a crowd whose pills would overlap, and one more, alone at
 * (36.0, -80.3), carries a name far too long for its 168 px chip.
 *
 * The markers are design B (decisions § 2663, issue #1508): a chip over a
 * stem and a dot, the park chip naming its course count in words.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 36.4;
const LNG = -79.6;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-mapfirst-park-${TAG}`;
const PARK_NAME = `E2E Map First State Park ${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;
const LONG_NAME = `The Very Long Lakeside And Ridge Connector Loop Through The Old Hardwood Forest ${TAG}`;

const PAIR = `pair${Math.random().toString(36).slice(2, 8)}`;
const PAIR_NAMES = [`E2E Crowded North Park ${PAIR}`, `E2E Crowded South Park ${PAIR}`];
const WIDE = `wide${Math.random().toString(36).slice(2, 8)}`;
const WIDE_NAME = `E2E The Long Lakeside And Ridge State Recreation Area ${WIDE}`;

let parkId: string | null = null;
const pairIds: string[] = [];

type Box = { x: number; y: number; width: number; height: number };
const overlaps = (a: Box, b: Box) =>
	a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: PARK_NAME,
			description: 'A lake park in the piedmont.',
			website_url: 'https://example.org/park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const [i, c] of [
		{ slug: 'long', name: LONG_NAME, distanceM: 6_400 },
		{ slug: 'short', name: `Short Loop ${TAG}`, distanceM: 2_000 },
	].entries()) {
		const lng = LNG + i * 0.01;
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: LAT, lng },
					{ lat: LAT + 800 / M_PER_DEG_LAT, lng },
					{ lat: LAT + 800 / M_PER_DEG_LAT, lng: lng + 0.005 },
					{ lat: LAT, lng },
				],
				distance_m: c.distanceM,
				elevation_m: 40,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentIds.push(seg.data.id);
		const course = await admin.from('park_courses').insert({
			park_id: parkId,
			global_segment_id: seg.data.id,
			slug: c.slug,
			course_shape: 'loop',
			geometry_source: 'osm',
			checkpoints: [],
		});
		if (course.error) throw course.error;
	}
	for (const [i, name] of PAIR_NAMES.entries()) {
		const pair = await admin
			.from('parks')
			.insert({
				slug: `e2e-crowded-${i}-${PAIR}`,
				name,
				agency: 'state',
				region_code: 'US-VA',
				country_code: 'US',
				timezone: 'America/New_York',
				centroid_lat: 36.2 - i * 0.004,
				centroid_lng: -79.9 - i * 0.004,
			})
			.select('id')
			.single();
		if (pair.error) throw pair.error;
		pairIds.push(pair.data.id);
	}
	const wide = await admin
		.from('parks')
		.insert({
			slug: `e2e-wide-${WIDE}`,
			name: WIDE_NAME,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			centroid_lat: 36.0,
			centroid_lng: -80.3,
		})
		.select('id')
		.single();
	if (wide.error) throw wide.error;
	pairIds.push(wide.data.id);
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (pairIds.length) await admin.from('parks').delete().in('id', pairIds);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

test.describe('park courses on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test('the index is a map; List opens the parks as a list and back returns to the map', async ({ page }) => {
		await page.goto('/parks');
		const list = page.getByTestId('parks-list-button');
		await expect(list).toBeVisible({ timeout: 15_000 });
		await expect(list).toHaveText(/List · \d+ parks?/);
		await expect(page.getByTestId('parks-search')).toBeVisible();
		await expect(page.getByTestId('parks-list')).toBeHidden();
		// The intro is one tap away, behind How park courses work.
		await expect(page.getByText('Standing time-trial courses')).toHaveCount(0);

		await list.click();
		await expect(page).toHaveURL(/\/parks\?view=list$/);
		await expect(page.getByTestId('parks-list')).toBeVisible();
		await expect(page.getByTestId('parks-list-button')).toBeHidden();

		await page.goBack();
		await expect(page).toHaveURL(/\/parks$/);
		await expect(page.getByTestId('parks-list-button')).toBeVisible();
		await expect(page.getByTestId('parks-list')).toBeHidden();

		await page.getByTestId('parks-list-button').click();
		await page.getByTestId('parks-map-button').click();
		await expect(page).toHaveURL(/\/parks$/);
		await expect(page.getByTestId('parks-list-button')).toBeVisible();
	});

	test("a park's pin names it with its course count and opens it", async ({ page }) => {
		await page.goto(`/parks?q=${encodeURIComponent(TAG)}`);
		// The signed-in reader accepted the cookie notice, so the map draws at once.
		await expect(page.getByTestId('parks-map-consent')).toHaveCount(0);
		await expect(page.getByTestId('parks-near-me')).toBeVisible();
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await expect(pin).toHaveCount(1, { timeout: 15_000 });
		await expect(pin).toHaveAccessibleName(`${PARK_NAME}, 2 courses`);
		// The count says what it counts (issue #1508), in a tag on the chip.
		await expect(pin.locator('.park-pin-count')).toHaveText('2 courses');
		await expect(page.getByTestId('parks-list-button')).toHaveText(/List · 1 park$/);
		// The basemap credit MapTiler and OpenStreetMap require stays on screen,
		// above the List button rather than under it (issue #1484).
		const credit = page.getByTestId('parks-map').locator('.maplibregl-ctrl-attrib');
		await expect(credit).toBeVisible();
		const creditBox = await credit.boundingBox();
		const listBox = await page.getByTestId('parks-list-button').boundingBox();
		expect(creditBox && listBox && !overlaps(creditBox, listBox), 'the List button covers the map credit').toBe(true);
		await pin.click();
		await page.waitForURL(`**${PARK_PATH}`);
	});

	test('a failed course read leaves the count off the pins, says so, and its retry reads them', async ({ page }) => {
		let failCourses = true;
		await page.route('**/rest/v1/park_courses?*', (route) =>
			failCourses
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' })
				: route.continue(),
		);
		await page.goto(`/parks?q=${encodeURIComponent(TAG)}`);
		const failed = page.getByTestId('parks-courses-failed');
		await expect(failed).toBeVisible({ timeout: 15_000 });
		// The planted park has no centroid; the far one with a stored centroid
		// is pinned without its courses, and says nothing about how many.
		await page.getByTestId('parks-search').fill(WIDE);
		const wide = page.getByTestId('parks-map-pin').filter({ hasText: WIDE_NAME });
		await expect(wide).toHaveCount(1, { timeout: 15_000 });
		await expect(wide).toHaveAccessibleName(WIDE_NAME);
		await expect(wide.locator('.park-pin-count')).toHaveCount(0);

		failCourses = false;
		await page.getByTestId('parks-search').fill(TAG);
		await page.getByTestId('parks-courses-retry').click();
		await expect(failed).toHaveCount(0);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await expect(pin).toHaveAccessibleName(`${PARK_NAME}, 2 courses`);
	});

	test('parks whose pills would overlap share one "2 parks" button that zooms in until each has its own', async ({
		page,
	}) => {
		await page.goto(`/parks?q=${PAIR}`);
		const group = page.getByTestId('parks-map-group');
		await expect(group).toHaveCount(1, { timeout: 15_000 });
		await expect(group.locator('.park-group-count')).toHaveText('2');
		await expect(group.locator('.park-group-noun')).toHaveText('parks');
		await expect(group).toHaveAccessibleName('2 parks here. Zoom in to see them');
		// Filled opaque, so the map's labels do not read through it (issue #1485).
		const fill = await group.locator('.park-marker-chip').evaluate((el) => getComputedStyle(el).backgroundColor);
		expect(fill, 'the group chip is see-through').toMatch(/^rgb\(/);
		await expect(page.getByTestId('parks-map-pin')).toHaveCount(0);
		await expect(page.getByTestId('parks-list-button')).toHaveText(/List · 2 parks$/);
		await group.click();
		for (const name of PAIR_NAMES) {
			await expect(page.getByTestId('parks-map-pin').filter({ hasText: name })).toHaveCount(1, { timeout: 15_000 });
		}
		await expect(page.getByTestId('parks-map-group')).toHaveCount(0);
	});

	test('a long park name is cut on one line and its chip stays on screen at the edge', async ({ page }) => {
		await page.goto(`/parks?q=${WIDE}`);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: WIDE_NAME });
		await expect(pin).toHaveCount(1, { timeout: 15_000 });
		await expect(pin).toHaveAccessibleName(`${WIDE_NAME}, 0 courses`);
		const chip = pin.locator('.park-marker-chip');
		const name = pin.locator('.park-pin-name');
		const cut = await name.evaluate((el) => el.scrollWidth > el.clientWidth && el.scrollHeight <= el.clientHeight + 1);
		expect(cut, 'the long name is ellipsized on one line').toBe(true);
		const fresh = await chip.boundingBox();
		expect(fresh!.width, 'the chip keeps to its 168 px').toBeLessThanOrEqual(168.5);
		expect(fresh!.height).toBeGreaterThanOrEqual(44);

		// Drag the park's point to near the right edge: the chip slides in, the dot stays on the point.
		const dot = pin.locator('.park-marker-dot');
		const before = await dot.boundingBox();
		const startX = before!.x;
		const startY = before!.y + 120;
		await page.mouse.move(startX, startY);
		await page.mouse.down();
		// 28 px in from the edge: past the 8 px margin plus the chip's 16 px stem inset (§ 2663).
		await page.mouse.move(startX + (362 - startX) / 2, startY, { steps: 5 });
		await page.mouse.move(362, startY, { steps: 5 });
		// Held still past MapLibre's 160 ms inertia window before letting go,
		// so the drag ends where it was put: released while moving, the map
		// glides on and carried the point to 387, where the chip's stem-capped
		// slide can no longer keep it inside (403 px on a 390 px screen).
		await page.waitForTimeout(300);
		await page.mouse.up();
		await expect
			.poll(async () => (await dot.boundingBox())!.x, { message: 'the point moved to the right edge' })
			.toBeGreaterThan(340);
		// Wait until the marker is still, then read the three boxes in one frame:
		// separate reads straddled a moving frame and put the dot 2.6 px and
		// 4.9 px off its own marker in CI.
		let last = Number.NaN;
		await expect
			.poll(
				async () => {
					const x = (await dot.boundingBox())!.x;
					const still = x === last;
					last = x;
					return still;
				},
				{ message: 'the map came to rest', intervals: [250] },
			)
			.toBe(true);
		const { box, anchor, dotBox } = await pin.evaluate((el) => {
			const rect = (e: Element) => {
				const r = e.getBoundingClientRect();
				return { x: r.x, width: r.width };
			};
			return {
				box: rect(el.querySelector('.park-marker-chip')!),
				anchor: rect(el),
				dotBox: rect(el.querySelector('.park-marker-dot')!),
			};
		});
		expect(box.x, 'the chip stays inside the left edge').toBeGreaterThanOrEqual(0);
		expect(box.x + box.width, 'the chip stays inside the right edge').toBeLessThanOrEqual(390);
		// The dot stays on the point: MapLibre anchors the marker's own box
		// bottom-centre on it, and only the chip inside slides.
		const anchorX = anchor.x + anchor.width / 2;
		expect(Math.abs(dotBox.x + dotBox.width / 2 - anchorX), 'the dot is on the point').toBeLessThan(1);
		expect(box.x + box.width / 2, 'the chip slid in from the edge').toBeLessThan(anchorX - 1);
	});

	test('a search finds the park in the list view and its card opens it', async ({ page }) => {
		await page.goto('/parks?view=list');
		await page.getByTestId('parks-search').fill(TAG);
		const card = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await expect(card).toHaveCount(1, { timeout: 15_000 });
		await card.click();
		await page.waitForURL(`**${PARK_PATH}`);
		await expect(page.getByRole('heading', { level: 1, name: PARK_NAME })).toBeVisible();
	});

	test('a park opens on its map, and a card previews its course with Board', async ({ page }) => {
		await page.goto(PARK_PATH);
		await expect(page.getByRole('heading', { level: 1 })).toHaveCount(1, { timeout: 15_000 });
		const map = page.getByTestId('park-overview-map');
		const firstCard = page.getByTestId('park-course-card').first();
		await expect(firstCard).toBeVisible();
		const mapBox = await map.boundingBox();
		const cardBox = await firstCard.boundingBox();
		expect(mapBox && cardBox && mapBox.y < cardBox.y, 'the map comes before the courses').toBe(true);
		expect(mapBox!.height, 'the map takes a good share of the screen').toBeGreaterThan(844 * 0.3);

		// The whole long name reads on its card, never cut.
		const longCard = page.getByTestId('park-course-card').filter({ hasText: 'Connector Loop' });
		const title = longCard.locator('.list-card-title');
		await expect(title).toHaveText(LONG_NAME);
		const fits = await title.evaluate((el) => el.scrollHeight <= el.clientHeight + 1 && el.scrollWidth <= el.clientWidth + 1);
		expect(fits, 'the name is not clipped').toBe(true);
		await expect(longCard.getByTestId('park-course-distance')).toContainText('6.4 km');

		await longCard.locator('button.lc-tap').click();
		const preview = page.getByTestId('park-course-preview');
		await expect(preview).toBeVisible();
		await expect(preview.getByRole('heading', { level: 2 })).toHaveText(LONG_NAME);
		const board = preview.getByTestId('park-course-preview-open');
		await expect(board).toHaveAccessibleName('Board');
		// No official route planted, so there is nothing to see on /routes.
		await expect(preview.getByTestId('park-course-preview-route')).toHaveCount(0);
		await expect(page.getByTestId('park-map-start-here')).toBeVisible();
		// The map's credit sits on its top edge, clear of the floating preview (issue #1484).
		const credit = map.locator('.maplibregl-ctrl-attrib');
		await expect(credit).toBeVisible();
		const creditBox = await credit.boundingBox();
		const previewBox = await preview.boundingBox();
		expect(creditBox && previewBox && !overlaps(creditBox, previewBox), 'the preview covers the map credit').toBe(true);

		await preview.getByTestId('park-course-preview-close').click();
		await expect(preview).toHaveCount(0);

		await longCard.locator('button.lc-tap').click();
		await page.getByTestId('park-course-preview').getByTestId('park-course-preview-open').click();
		await page.waitForURL(`**${PARK_PATH}/long`);
	});

	test('About this park holds the description, the website and the notices', async ({ page }) => {
		await page.goto(PARK_PATH);
		const about = page.getByTestId('park-about');
		await expect(about).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-not-affiliated')).toBeHidden();
		await page.getByTestId('park-about-toggle').click();
		await expect(about.getByText('A lake park in the piedmont.')).toBeVisible();
		await expect(page.getByTestId('park-website')).toHaveAccessibleName('Website');
		await expect(page.getByTestId('park-not-affiliated')).toBeVisible();
		await expect(page.getByTestId('park-group-permit')).toContainText('may need a permit from the park');
	});

	test('nothing scrolls sideways at 320 px', async ({ page }) => {
		await page.setViewportSize({ width: 320, height: 640 });
		for (const path of ['/parks', '/parks?view=list', PARK_PATH]) {
			await page.goto(path);
			await expect(page.getByTestId('park-back').or(page.getByTestId('parks-back-to-races'))).toBeVisible({ timeout: 15_000 });
			const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
			expect(overflow, `${path} scrolls sideways`).toBeLessThanOrEqual(0);
		}
	});
});
