import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { expectFilled, expectHeadingRowAboveMap, expectOnlyStackOverMap } from '../fixtures/map-page-rules';

import { originOf } from '../fixtures/base-url';
import { getAdminClient } from '../fixtures/local-supabase';
import { expectStackSeat } from '../fixtures/map-seat';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * The park course pages as the owner reviewed them (issue #1352): a park's
 * courses sorted by distance with readable distances and a laps chip, the
 * list card's course count and distance range, the course page's map key,
 * its one credit line, its one primary action, an empty board that invites a
 * first run with its filters hidden, and the notices callout: the times
 * notice on every course and the give-way note on a course an organised group
 * shares (decisions § 2460), and the start and finish to copy or get
 * directions to. A trail (`parks.kind = 'trail'`, decisions § 2581) reads
 * "Trail" on its card and page in place of its agency.
 *
 * Every row is planted (service role) in one park under a unique slug, at
 * (37.4, -78.4), which no seed row or other spec uses, and removed afterwards.
 * The verified-badge test plants its own park beside it, so the boards above
 * stay empty.
 */

const M_PER_DEG_LAT = 111_320;
const BASE_LAT = 37.4;
const LNG = -78.4;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-pages-park-${TAG}`;
const PARK_NAME = `E2E Pages State Park ${TAG}`;
const CREDIT = `© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP ${TAG}`;
const TRAIL_SLUG = `e2e-pages-trail-${TAG}`;
const TRAIL_NAME = `E2E Pages Trail ${TAG}`;

// Alphabetical order would be Beaver, 10 km, 50 km, 5 km, Half: the page must
// not list them that way.
const COURSES = [
	{ slug: 'beaver-lake', name: `Beaver Lake Trail ${TAG}`, distanceM: 7_400, laps: 1, shape: 'loop' },
	{ slug: '10k', name: `10 km ${TAG}`, distanceM: 10_000, laps: 2, shape: 'loop' },
	{ slug: '50k', name: `50 km ${TAG}`, distanceM: 50_000, laps: null, shape: 'point_to_point' },
	{ slug: '5k', name: `5 km ${TAG}`, distanceM: 5_000, laps: 1, shape: 'loop' },
	{ slug: 'half', name: `Half marathon ${TAG}`, distanceM: 21_100, laps: null, shape: 'out_and_back' },
] as const;

type Box = { x: number; y: number; width: number; height: number };

/**
 * Every box read in one pass, in page coordinates, once the page has stopped
 * moving: the boards load after the course, and a box read before they land
 * sits where a later one will not.
 */
/** The test ids in the order the document holds them, which is the order a
 *  keyboard and a screen reader follow. */
async function documentOrder(page: Page, ids: string[]): Promise<string[]> {
	return page.evaluate(
		(testids) =>
			[...testids].sort((a, b) => {
				const first = document.querySelector(`[data-testid="${a}"]`)!;
				const second = document.querySelector(`[data-testid="${b}"]`)!;
				return first.compareDocumentPosition(second) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1;
			}),
		ids,
	);
}

async function settledBoxes(page: Page, ids: string[]): Promise<Box[]> {
	for (const id of ids) await expect(page.getByTestId(id)).toBeVisible({ timeout: 15_000 });
	const read = () =>
		page.evaluate(
			(testids) =>
				testids.map((id) => {
					const r = document.querySelector(`[data-testid="${id}"]`)!.getBoundingClientRect();
					return { x: r.x + window.scrollX, y: r.y + window.scrollY, width: r.width, height: r.height };
				}),
			ids,
		);
	let last = await read();
	await expect
		.poll(
			async () => {
				const next = await read();
				const same = JSON.stringify(next) === JSON.stringify(last);
				last = next;
				return same;
			},
			{ message: 'the page stops moving', intervals: [250], timeout: 10_000 },
		)
		.toBe(true);
	return last;
}

let parkId: string | null = null;
let trailId: string | null = null;
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: PARK_NAME,
			kind: 'park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-pages-park',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const [i, c] of COURSES.entries()) {
		const lng = LNG + i * 0.01;
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				description: 'Run it clockwise.',
				// The half runs out and back, so the trigger derives its finish
				// line at its start, facing the other way.
				waypoints: [
					{ lat: BASE_LAT, lng },
					{ lat: BASE_LAT + 1000 / M_PER_DEG_LAT, lng },
					...(c.shape === 'out_and_back' ? [{ lat: BASE_LAT, lng }] : []),
				],
				distance_m: c.distanceM,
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
			course_shape: c.shape,
			geometry_source: 'osm',
			// The half's last checkpoint is its turn, at the far end of the line.
			checkpoints:
				c.shape === 'out_and_back'
					? [
							{ lat: BASE_LAT + 500 / M_PER_DEG_LAT, lng },
							{ lat: BASE_LAT + 1000 / M_PER_DEG_LAT, lng },
						]
					: [{ lat: BASE_LAT + 500 / M_PER_DEG_LAT, lng }],
			laps: c.laps,
			attribution: c.slug === '5k' ? CREDIT : null,
			shared_use: c.slug === '5k' ? 'saturday_morning_group' : null,
		});
		if (course.error) throw course.error;
	}

	const trail = await admin
		.from('parks')
		.insert({
			slug: TRAIL_SLUG,
			name: TRAIL_NAME,
			kind: 'trail',
			agency: 'other',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.org/e2e-pages-trail',
		})
		.select('id')
		.single();
	if (trail.error) throw trail.error;
	trailId = trail.data.id;
	const trailLng = LNG - 0.05;
	const trailSeg = await admin
		.from('global_segments')
		.insert({
			name: `Trail 5 km ${TAG}`,
			waypoints: [
				{ lat: BASE_LAT, lng: trailLng },
				{ lat: BASE_LAT + 1000 / M_PER_DEG_LAT, lng: trailLng },
			],
			distance_m: 5_000,
			surface: 'road',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (trailSeg.error) throw trailSeg.error;
	segmentIds.push(trailSeg.data.id);
	const trailCourse = await admin.from('park_courses').insert({
		park_id: trailId,
		global_segment_id: trailSeg.data.id,
		slug: '5k',
		course_shape: 'out_and_back',
		geometry_source: 'osm',
		checkpoints: [{ lat: BASE_LAT + 500 / M_PER_DEG_LAT, lng: trailLng }],
		laps: null,
	});
	if (trailCourse.error) throw trailCourse.error;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (trailId) await admin.from('parks').delete().eq('id', trailId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

test.describe('park course pages', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the list card carries the course count and distance range', async ({ page }) => {
		await page.goto('/parks?view=list');
		const card = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await expect(card.getByTestId('park-card-facts')).toHaveText('5 courses · 5–50 km');
	});

	test('a trail reads Trail on its card and its page, a park its agency', async ({ page }) => {
		await page.goto('/parks?view=list');
		const trailCard = page.getByTestId('park-card').filter({ hasText: TRAIL_NAME });
		await expect(trailCard).toBeVisible({ timeout: 15_000 });
		await expect(trailCard.locator('.park-agency')).toHaveText('Trail');
		const parkCard = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await expect(parkCard.locator('.park-agency')).toHaveText('State park');

		await page.goto(`/parks/us-va/${TRAIL_SLUG}`);
		await expect(page.getByRole('heading', { level: 1, name: TRAIL_NAME })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-meta').locator('li').nth(1)).toHaveText('Trail');
	});

	test('the park lists its courses by distance, with readable distances and a laps chip', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}`);
		await expect(page.getByRole('heading', { level: 1, name: PARK_NAME })).toBeVisible({ timeout: 15_000 });

		// The meta line is the place and the agency; "Website" is the page's
		// action in its heading row, and a trail is no park, so it never says
		// "Park website".
		const meta = page.getByTestId('park-meta');
		await expect(meta.locator('li')).toHaveCount(2);
		await expect(meta.locator('li').nth(1)).toHaveText('State park');
		await expect(page.getByTestId('park-website')).toHaveAccessibleName('Website');

		const cards = page.getByTestId('park-course-card');
		await expect(cards).toHaveCount(5);
		await expect(cards.locator('.list-card-title')).toHaveText([
			COURSES[3].name,
			COURSES[0].name,
			COURSES[1].name,
			COURSES[4].name,
			COURSES[2].name,
		]);
		await expect(cards.getByTestId('park-course-distance')).toHaveText([
			'5 km',
			'7.4 km',
			'10 km',
			'21.1 km',
			'50 km',
		]);
		for (const text of await cards.getByTestId('park-course-distance').allTextContents()) {
			expect(text).not.toMatch(/\d\.\d\d/);
		}

		// Only the 2-lap course carries a chip, and no card says "Loop".
		await expect(cards.getByTestId('park-course-laps')).toHaveCount(1);
		await expect(cards.nth(2).getByTestId('park-course-laps')).toHaveText('2 laps');
		await expect(cards.filter({ hasText: /\bLoop\b/ })).toHaveCount(0);
		await expect(cards.nth(3)).toContainText('Out and back');

		// Signed in with no efforts planted, the park says once that there is no
		// time yet, and no card repeats it.
		await expect(page.getByTestId('park-no-times-yet')).toHaveText(
			'No times here yet this season. Yours could be the first.',
		);
		await expect(cards.getByTestId('park-course-record')).toHaveCount(0);
		await page.getByTestId('park-about-toggle').click();
		await expect(page.getByTestId('park-not-affiliated')).toBeVisible();
		await expect(page.getByTestId('park-group-permit')).toContainText('may need a permit from the park');
	});

	test('the course page: map key, one credit line, one primary action, and an inviting empty board', async ({
		page,
	}) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[3].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-course-distance')).toHaveText('5 km');

		// The credit comes from the column, once, and never inside the description.
		await expect(page.getByTestId('park-course-attribution')).toHaveText(CREDIT);
		await expect(page.getByText(CREDIT)).toHaveCount(1);
		await expect(page.getByTestId('park-course-description')).toHaveText('Run it clockwise.');

		const legend = page.getByTestId('park-course-legend');
		await expect(legend).toHaveAttribute('aria-label', 'Map key');
		// The key names only what the map draws; whether a km badge is drawn
		// depends on the zoom (courseKeyKinds, unit-tested).
		await expect(legend.locator('li')).toContainText([
			'Start',
			'Finish',
			'Checkpoint: your run must pass it',
			'Direction to run',
		]);
		// The segment's stored lines (derived from its line by the trigger) are
		// drawn as a start box and a finish box, which the key names plainly,
		// with one sentence about them under the map and the way to the start
		// in the Getting there block.
		await expect(legend.locator('li[data-kind="startBox"]')).toHaveText('Start');
		await expect(legend.locator('li[data-kind="finishBox"]')).toHaveText('Finish');
		await expect(legend.locator('li[data-kind="start"]')).toHaveCount(0);
		await expect(page.getByTestId('park-course-ends-instruction')).toHaveText(
			'Start recording in the green box. Follow the arrows to the red box.',
		);
		// The web records no runs, so the line under it says where recording
		// happens and links both store listings.
		const recordInApp = page.getByTestId('park-course-record-in-app');
		await expect(recordInApp).toContainText('To start recording, use the Threkir app on your phone or watch.');
		await expect(recordInApp.getByRole('link', { name: 'App Store' })).toHaveAttribute(
			'href',
			/^https:\/\/apps\.apple\.com\//,
		);
		await expect(recordInApp.getByRole('link', { name: 'Google Play' })).toHaveAttribute(
			'href',
			/^https:\/\/play\.google\.com\//,
		);
		const getDirections = page.getByTestId('park-course-ends-get-directions');
		await expect(getDirections).toHaveText(/Get directions to the start/);
		await expect(getDirections).toHaveAttribute('href', /destination=37\.40000%2C-78\.37000/);
		await expect(page.getByTestId('park-course-ends-coordinates')).toHaveCount(0);
		// Two boxes on the map are two rows here, never one "Start and finish".
		await expect(page.getByTestId('park-course-ends-start-coords')).toHaveText('37.40000, -78.37000');
		await expect(page.getByTestId('park-course-ends-finish-coords')).toHaveText('37.40898, -78.37000');
		await expect(page.getByTestId('park-course-ends-startFinish')).toHaveCount(0);

		// One callout: safety first, the give-way note this shared course
		// carries, the park-permit line every course carries, the lines the
		// course's data supports, then the required notices as one smaller
		// line under them.
		const notices = page.getByTestId('park-course-notices');
		await expect(notices.locator('li')).toHaveText([
			"Follow the course line on the map and pass every checkpoint in order, or your time won't count.",
			'Organised groups use these paths on Saturday mornings. Give way, and avoid timing an effort through them.',
			'Park rules apply. A group run or an event here may need a permit from the park, so check with the park first.',
			'Finish before the park closes.',
		]);
		await expect(notices.getByTestId('park-course-open-trail')).toHaveText(
			'A time trial on open trails, not a race. Nobody marshals it.',
		);
		await expect(notices.locator('li').first()).toHaveAttribute('data-testid', 'park-course-safety');
		await expect(notices.getByTestId('park-course-shared-use')).toBeVisible();
		await expect(notices.getByTestId('park-course-times')).toBeVisible();
		await expect(notices.getByTestId('park-course-not-affiliated')).toBeVisible();
		await expect(notices.getByTestId('park-course-group-permit')).toBeVisible();

		// No route to open, so the way to the start is the one filled
		// action and the GPX download an outline one.
		await expect(page.getByTestId('park-course-route')).toHaveCount(0);
		await expect(page.getByTestId('park-course-gpx')).toHaveClass(/btn-outline/);
		await expect(page.getByTestId('park-course-ends-get-directions')).toHaveClass(/btn-primary/);
		await expectFilled(page, [/Get directions to the start/], 'the course page');
		await expectOnlyStackOverMap(page.getByTestId('run-map-controls'));

		// No times on any board: an invitation, and nothing to switch between.
		await expect(page.getByTestId('park-board-invite').getByRole('heading')).toHaveText(
			'No times yet. Run it with Threkir and yours shows up here.',
		);
		await expect(page.getByTestId('park-board-fastest')).toHaveCount(0);
		await expect(page.getByTestId('park-season-all-time')).toHaveCount(0);
		await expect(page.getByTestId('park-board-filters')).toHaveCount(0);
		await expect(page.getByTestId('park-board-compare')).toHaveCount(0);
	});

	test('a phone reads the course page in the order a runner needs it', async ({ page }) => {
		await page.setViewportSize({ width: 390, height: 844 });
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const ids = [
			'park-course-legend',
			'park-course-ends-instruction',
			'park-course-stats',
			'park-course-board-card',
			'park-course-ends',
			'park-course-gpx',
			'park-course-notices',
			'park-board-section',
		];
		const boxes = await settledBoxes(page, ids);
		for (let i = 1; i < ids.length; i++) {
			expect(boxes[i].y, `${ids[i]} starts below ${ids[i - 1]}`).toBeGreaterThan(boxes[i - 1].y);
		}
		expect(await documentOrder(page, ids), 'the document reads in the order the screen shows').toEqual(ids);
		await expectHeadingRowAboveMap(page.locator('.map-wrap'));
	});

	test('on a wide screen Getting there sits beside the map, under the facts', async ({ page }) => {
		await page.setViewportSize({ width: 1280, height: 900 });
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const [stats, ends, legend, board] = await settledBoxes(page, [
			'park-course-stats',
			'park-course-ends',
			'park-course-legend',
			'park-board-section',
		]);
		// The map's key sits right under the map, in the map's column.
		const mapColumnEnd = Math.max(legend.x + legend.width, board.x + board.width);
		expect(ends.x, 'Getting there is in the side column, right of the map').toBeGreaterThanOrEqual(mapColumnEnd);
		expect(stats.x, 'the facts lead the same column').toBeGreaterThanOrEqual(mapColumnEnd);
		expect(ends.y, 'Getting there starts below the facts').toBeGreaterThanOrEqual(stats.y + stats.height);
		expect(ends.y, 'Getting there is beside the map, not under it').toBeLessThan(legend.y);
		expect(board.y, 'the board is under the map').toBeGreaterThan(legend.y);
		await expect(page.getByTestId('park-course-board-card'), 'the board is in sight, so no card points at it').toBeHidden();
		const columns = ['park-course-legend', 'park-board-section', 'park-course-stats', 'park-course-ends'];
		expect(await documentOrder(page, columns), 'the document reads the map column, then the side column').toEqual(columns);
	});

	test('the course page gives its start and finish to copy and get directions to; one box gives one point', async ({
		page,
		context,
		baseURL,
	}) => {
		await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: originOf(baseURL) });
		await page.goto(`/parks/us-va/${PARK_SLUG}/50k`);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends).toBeVisible({ timeout: 15_000 });
		await expect(ends.getByRole('heading', { name: 'Getting there' })).toBeVisible();
		// The coordinates read in the open, under the directions button.
		await expect(ends.getByTestId('park-course-ends-start-coords')).toHaveText('37.40000, -78.38000');
		await expect(ends.getByTestId('park-course-ends-finish-coords')).toHaveText('37.40898, -78.38000');
		await expect(ends.getByTestId('park-course-ends-startFinish')).toHaveCount(0);

		const copy = ends.getByRole('button', { name: 'Copy finish coordinates' });
		await copy.click();
		await expect(ends.getByTestId('park-course-ends-finish-status')).toHaveText('Coordinates copied');
		expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('37.40898, -78.38000');

		const directions = ends.getByRole('link', { name: 'Get directions to the start', exact: true });
		await expect(directions).toHaveAttribute('href', /destination=37\.40000%2C-78\.38000/);
		await expect(directions).toHaveAttribute('target', '_blank');
		// The start's directions are that one button; only the finish row has its own.
		await expect(ends.getByTestId('park-course-ends-start').getByRole('link')).toHaveCount(0);
		const toFinish = ends.getByRole('link', { name: 'Directions to the finish', exact: true });
		await expect(toFinish).toHaveAttribute('href', /destination=37\.40898%2C-78\.38000/);

		// The half's lines share a spot, so its map draws one box and this
		// block gives one row.
		await page.goto(`/parks/us-va/${PARK_SLUG}/half`);
		const shared = page.getByTestId('park-course-ends');
		await expect(shared.getByTestId('park-course-ends-startFinish')).toContainText('Start and finish', { timeout: 15_000 });
		await expect(shared.getByTestId('park-course-ends-startFinish').getByRole('link')).toHaveCount(0);
		await expect(shared.getByTestId('park-course-ends-start')).toHaveCount(0);
		await expect(shared.getByRole('button', { name: 'Copy start and finish coordinates' })).toBeVisible();
	});

	test('a failed read of one course says so about the course, and Retry loads it', async ({ page }) => {
		let failRead = true;
		await page.route('**/rest/v1/park_courses*', async (route) => {
			if (failRead && route.request().method() === 'GET') {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated park course read failure' }),
				});
				return;
			}
			await route.fallback();
		});
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const error = page.getByTestId('park-course-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(error.getByRole('heading')).toHaveText("Couldn't load this course.");

		failRead = false;
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByRole('heading', { level: 1, name: COURSES[3].name })).toBeVisible({ timeout: 15_000 });
	});

	test('a refused copy says so and leaves the coordinates to select', async ({ page }) => {
		await page.addInitScript(() => {
			Object.defineProperty(navigator, 'clipboard', {
				value: { writeText: () => Promise.reject(new Error('denied')) },
			});
		});
		await page.goto(`/parks/us-va/${PARK_SLUG}/50k`);
		const ends = page.getByTestId('park-course-ends');
		await ends.getByRole('button', { name: 'Copy start coordinates' }).click({ timeout: 15_000 });
		await expect(ends.getByTestId('park-course-ends-start-status')).toHaveText(
			"Couldn't copy the coordinates. Select them and copy them yourself.",
		);
		await expect(ends.getByTestId('park-course-ends-start-coords')).toHaveText('37.40000, -78.38000');
	});

	test('a course without its own credit falls back to the geometry source label', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/half`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[4].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-course-attribution')).toHaveText('Course line © OpenStreetMap contributors');
		await expect(page.getByTestId('park-course-distance')).toHaveText('21.1 km');
		// A course no group shares has the times notice and no give-way note.
		await expect(page.getByTestId('park-course-times')).toBeVisible();
		await expect(page.getByTestId('park-course-shared-use')).toHaveCount(0);
	});

	test('the start and finish tags, their key entries and the Whole course control move the map', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[3].name })).toBeVisible({ timeout: 15_000 });
		const map = page.locator('.run-map');
		// The tags on the map are the buttons, named for what they do.
		const startTag = map.getByRole('button', { name: 'Show the start on the map' });
		await expect(startTag).toHaveText('Start', { timeout: 15_000 });
		await expect(map.getByRole('button', { name: 'Show the finish on the map' })).toHaveText('Finish');
		// Whole course is the stack's round button, there only while the camera
		// is away from the whole course (issue #1631 rule 3).
		const whole = map.getByTestId('run-map-whole');
		await expect(whole).toHaveCount(0);
		await expect(map.locator('.maplibregl-ctrl-top-right button')).toHaveCount(0);
		await expect(page.getByText('Show on the map')).toHaveCount(0);

		await startTag.click();
		await expect(map).toHaveAttribute('data-map-target', 'start', { timeout: 10_000 });
		const close = Number(await map.getAttribute('data-map-zoom'));
		await expect(whole).toHaveAccessibleName('Show the whole course');
		await expect(whole).toHaveAttribute('title', 'Show the whole course');
		await expectStackSeat(map.getByTestId('run-map-controls'));
		await whole.click();
		await expect(map).toHaveAttribute('data-map-target', 'course', { timeout: 10_000 });
		expect(Number(await map.getAttribute('data-map-zoom'))).toBeLessThan(close);
		await expect(whole).toHaveCount(0);

		// The key's entries jump the same way, from the keyboard too, and still
		// read as the key's words.
		const legend = page.getByTestId('park-course-legend');
		const keyFinish = legend.getByRole('button', { name: 'Show the finish on the map' });
		await expect(keyFinish).toHaveText('Finish');
		await keyFinish.focus();
		await page.keyboard.press('Enter');
		await expect(map).toHaveAttribute('data-map-target', 'finish', { timeout: 10_000 });
		await legend.getByRole('button', { name: 'Show the start on the map' }).click();
		await expect(map).toHaveAttribute('data-map-target', 'start', { timeout: 10_000 });
		await expect(legend.getByRole('button')).toHaveCount(2);
	});

	test('an out-and-back has one start box and a Turn around mark', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/half`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[4].name })).toBeVisible({ timeout: 15_000 });
		const legend = page.getByTestId('park-course-legend');
		await expect(legend.locator('li[data-kind="startFinishBox"]')).toHaveText('Start and finish');
		await expect(legend.locator('li[data-kind="startBox"]')).toHaveCount(0);
		await expect(legend.locator('li[data-kind="finishBox"]')).toHaveCount(0);
		await expect(legend.locator('li[data-kind="turnaround"]')).toHaveText('Turn around here: your run must pass it');
		// One box, so one tag on the map and one key entry jump to it.
		await expect(
			page.locator('.run-map').getByRole('button', { name: 'Show the start and finish on the map' }),
		).toHaveText('Start and finish', { timeout: 15_000 });
		await expect(legend.getByRole('button', { name: 'Show the start and finish on the map' })).toHaveText(
			'Start and finish',
		);
		await expect(page.getByTestId('park-course-ends-instruction')).toHaveText(
			'Start recording in the start box. Follow the arrows to the Turn around mark, then back to the box.',
		);
	});
});

