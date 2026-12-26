import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Whether a course's start and finish read as one place or two (issue #1584,
 * decisions § 2926), on the three pages that say so: the park course page
 * (the Getting there rows, the map key, the tags on the map and the sentence
 * under it), the public share page (its rows and its key) and the park page
 * (its key, the pins of a previewed course and Directions to the start).
 *
 * The course page reads the segment's two timing lines, which the trigger
 * derives from the ends of the drawn line; the share page and the park page
 * draw pins at the ends of the line and read those. So a loop whose two
 * lines sit on one centre and face 90 degrees apart is two places on its own
 * page, under two boxes, and one place on the other two, under one pin.
 *
 * Every row is planted (service role) in one park under a unique slug, at
 * (38.9, -78.6), which no seed row or other spec uses, and removed afterwards.
 */

const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-ends-park-${TAG}`;
const PARK_NAME = `E2E Ends State Park ${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;

type Point = { lat: number; lng: number };

interface Planted {
	slug: string;
	name: string;
	shape: 'point_to_point' | 'out_and_back' | 'loop';
	distanceM: number;
	waypoints: Point[];
	checkpoints: Point[];
}

// Ends 556 m apart.
const APART: Planted = {
	slug: 'apart',
	name: `Ridge Traverse ${TAG}`,
	shape: 'point_to_point',
	distanceM: 556,
	waypoints: [
		{ lat: 38.9, lng: -78.6 },
		{ lat: 38.905, lng: -78.6 },
	],
	checkpoints: [{ lat: 38.9025, lng: -78.6 }],
};

// Out north and back: the finish line sits on the start line, facing south.
const OUT_AND_BACK: Planted = {
	slug: 'out-back',
	name: `Creek Out And Back ${TAG}`,
	shape: 'out_and_back',
	distanceM: 1_112,
	waypoints: [
		{ lat: 38.9, lng: -78.58 },
		{ lat: 38.905, lng: -78.58 },
		{ lat: 38.9, lng: -78.58 },
	],
	checkpoints: [
		{ lat: 38.9025, lng: -78.58 },
		{ lat: 38.905, lng: -78.58 },
	],
};

// Leaves north and comes back in from the south, still heading north: both
// lines on one centre, facing the same way.
const LOOP: Planted = {
	slug: 'loop',
	name: `Meadow Loop ${TAG}`,
	shape: 'loop',
	distanceM: 2_030,
	waypoints: [
		{ lat: 38.9, lng: -78.56 },
		{ lat: 38.903, lng: -78.56 },
		{ lat: 38.903, lng: -78.556 },
		{ lat: 38.897, lng: -78.556 },
		{ lat: 38.897, lng: -78.56 },
		{ lat: 38.9, lng: -78.56 },
	],
	checkpoints: [{ lat: 38.903, lng: -78.556 }],
};

// Leaves north and comes back in from the east, heading west: both lines on
// one centre, 90 degrees apart, which the matcher times as two lines.
const ANGLED_LOOP: Planted = {
	slug: 'angled-loop',
	name: `Quarry Triangle ${TAG}`,
	shape: 'loop',
	distanceM: 1_180,
	waypoints: [
		{ lat: 38.9, lng: -78.54 },
		{ lat: 38.903, lng: -78.54 },
		{ lat: 38.9, lng: -78.536 },
		{ lat: 38.9, lng: -78.54 },
	],
	checkpoints: [{ lat: 38.903, lng: -78.54 }],
};

const COURSES = [APART, OUT_AND_BACK, LOOP, ANGLED_LOOP];

let parkId: string | null = null;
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
			website_url: 'https://example.gov/e2e-ends-park',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const c of COURSES) {
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: c.waypoints,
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
			checkpoints: c.checkpoints,
			laps: null,
		});
		if (course.error) throw course.error;
	}
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

async function openCourse(page: Page, c: Planted) {
	await page.goto(`${PARK_PATH}/${c.slug}`);
	await expect(page.getByRole('heading', { level: 1, name: c.name })).toBeVisible({ timeout: 15_000 });
}

async function openShare(page: Page, c: Planted) {
	await page.goto(`/share/course/us-va/${PARK_SLUG}/${c.slug}`);
	await expect(page.getByRole('heading', { level: 1, name: c.name })).toBeVisible({ timeout: 15_000 });
}

