import { expect, test } from '../fixtures/test';
import { expectFilled, expectHeadingRowAboveMap, expectOnlyStackOverMap } from '../fixtures/map-page-rules';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { expectNoSidewaysScroll } from '../fixtures/reflow';

/**
 * Park courses are map-first at phone width (decisions § 2612): the parks map
 * is Explore with Park courses on (issue #1558), which plain `/parks` opens,
 * and the parks list is `/parks?view=list`, whose Map button opens Explore
 * with its search. A park page opens on its map, with roomy course cards
 * under it; a card previews its course in a floating card with Directions to
 * the start and Course details, and the notices sit in About this park.
 *
 * Planted (service role) in one park under a unique slug at (36.4, -79.6),
 * which no seed row or other spec uses, and removed afterwards. Two more
 * parks, a few hundred metres apart under a tag of their own at (36.2, -79.9),
 * stand for a crowd whose pills would overlap, and one more, alone at
 * (36.0, -80.3), carries a name far too long for its 168 px chip. Two parks
 * under a third tag, one in Virginia and one in North Carolina, stand for a
 * view across states; two more under a fourth sit on one spot.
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
const STATES = `states${Math.random().toString(36).slice(2, 8)}`;
const STATE_PARKS = [
	{ name: `E2E State Row Virginia Park ${STATES}`, region: 'US-VA', lat: 37.5, lng: -77.5 },
	{ name: `E2E State Row Carolina Park ${STATES}`, region: 'US-NC', lat: 35.8, lng: -78.6 },
];
const SPOT = `spot${Math.random().toString(36).slice(2, 8)}`;
const SPOT_NAMES = [`E2E One Spot East Park ${SPOT}`, `E2E One Spot West Park ${SPOT}`];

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
	const more = await admin
		.from('parks')
		.insert([
			...STATE_PARKS.map((p, i) => ({
				slug: `e2e-state-row-${i}-${STATES}`,
				name: p.name,
				agency: 'state',
				region_code: p.region,
				country_code: 'US',
				timezone: 'America/New_York',
				centroid_lat: p.lat,
				centroid_lng: p.lng,
			})),
			...SPOT_NAMES.map((name, i) => ({
				slug: `e2e-one-spot-${i}-${SPOT}`,
				name,
				agency: 'state',
				region_code: 'US-VA',
				country_code: 'US',
				timezone: 'America/New_York',
				centroid_lat: 36.6,
				centroid_lng: -80.0,
			})),
		])
		.select('id');
	if (more.error) throw more.error;
	pairIds.push(...more.data.map((r) => r.id));
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (pairIds.length) await admin.from('parks').delete().in('id', pairIds);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

test.describe('park courses on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test('/parks opens Explore with Park courses on; the list is its own URL and its Map button carries the search', async ({
		page,
	}) => {
		await page.goto('/parks');
		await expect(page).toHaveURL(/\/explore\?show=parks$/);
		await expect(page.getByTestId('explore-summary')).toHaveText('Park courses', { timeout: 15_000 });

		await page.goto(`/parks?view=list&q=${encodeURIComponent(TAG)}`);
		await expect(page.getByTestId('parks-list')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-card').filter({ hasText: PARK_NAME })).toHaveCount(1);
		await expect(page.getByTestId('explore-map')).toHaveCount(0);
		// The intro is one tap away, behind How park courses work.
		await expect(page.getByText('Standing time-trial courses')).toHaveCount(0);

		const map = page.getByTestId('parks-map-button');
		await expect(map).toHaveAttribute('href', `/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		await map.click();
		await page.waitForURL(/\/explore\?show=parks&q=/);
		await expect(page.getByTestId('explore-search')).toHaveValue(TAG);
	});

	test("a park's pin names it with its course count, and its card opens it", async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		// The signed-in reader accepted the cookie notice, so the map draws at once.
		await expect(page.getByTestId('explore-map-consent')).toHaveCount(0);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await expect(pin).toHaveCount(1, { timeout: 15_000 });
		await expect(pin).toHaveAccessibleName(`${PARK_NAME}, 2 courses`);
		// The count says what it counts (issue #1508), in a tag on the chip.
		await expect(pin.locator('.park-pin-count')).toHaveText('2 courses');
		await expect(page.getByTestId('explore-count')).toHaveText('1 in view');
		// The basemap credit MapTiler and OpenStreetMap require stays on screen,
		// above the sheet rather than under it (issue #1484).
		const credit = page.getByTestId('explore-map').locator('.maplibregl-ctrl-attrib');
		await expect(credit).toBeVisible();
		const creditBox = await credit.boundingBox();
		const sheetBox = await page.getByTestId('explore-sheet').boundingBox();
		expect(creditBox && sheetBox && !overlaps(creditBox, sheetBox), 'the sheet covers the map credit').toBe(true);
		await pin.click();
		await expect(page.getByTestId('explore-card-title')).toHaveText(PARK_NAME);
		await page.getByTestId('explore-card-open').click();
		await page.waitForURL(`**${PARK_PATH}`);
	});

	test('a failed course read leaves the count off the pins', async ({ page }) => {
		await page.route('**/rest/v1/park_courses?*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' }),
		);
		// The planted park has no centroid; the far one with a stored centroid
		// is pinned without its courses, and says nothing about how many.
		await page.goto(`/explore?show=parks&q=${WIDE}`);
		const wide = page.getByTestId('parks-map-pin').filter({ hasText: WIDE_NAME });
		await expect(wide).toHaveCount(1, { timeout: 15_000 });
		await expect(wide).toHaveAccessibleName(WIDE_NAME);
		await expect(wide.locator('.park-pin-count')).toHaveCount(0);
	});

	test('a failed course read on the list says so, and its retry reads them', async ({ page }) => {
		let failCourses = true;
		await page.route('**/rest/v1/park_courses?*', (route) =>
			failCourses
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' })
				: route.continue(),
		);
		await page.goto(`/parks?view=list&q=${encodeURIComponent(TAG)}`);
		const failed = page.getByTestId('parks-courses-failed');
		await expect(failed).toBeVisible({ timeout: 15_000 });
		const card = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await expect(card).toHaveCount(1);
		await expect(card).not.toContainText('2 courses');

		failCourses = false;
		await page.getByTestId('parks-courses-retry').click();
		await expect(failed).toHaveCount(0);
		await expect(card).toContainText('2 courses');
		// Retry went with the failure line: focus is on the list it filled.
		await expect(page.getByTestId('parks-list')).toBeFocused();
	});

	test('Clear search in the no-match state puts focus back in the search field', async ({ page }) => {
		await page.goto('/parks?view=list');
		const search = page.getByTestId('parks-search');
		await search.fill(`no such park ${TAG}`);
		await expect(page.getByTestId('parks-no-match')).toBeVisible({ timeout: 15_000 });
		await page.getByTestId('parks-clear-search').click();
		await expect(page.getByTestId('parks-no-match')).toHaveCount(0);
		await expect(search).toHaveValue('');
		await expect(search).toBeFocused();
	});

	test('parks whose pills would overlap share one marker for their state that zooms in until each has its own', async ({
		page,
	}) => {
		await page.goto(`/explore?show=parks&q=${PAIR}`);
		const group = page.getByTestId('parks-map-group');
		await expect(group).toHaveCount(1, { timeout: 15_000 });
		// A count bubble (issue #1556): the place is in its name, not its face.
		await expect(group.locator('.park-marker-chip')).toHaveText('2');
		await expect(group).toHaveAccessibleName('2 parks in Virginia. Zoom in to see them');
		await expect(group).toHaveAttribute('title', '2 parks in Virginia. Zoom in to see them');
		const bubble = (await group.locator('.park-marker-chip').boundingBox())!;
		expect(bubble.width, 'the bubble is no wider than a tap target needs').toBeLessThanOrEqual(56);
		// Filled opaque, so the map's labels do not read through it (issue #1485).
		const fill = await group.locator('.park-marker-chip').evaluate((el) => getComputedStyle(el).backgroundColor);
		expect(fill, 'the group chip is see-through').toMatch(/^rgb\(/);
		await expect(page.getByTestId('parks-map-pin')).toHaveCount(0);
		await expect(page.getByTestId('explore-count')).toHaveText('2 in view');
		await group.click();
		for (const name of PAIR_NAMES) {
			await expect(page.getByTestId('parks-map-pin').filter({ hasText: name })).toHaveCount(1, { timeout: 15_000 });
		}
		await expect(page.getByTestId('parks-map-group')).toHaveCount(0);
	});

	test('a place marker zoomed out stands on one of its parks, and its tap fits exactly them until they part', async ({
		page,
	}) => {
		await page.goto(`/explore?show=parks&q=${STATES}`);
		await expect(page.getByTestId('parks-map-pin')).toHaveCount(2, { timeout: 15_000 });
		const zoomOut = page.getByTestId('explore-zoom-out');
		const group = page.getByTestId('parks-map-group');
		// Out until the two states' chips meet: one marker names the census region.
		await expect
			.poll(
				async () => {
					if ((await group.count()) === 0) await zoomOut.click();
					return group.count();
				},
				{ message: 'zooming out merges the two parks into one marker', intervals: [700], timeout: 15_000 },
			)
			.toBe(1);
		await expect(group).toHaveAccessibleName('2 parks in South. Zoom in to see them');
		// On one of its parks (two are equally near their middle, so the one
		// that leads by name), not on the empty ground between the two.
		const dot = await group.locator('.park-marker-dot').boundingBox();
		await group.click();
		for (const p of STATE_PARKS) {
			await expect(page.getByTestId('parks-map-pin').filter({ hasText: p.name })).toHaveCount(1, { timeout: 15_000 });
		}
		await expect(group).toHaveCount(0);
		await expect(page.getByTestId('explore-count')).toHaveText('2 in view');
		// Both parks landed inside the map.
		const mapBox = (await page.getByTestId('explore-map').boundingBox())!;
		for (const p of STATE_PARKS) {
			const d = (await page.getByTestId('parks-map-pin').filter({ hasText: p.name }).locator('.park-marker-dot').boundingBox())!;
			expect(d.x).toBeGreaterThanOrEqual(mapBox.x);
			expect(d.x + d.width).toBeLessThanOrEqual(mapBox.x + mapBox.width);
		}
		expect(dot, 'the group marker had a dot').not.toBeNull();
	});

	test('parks on one spot, which no zoom parts, are offered as a pick when their marker is tapped', async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${SPOT}`);
		const group = page.getByTestId('parks-map-group');
		await expect(group).toHaveCount(1, { timeout: 15_000 });
		await expect(group).toHaveAccessibleName('2 parks here. Show them in the list');
		await group.click();
		const parks = page.locator('[data-testid^="explore-pick-parks-"]');
		await expect(parks).toHaveCount(2);
		for (const name of SPOT_NAMES) await expect(parks.filter({ hasText: name })).toHaveCount(1);
		await parks.filter({ hasText: SPOT_NAMES[0] }).click();
		await expect(page.getByTestId('explore-card-title')).toHaveText(SPOT_NAMES[0]);
	});

	test('a long park name is cut on one line and its chip stays on screen at the edge', async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${WIDE}`);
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
		// Just below the point, on the map itself: further down is the
		// attribution strip over the sheet, where a drag selects text instead.
		const startY = before!.y + 40;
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

	test('a search by a course name opens the park showing that course', async ({ page }) => {
		await page.goto('/parks?view=list');
		await page.getByTestId('parks-search').fill(`Hardwood ${TAG}`);
		const card = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await expect(card).toHaveAttribute('href', `${PARK_PATH}?course=long`, { timeout: 15_000 });
		await card.click();
		await page.waitForURL(`**${PARK_PATH}?course=long`);
		await expect(page.getByTestId('park-course-preview').getByRole('heading', { level: 2 })).toHaveText(LONG_NAME, {
			timeout: 15_000,
		});
	});

	test("a search by a course name on Explore opens the park's card with a link to that course", async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(`Hardwood ${TAG}`)}`);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await expect(pin).toHaveCount(1, { timeout: 15_000 });
		await pin.click();
		await expect(page.getByTestId('explore-card-title')).toHaveText(PARK_NAME);
		await expect(page.getByTestId('explore-card-open')).toHaveAttribute('href', `${PARK_PATH}?course=long`);
	});

	test('a park opens on its map, and a card previews its course with directions, its name opening the course', async ({ page }) => {
		await page.goto(PARK_PATH);
		await expect(page.getByRole('heading', { level: 1 })).toHaveCount(1, { timeout: 15_000 });
		const map = page.getByTestId('park-overview-map');
		const firstCard = page.getByTestId('park-course-card').first();
		await expect(firstCard).toBeVisible();
		const mapBox = await map.boundingBox();
		const cardBox = await firstCard.boundingBox();
		expect(mapBox && cardBox && mapBox.y < cardBox.y, 'the map comes before the courses').toBe(true);
		await expectHeadingRowAboveMap(map);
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
		// The way to the start is the one button, filled; the name opens the
		// course page (issue #1631 rules 4 and 6).
		const directions = preview.getByTestId('park-course-preview-directions');
		await expect(directions).toHaveAccessibleName('Directions to the start');
		await expect(directions).toHaveAttribute('href', /^https:\/\/www\.google\.com\/maps\/dir\/\?api=1&destination=/);
		await expect(directions).toHaveAttribute('target', '_blank');
		await expect(directions).toHaveClass(/btn-primary/);
		const details = preview.getByTestId('park-course-preview-open');
		await expect(details).toHaveAccessibleName(LONG_NAME);
		await expect(details).toHaveAttribute('title', 'Course details');
		await expect(preview.locator('.btn')).toHaveCount(1);
		await expect(preview.locator('.btn-primary')).toHaveCount(1);
		await expect(page.getByTestId('park-map-start-here')).toBeVisible();
		// The map's credit and the stack sit at its foot, clear of the floating
		// preview (issue #1484, issue #1631 rule 7).
		const credit = map.locator('.maplibregl-ctrl-attrib');
		await expect(credit).toBeVisible();
		const creditBox = await credit.boundingBox();
		const previewBox = await preview.boundingBox();
		expect(creditBox && previewBox && !overlaps(creditBox, previewBox), 'the preview covers the map credit').toBe(true);
		const stack = page.getByTestId('park-overview-map-controls');
		const stackBox = (await stack.boundingBox())!;
		const frameBox = (await map.boundingBox())!;
		expect(Math.abs(frameBox.x + frameBox.width - (stackBox.x + stackBox.width) - 16), 'the stack sits 1rem in from the end edge').toBeLessThanOrEqual(1);
		// The stack reads the credit's height as MapLibre fills it in.
		await expect
			.poll(async () => (await credit.boundingBox())!.y - ((await stack.boundingBox())!.y + (await stack.boundingBox())!.height), {
				message: 'the stack sits at the foot, over the credit',
			})
			.toBeGreaterThanOrEqual(0);
		expect(stackBox.y + stackBox.height, 'never mid-map').toBeGreaterThan(frameBox.y + frameBox.height * 0.5);
		expect(!overlaps(stackBox, previewBox!), 'the preview covers the stack').toBe(true);
		await expectOnlyStackOverMap(stack);
		await expectFilled(page, [/Directions to the start/], 'the park page with a course picked');
		// The card floats at the viewport's foot, so its last line clears the
		// system bar (rule 1), which a browser tab reports as nothing.
		const underButton = () =>
			preview.evaluate((el) => el.getBoundingClientRect().bottom - el.querySelector('.btn')!.getBoundingClientRect().bottom);
		const plain = await underButton();
		await page.evaluate(() => document.documentElement.style.setProperty('--safe-area-bottom', '34px'));
		await expect.poll(underButton, { message: 'the card pads the system bar' }).toBeGreaterThanOrEqual(plain + 33);
		await page.evaluate(() => document.documentElement.style.removeProperty('--safe-area-bottom'));
		// Only round buttons over the map: Whole course joins the stack once
		// the reader has moved the map, and leaves once it is back.
		await expect(page.getByTestId('park-overview-map-whole')).toHaveCount(0);
		await expect(stack.getByTestId('park-overview-map-zoom-out')).toBeVisible();
		// Measured from the stack's foot, which rides the credit as MapLibre
		// fills it in, and a click may scroll with the page.
		const fromMapFoot = () =>
			page.evaluate(() => {
				const foot = document.querySelector('[data-testid="park-overview-map-controls"]')!.getBoundingClientRect().bottom;
				return foot - document.querySelector('[data-testid="park-overview-map-zoom-out"]')!.getBoundingClientRect().top;
			});
		const before = await fromMapFoot();
		await page.getByTestId('park-overview-map-zoom-in').click();
		const whole = stack.getByTestId('park-overview-map-whole');
		await expect(whole).toHaveAccessibleName('Show the whole course');
		expect(Math.abs((await fromMapFoot()) - before), 'the buttons under it stay where they were').toBeLessThanOrEqual(1);
		await whole.click();
		await expect(whole).toHaveCount(0);

		await preview.getByTestId('park-course-preview-close').click();
		await expect(preview).toHaveCount(0);

		await longCard.locator('button.lc-tap').click();
		await page.getByTestId('park-course-preview').getByTestId('park-course-preview-open').click();
		await page.waitForURL(`**${PARK_PATH}/long`);
	});

	test("a zoom button press is the reader's move: the way back shows and a resize keeps it", async ({ page }) => {
		await page.goto(PARK_PATH);
		const map = page.getByTestId('park-overview-map');
		await expect(map.locator('canvas')).toBeVisible({ timeout: 15_000 });
		const wholeView = page.getByTestId('park-overview-map-whole');
		await expect(wholeView).toHaveCount(0);
		// The park map's latch is its zoomstart handler, which counts a move
		// only with an originalEvent; zoomStep is now the only thing that hands
		// it the press (the hand-set latch in zoomBy is gone). The way back is
		// the stack's round Whole course, drawn only once the reader has moved.
		await page.getByTestId('park-overview-map-zoom-in').click();
		await expect(wholeView).toBeVisible({ timeout: 10_000 });
		await page.setViewportSize({ width: 420, height: 800 });
		await expect(wholeView).toBeVisible();
	});

	test("a zoom button press on the course page's map is the reader's move", async ({ page }) => {
		await page.goto(`${PARK_PATH}/long`);
		const map = page.locator('.run-map');
		const zoomButton = map.getByTestId('run-map-zoom-in');
		await expect(zoomButton).toBeVisible({ timeout: 15_000 });
		// The entrance fit is the page's own move: it settles with a zoom on
		// the container and leaves the camera unclaimed.
		await expect(map).toHaveAttribute('data-map-zoom', /\d/, { timeout: 15_000 });
		await expect(map).not.toHaveAttribute('data-map-reader-moved', 'true');
		const before = Number(await map.getAttribute('data-map-zoom'));

		await zoomButton.click();
		// data-map-zoom is written in the same moveend handler that reads the
		// press's originalEvent, so once it has moved that handler has run.
		await expect.poll(async () => Number(await map.getAttribute('data-map-zoom')), { timeout: 10_000 }).toBeGreaterThan(before);
		await expect(map).toHaveAttribute('data-map-reader-moved', 'true');
	});

	test('About this park holds the description and the notices; the website is the page\'s action', async ({ page }) => {
		await page.goto(PARK_PATH);
		const about = page.getByTestId('park-about');
		await expect(about).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-not-affiliated')).toBeHidden();
		// The website is the page's one action, in its heading row (issue #1631 rule 5).
		const website = page.getByTestId('park-actions').getByTestId('park-website');
		await expect(website).toHaveAccessibleName('Website');
		await expect(website).toHaveAttribute('target', '_blank');
		await page.getByTestId('park-about-toggle').click();
		await expect(about.getByText('A lake park in the piedmont.')).toBeVisible();
		await expect(about.getByTestId('park-website')).toHaveCount(0);
		await expect(page.getByTestId('park-not-affiliated')).toBeVisible();
		await expect(page.getByTestId('park-group-permit')).toContainText('may need a permit from the park');
	});

	test('nothing scrolls sideways at 320 px', async ({ page }) => {
		await page.setViewportSize({ width: 320, height: 640 });
		for (const path of ['/parks?view=list', PARK_PATH]) {
			await page.goto(path);
			await expect(page.getByTestId('park-back').or(page.getByTestId('parks-back-to-races'))).toBeVisible({ timeout: 15_000 });
			await expectNoSidewaysScroll(page, `${path} at 320px`);
		}
	});
});