test.describe('park course board verified tier', () => {
	test.use({ storageState: USER_A.storageStatePath });

	// A verified time is one private.effort_is_verified passes (decisions
	// § 2639): an `ok` effort on an on-foot app run with no import provenance,
	// a scored-track hash row with no owner rewrite, and server_matched_at set
	// by a record_segment_match pass. Only the server writes those, so the
	// spec writes them with the service role: the run's track is uploaded as
	// a sync uploads it, a run_track_extents row names its Storage version
	// (whose trigger writes the scored-track hash row, as a matcher pass
	// does), and the effort carries the stamp the matcher sets. The track
	// lies ~2 km off the course, so a matcher pass that did run would not
	// count the course as a candidate and would leave both efforts alone.
	test('a server-matched effort shows the verified badge; one without the stamp does not', async ({ page }) => {
		const admin = getAdminClient();
		const slug = `e2e-verified-park-${TAG}`;
		const name = `E2E Verified State Park ${TAG}`;
		const courseName = `Verified 1 km ${TAG}`;
		const lng = LNG + 0.2;
		const runIds: string[] = [];
		let verifiedParkId: string | null = null;
		let verifiedSegmentId: string | null = null;
		try {
			const park = await admin
				.from('parks')
				.insert({
					slug,
					name,
					kind: 'park',
					agency: 'state',
					region_code: 'US-VA',
					country_code: 'US',
					timezone: 'America/New_York',
				})
				.select('id')
				.single();
			if (park.error) throw park.error;
			verifiedParkId = park.data.id;
			const seg = await admin
				.from('global_segments')
				.insert({
					name: courseName,
					waypoints: [
						{ lat: BASE_LAT, lng },
						{ lat: BASE_LAT + 1000 / M_PER_DEG_LAT, lng },
					],
					distance_m: 1_000,
					surface: 'trail',
					country_code: 'US',
				})
				.select('id')
				.single();
			if (seg.error) throw seg.error;
			verifiedSegmentId = seg.data.id;
			const course = await admin.from('park_courses').insert({
				park_id: verifiedParkId,
				global_segment_id: verifiedSegmentId,
				slug: '1k',
				course_shape: 'point_to_point',
				geometry_source: 'osm',
				checkpoints: [],
				laps: null,
			});
			if (course.error) throw course.error;

			const now = new Date();
			const trackLat = BASE_LAT + 2000 / M_PER_DEG_LAT;
			const track = [0, 1, 2].map((i) => ({
				lat: trackLat + (i * 100) / M_PER_DEG_LAT,
				lng: lng + 0.03,
				ts: new Date(now.getTime() + i * 30_000).toISOString(),
			}));

			// USER_B's 9:10: recorded by the app and matched by the server.
			const verifiedRun = await insertRun({
				user_id: USER_B.id,
				started_at: now.toISOString(),
				duration_s: 610,
				distance_m: 1_000,
				source: 'app',
				is_public: true,
				track,
			});
			runIds.push(verifiedRun);
			const trackUrl = `${USER_B.id}/${verifiedRun}.json.gz`;
			const version = await admin.rpc('runs_track_object_version', { p_track_url: trackUrl });
			if (version.error) throw version.error;
			expect(version.data, 'the uploaded track has a Storage version').toBeTruthy();
			const extents = await admin.from('run_track_extents').insert({
				run_id: verifiedRun,
				track_version: version.data,
				min_lat: track[0].lat,
				min_lng: track[0].lng,
				max_lat: track[2].lat,
				max_lng: track[2].lng,
			});
			if (extents.error) throw extents.error;
			const verifiedEffort = await admin.from('global_segment_efforts').insert({
				global_segment_id: verifiedSegmentId,
				run_id: verifiedRun,
				user_id: USER_B.id,
				time_seconds: 550,
				started_at: now.toISOString(),
				matched_by: 'gate',
				server_matched_at: now.toISOString(),
			});
			if (verifiedEffort.error) throw verifiedEffort.error;

			// USER_A's 10:00: the same kind of run, but no server pass stamped it.
			const plainRun = await insertRun({
				user_id: USER_A.id,
				started_at: now.toISOString(),
				duration_s: 660,
				distance_m: 1_000,
				source: 'app',
				is_public: true,
			});
			runIds.push(plainRun);
			const plainEffort = await admin.from('global_segment_efforts').insert({
				global_segment_id: verifiedSegmentId,
				run_id: plainRun,
				user_id: USER_A.id,
				time_seconds: 600,
				started_at: now.toISOString(),
				matched_by: 'gate',
			});
			if (plainEffort.error) throw plainEffort.error;

			await page.goto(`/parks/us-va/${slug}/1k`);
			await expect(page.getByRole('heading', { level: 1, name: courseName })).toBeVisible({ timeout: 15_000 });
			const rows = page.getByTestId('park-board').locator('li');
			await expect(rows).toHaveCount(2, { timeout: 15_000 });
			await expect(rows.nth(0).locator('.value')).toHaveText('9:10');
			await expect(rows.nth(0).getByTestId('board-verified')).toHaveCount(1);
			await expect(rows.nth(1).locator('.value')).toHaveText('10:00');
			await expect(rows.nth(1)).toHaveClass(/viewer/);
			await expect(rows.nth(1).getByTestId('board-verified')).toHaveCount(0);
		} finally {
			for (const id of runIds) await deleteRun(id).catch(() => {});
			if (verifiedParkId) await admin.from('parks').delete().eq('id', verifiedParkId).then(() => {}, () => {});
			if (verifiedSegmentId) {
				await admin.from('global_segments').delete().eq('id', verifiedSegmentId).then(() => {}, () => {});
			}
		}
	});
});

test.describe('park course share page', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('reads the distance without decimals and shows one credit line and the notices', async ({ page }) => {
		await page.goto(`/share/course/us-va/${PARK_SLUG}/10k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[1].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('share-course-distance')).toHaveText('10 km');
		await expect(page.getByTestId('share-course-laps')).toHaveText('2 laps');
		await expect(page.getByTestId('share-course-attribution')).toHaveCount(1);
		await expect(page.getByTestId('share-course-notices')).toBeVisible();
		await expect(page.getByTestId('share-course-safety')).toBeVisible();
		await expect(page.getByTestId('share-course-times')).toBeVisible();
		await expect(page.getByTestId('share-course-group-permit')).toHaveText(
			'Park rules apply. A group run or an event here may need a permit from the park, so check with the park first.',
		);
		await expect(page.getByTestId('share-course-shared-use')).toHaveCount(0);
	});

	test('carries the give-way note on a course an organised group shares', async ({ page }) => {
		await page.goto(`/share/course/us-va/${PARK_SLUG}/5k`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[3].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('share-course-shared-use')).toHaveText(
			'Organised groups use these paths on Saturday mornings. Give way, and avoid timing an effort through them.',
		);
		await expect(page.getByTestId('share-course-times')).toBeVisible();
	});
});