async function previewOnPark(page: Page, c: Planted) {
	await page.goto(`${PARK_PATH}?course=${c.slug}`);
	await expect(page.getByTestId('park-course-preview').getByRole('heading', { level: 2 })).toHaveText(c.name, {
		timeout: 15_000,
	});
}

test.describe('course start and finish: the park course page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('ends apart are a Start row and a Finish row under a start box and a finish box', async ({ page }) => {
		await openCourse(page, APART);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends.getByRole('heading', { name: 'Getting there' })).toBeVisible();
		await expect(ends.getByRole('listitem')).toHaveCount(2);
		await expect(ends.getByTestId('park-course-ends-start')).toContainText('Start');
		await expect(ends.getByTestId('park-course-ends-start-coords')).toHaveText('38.90000, -78.60000');
		await expect(ends.getByTestId('park-course-ends-finish')).toContainText('Finish');
		await expect(ends.getByTestId('park-course-ends-finish-coords')).toHaveText('38.90500, -78.60000');
		await expect(ends.getByTestId('park-course-ends-startFinish')).toHaveCount(0);

		await expect(ends.getByRole('button', { name: 'Copy start coordinates' })).toBeVisible();
		await expect(ends.getByRole('button', { name: 'Copy finish coordinates' })).toBeVisible();
		await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.90000%2C-78\.60000/,
		);
		await expect(ends.getByRole('link', { name: 'Directions to the finish', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.90500%2C-78\.60000/,
		);
		await expect(ends.getByRole('link')).toHaveCount(2);

		const legend = page.getByTestId('park-course-legend');
		await expect(legend.locator('li[data-kind="startBox"]')).toHaveText('Start');
		await expect(legend.locator('li[data-kind="finishBox"]')).toHaveText('Finish');
		await expect(legend.locator('li[data-kind="startFinishBox"]')).toHaveCount(0);
		await expect(page.getByTestId('park-course-ends-instruction')).toHaveText(
			'Start recording in the green box. Follow the arrows to the red box.',
		);
	});

	for (const c of [OUT_AND_BACK, LOOP]) {
		test(`${c.slug}: lines at one spot are one Start and finish row under one box`, async ({ page }) => {
			await openCourse(page, c);
			const ends = page.getByTestId('park-course-ends');
			await expect(ends.getByRole('listitem')).toHaveCount(1);
			const row = ends.getByTestId('park-course-ends-startFinish');
			await expect(row).toContainText('Start and finish');
			const lng = c.waypoints[0].lng.toFixed(5);
			await expect(ends.getByTestId('park-course-ends-startFinish-coords')).toHaveText(`38.90000, ${lng}`);
			await expect(ends.getByTestId('park-course-ends-start')).toHaveCount(0);
			await expect(ends.getByTestId('park-course-ends-finish')).toHaveCount(0);

			await expect(ends.getByRole('button', { name: 'Copy start and finish coordinates' })).toBeVisible();
			// One way to it: the button above the row, and no link in the row.
			await expect(ends.getByRole('link')).toHaveCount(1);
			await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveAttribute(
				'href',
				new RegExp(`destination=38\\.90000%2C${lng.replace('.', '\\.')}`),
			);

			const legend = page.getByTestId('park-course-legend');
			await expect(legend.locator('li[data-kind="startFinishBox"]')).toHaveText('Start and finish');
			await expect(legend.locator('li[data-kind="startBox"]')).toHaveCount(0);
			await expect(legend.locator('li[data-kind="finishBox"]')).toHaveCount(0);
			await expect(page.getByTestId('park-course-ends-instruction')).toHaveText(
				c.shape === 'out_and_back'
					? 'Start recording in the start box. Follow the arrows to the Turn around mark, then back to the box.'
					: 'Start recording in the start box. Follow the arrows and finish back in it.',
			);
		});
	}

	test('a loop whose two lines face 90 degrees apart is two rows at the same coordinates, under two boxes', async ({
		page,
	}) => {
		await openCourse(page, ANGLED_LOOP);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends.getByRole('listitem')).toHaveCount(2);
		await expect(ends.getByTestId('park-course-ends-start')).toContainText('Start');
		await expect(ends.getByTestId('park-course-ends-start-coords')).toHaveText('38.90000, -78.54000');
		await expect(ends.getByTestId('park-course-ends-finish')).toContainText('Finish');
		await expect(ends.getByTestId('park-course-ends-finish-coords')).toHaveText('38.90000, -78.54000');
		await expect(ends.getByTestId('park-course-ends-startFinish')).toHaveCount(0);
		await expect(ends.getByRole('link', { name: 'Directions to the finish', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.90000%2C-78\.54000/,
		);

		// The key, the tags on the map and the sentence all say two boxes too.
		const legend = page.getByTestId('park-course-legend');
		await expect(legend.locator('li[data-kind="startBox"]')).toHaveText('Start');
		await expect(legend.locator('li[data-kind="finishBox"]')).toHaveText('Finish');
		await expect(legend.locator('li[data-kind="startFinishBox"]')).toHaveCount(0);
		await expect(page.getByTestId('park-course-ends-instruction')).toHaveText(
			'Start recording in the green box. Follow the arrows to the red box.',
		);
		const map = page.locator('.run-map');
		await expect(map.getByRole('button', { name: 'Show the start on the map' })).toHaveText('Start', {
			timeout: 15_000,
		});
		await expect(map.getByRole('button', { name: 'Show the finish on the map' })).toHaveText('Finish');
		await expect(map.getByRole('button', { name: 'Show the start and finish on the map' })).toHaveCount(0);
		await expect(legend.getByRole('button', { name: 'Show the start on the map' })).toHaveText('Start');
		await expect(legend.getByRole('button', { name: 'Show the finish on the map' })).toHaveText('Finish');
	});
});

test.describe('course start and finish: the public share page', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('ends apart are a Start row and a Finish row, and the key names two pins', async ({ page }) => {
		await openShare(page, APART);
		const ends = page.getByTestId('share-course-ends');
		await expect(ends.getByRole('heading', { name: 'Getting there' })).toBeVisible();
		await expect(ends.getByRole('listitem')).toHaveCount(2);
		await expect(ends.getByTestId('share-course-ends-start')).toContainText('Start');
		await expect(ends.getByTestId('share-course-ends-start-coords')).toHaveText('38.90000, -78.60000');
		await expect(ends.getByTestId('share-course-ends-finish')).toContainText('Finish');
		await expect(ends.getByTestId('share-course-ends-finish-coords')).toHaveText('38.90500, -78.60000');
		await expect(ends.getByTestId('share-course-ends-startFinish')).toHaveCount(0);
		await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.90000%2C-78\.60000/,
		);
		await expect(ends.getByRole('link', { name: 'Directions to the finish', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.90500%2C-78\.60000/,
		);

		const legend = page.getByTestId('share-course-legend');
		await expect(legend).toHaveAttribute('aria-label', 'Map key');
		await expect(legend.locator('li[data-kind="start"]')).toHaveText('Start');
		await expect(legend.locator('li[data-kind="finish"]')).toHaveText('Finish');
		await expect(legend.locator('li[data-kind="startFinish"]')).toHaveCount(0);
	});

	// This page has no timing lines, so the angled loop is one place here: its
	// drawn line closes on itself and the map puts one pin on it.
	for (const c of [OUT_AND_BACK, LOOP, ANGLED_LOOP]) {
		test(`${c.slug}: a line that ends where it starts is one Start and finish row and one pin in the key`, async ({
			page,
		}) => {
			await openShare(page, c);
			const ends = page.getByTestId('share-course-ends');
			await expect(ends.getByRole('listitem')).toHaveCount(1);
			await expect(ends.getByTestId('share-course-ends-startFinish')).toContainText('Start and finish');
			const lng = c.waypoints[0].lng.toFixed(5);
			await expect(ends.getByTestId('share-course-ends-startFinish-coords')).toHaveText(`38.90000, ${lng}`);
			await expect(ends.getByTestId('share-course-ends-start')).toHaveCount(0);
			await expect(ends.getByTestId('share-course-ends-finish')).toHaveCount(0);
			await expect(ends.getByRole('button', { name: 'Copy start and finish coordinates' })).toBeVisible();
			await expect(ends.getByRole('link')).toHaveCount(1);
			await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveAttribute(
				'href',
				new RegExp(`destination=38\\.90000%2C${lng.replace('.', '\\.')}`),
			);

			const legend = page.getByTestId('share-course-legend');
			await expect(legend.locator('li[data-kind="startFinish"]')).toHaveText('Start and finish');
			await expect(legend.locator('li[data-kind="start"]')).toHaveCount(0);
			await expect(legend.locator('li[data-kind="finish"]')).toHaveCount(0);
		});
	}
});

test.describe('course start and finish: the park page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('with no course picked the key names the starts alone', async ({ page }) => {
		await page.goto(PARK_PATH);
		await expect(page.getByRole('heading', { level: 1, name: PARK_NAME })).toBeVisible({ timeout: 15_000 });
		const legend = page.getByTestId('park-map-legend');
		await expect(legend).toHaveAttribute('aria-label', 'Map key');
		await expect(legend.locator('li')).toHaveText(['Start']);
	});

	test('a previewed course with ends apart has a Start and a Finish in the key and two pins', async ({ page }) => {
		await previewOnPark(page, APART);
		const legend = page.getByTestId('park-map-legend');
		await expect(legend.locator('li')).toHaveText(['Start', 'Finish']);
		await expect(legend.locator('li[data-kind="startFinish"]')).toHaveCount(0);

		const map = page.getByTestId('park-overview-map');
		await expect(page.getByTestId('park-map-start-here')).toHaveText('Start here', { timeout: 15_000 });
		await expect(map.locator('.maplibregl-marker')).toHaveCount(2);

		const directions = page.getByTestId('park-course-preview-directions');
		await expect(directions).toHaveAccessibleName('Directions to the start');
		await expect(directions).toHaveAttribute('href', /destination=38\.90000%2C-78\.60000/);
	});

	// This map draws pins at the ends of the line, never the boxes, so the
	// angled loop is one pin here as well.
	for (const c of [OUT_AND_BACK, LOOP, ANGLED_LOOP]) {
		test(`${c.slug}: a previewed course that ends where it starts has one Start and finish in the key and one pin`, async ({
			page,
		}) => {
			await previewOnPark(page, c);
			const legend = page.getByTestId('park-map-legend');
			await expect(legend.locator('li')).toHaveText(['Start and finish']);

			const map = page.getByTestId('park-overview-map');
			await expect(page.getByTestId('park-map-start-here')).toHaveText('Start here', { timeout: 15_000 });
			await expect(map.locator('.maplibregl-marker')).toHaveCount(1);

			const lng = c.waypoints[0].lng.toFixed(5);
			await expect(page.getByTestId('park-course-preview-directions')).toHaveAttribute(
				'href',
				new RegExp(`destination=38\\.90000%2C${lng.replace('.', '\\.')}`),
			);
		});
	}

	// The strip and the key are painted in the map's colours, the card in the
	// theme's, and a runner can have one light and the other dark. Whichever
	// map this run resolves, each swatch parts from its card (decisions § 3418).
	for (const colorScheme of ['light', 'dark'] as const) {
		test(`in the ${colorScheme} theme a course's strip and the key's marks stand apart from the card`, async ({ page }) => {
			await page.emulateMedia({ colorScheme });
			await previewOnPark(page, APART);
			for (const swatch of [
				page.getByTestId('park-course-preview').locator('.preview-strip'),
				page.getByTestId('park-course-card').first().locator('.strip'),
			]) {
				const seen = await swatch.evaluate((el) => {
					const lum = (css: string) => {
						const [r, g, b] = css.match(/[\d.]+/g)!.slice(0, 3).map((v) => {
							const c = Number(v) / 255;
							return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
						});
						return 0.2126 * r + 0.7152 * g + 0.0722 * b;
					};
					const ratio = (a: string, b: string) => {
						const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p);
						return (x + 0.05) / (y + 0.05);
					};
					const own = getComputedStyle(el);
					const edge = own.boxShadow.match(/rgba?\([^)]*\)/)![0];
					let card = el.parentElement;
					while (card && /^rgba\(.*, 0\)$|^transparent$/.test(getComputedStyle(card).backgroundColor)) card = card.parentElement;
					const ground = getComputedStyle(card!).backgroundColor;
					return {
						fillOnEdge: ratio(own.backgroundColor, edge),
						fromCard: Math.max(ratio(own.backgroundColor, ground), ratio(edge, ground)),
					};
				});
				expect(seen.fillOnEdge).toBeGreaterThanOrEqual(3);
				expect(seen.fromCard).toBeGreaterThanOrEqual(3);
			}
			await expect(page.getByTestId('park-map-legend').locator('.swatch').first()).toHaveCSS('box-shadow', /0px 0px 0px 2px/);
		});
	}
});
