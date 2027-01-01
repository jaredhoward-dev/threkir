import { expect, test } from '../fixtures/test';

import { skipToMain } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The park page's course preview and the back links around it: a card
 * previews its course on the page (the map, the facts, where to start,
 * Directions to the start and Course details) with the choice kept in
 * `?course=`, a second click on the picked card opens its course page, a
 * closed course's preview gives no directions, and back goes
 * where the reader came from, Races & courses with its `show=courses`
 * included, falling back to Races & courses on a direct link.
 *
 * Planted (service role) in one park under a unique slug at (37.2, -78.9),
 * which no seed row or other spec uses, and removed afterwards.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 37.2;
const LNG = -78.9;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-preview-park-${TAG}`;
const PARK_NAME = `E2E Preview State Park ${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;
const START_NOTE = 'Start at the boat-ramp lot.';
const CLOSED_NOTE = 'Closed for bridge repairs.';

const COURSES = [
	// Trimmed to "Lakeside Loop" both would read the same, so each keeps its
	// distance and only the laps its chip states are dropped.
	{ slug: '5k', name: `Lakeside Loop ${TAG}, 5 km`, shown: `Lakeside Loop ${TAG}, 5 km`, distanceM: 5_000, laps: null },
	{ slug: '10k', name: `Lakeside Loop ${TAG}, 10 km (2 laps)`, shown: `Lakeside Loop ${TAG}, 10 km`, distanceM: 10_000, laps: 2 },
] as const;

let parkId: string | null = null;
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: PARK_NAME,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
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
			laps: c.laps,
			route_guide: {
				version: 1,
				lang: 'en',
				getting_there: START_NOTE,
				steps: [
					{ kind: 'start', at_m: 0, name: 'Lake Trail' },
					{ kind: 'finish', at_m: c.distanceM },
				],
			},
		});
		if (course.error) throw course.error;
	}
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

test.describe('park preview and back', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('from Races & courses into a park and a course, back returns each step of the way', async ({ page }) => {
		// The Show switch writes `show=courses` without a navigation; back still keeps it.
		await page.goto('/races');
		await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Courses' }).click();
		await expect(page).toHaveURL(/\/races\?show=courses$/);
		const card = page.getByTestId('park-card').filter({ hasText: PARK_NAME });
		await card.click({ timeout: 15_000 });
		await page.waitForURL(`**${PARK_PATH}`);
		await expect(page.getByRole('heading', { level: 1, name: PARK_NAME })).toBeVisible();

		const parkBack = page.getByTestId('park-back');
		await expect(parkBack).toHaveAccessibleName('Races & courses');
		await expect(parkBack).toHaveAttribute('href', '/races?show=courses');

		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click();
		await page.getByTestId('park-course-preview').getByTestId('park-course-preview-open').click();
		await page.waitForURL(`**${PARK_PATH}/5k`);
		const courseBack = page.getByTestId('park-course-back');
		await expect(courseBack).toHaveAccessibleName(PARK_NAME, { timeout: 15_000 });
		await courseBack.click();

		await page.waitForURL(new RegExp(`${PARK_PATH}(\\?course=5k)?$`));
		await expect(page.getByTestId('park-back')).toHaveAccessibleName('Races & courses');
		await page.getByTestId('park-back').click();
		await page.waitForURL('**/races?show=courses');
		await expect(page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Courses' })).toHaveAttribute(
			'aria-pressed',
			'true',
		);
	});

	test('from the parks list, back names the list and returns to it', async ({ page }) => {
		await page.goto('/parks?view=list');
		await page.getByTestId('park-card').filter({ hasText: PARK_NAME }).click({ timeout: 15_000 });
		await page.waitForURL(`**${PARK_PATH}`);
		await expect(page.getByTestId('park-back')).toHaveAccessibleName('All park courses');
		await expect(page.getByTestId('park-back')).toHaveAttribute('href', '/parks?view=list');
	});

	test('from the parks map on Explore, back returns to the map', async ({ page }) => {
		await page.goto(`/explore?show=parks&q=${encodeURIComponent(TAG)}`);
		const pin = page.getByTestId('parks-map-pin').filter({ hasText: PARK_NAME });
		await pin.click({ timeout: 15_000 });
		await page.getByTestId('explore-card-open').click();
		await page.waitForURL(`**${PARK_PATH}`);
		await expect(page.getByTestId('park-back')).toHaveAccessibleName('Back');
		await expect(page.getByTestId('park-back')).toHaveAttribute('href', /^\/explore\?show=parks/);
	});

	test('a direct link falls back: the park to Races & courses, the course to its park showing it', async ({ page }) => {
		await page.goto(PARK_PATH);
		await expect(page.getByTestId('park-back')).toHaveAccessibleName('Races & courses', { timeout: 15_000 });
		await expect(page.getByTestId('park-back')).toHaveAttribute('href', '/races?show=courses');

		await page.goto(`${PARK_PATH}/10k`);
		const courseBack = page.getByTestId('park-course-back');
		await expect(courseBack).toHaveAccessibleName(PARK_NAME, { timeout: 15_000 });
		await expect(courseBack).toHaveAttribute('href', `${PARK_PATH}?course=10k`);
		await courseBack.click();
		await page.waitForURL(`**${PARK_PATH}?course=10k`);
		await expect(page.getByTestId('park-course-preview')).toBeVisible({ timeout: 15_000 });
	});

	test('a card previews its course without leaving the page, and ?course= keeps it', async ({ page }) => {
		await page.goto(PARK_PATH);
		const cards = page.getByTestId('park-course-card');
		await expect(cards).toHaveCount(2, { timeout: 15_000 });
		// The laps the chip states are not repeated, and no two cards read the same.
		await expect(cards.locator('.list-card-title')).toHaveText([COURSES[0].shown, COURSES[1].shown]);

		const pick = cards.nth(1).locator('button.lc-tap');
		await expect(pick).not.toHaveAttribute('aria-pressed', 'true');
		await pick.click();
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}\\?course=10k$`));
		await expect(pick).toHaveAttribute('aria-pressed', 'true');

		const preview = page.getByTestId('park-course-preview');
		await expect(preview.getByRole('heading', { level: 2 })).toHaveText(COURSES[1].shown);
		await expect(preview.getByRole('heading', { level: 2 })).toBeFocused();
		await expect(preview.getByTestId('park-course-preview-distance')).toHaveText('10 km');
		await expect(preview.getByTestId('park-course-preview-laps')).toHaveText('2 × 5 km');
		await expect(preview.getByTestId('park-course-preview-shape')).toHaveText('Loop');
		await expect(preview.getByTestId('park-course-preview-start')).toHaveText(START_NOTE);
		// The name opens the course: no third button for it (issue #1631 rule 4).
		const details = preview.getByRole('link', { name: COURSES[1].shown });
		await expect(details).toHaveAttribute('href', `${PARK_PATH}/10k`);
		await expect(details).toHaveAttribute('title', 'Course details');

		// Tapping the picked card again opens its course page, and back from
		// there returns to the preview.
		await pick.click();
		await page.waitForURL(`**${PARK_PATH}/10k`);
		await page.getByTestId('park-course-back').click();
		await page.waitForURL(`**${PARK_PATH}?course=10k`);
		await expect(preview).toBeVisible();

		await page.reload();
		await expect(page.getByTestId('park-course-preview').getByRole('heading', { level: 2 })).toHaveText(
			COURSES[1].shown,
			{ timeout: 15_000 },
		);

		await page.keyboard.press('Escape');
		await expect(page.getByTestId('park-course-preview')).toHaveCount(0);
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}$`));
		await expect(page.getByTestId('park-course-card').nth(1).locator('button.lc-tap')).toBeFocused();
	});

	test("the preview closes from its button, and the course's name opens the course", async ({ page }) => {
		await page.goto(`${PARK_PATH}?course=5k`);
		const preview = page.getByTestId('park-course-preview');
		await expect(preview).toBeVisible({ timeout: 15_000 });
		await preview.getByRole('button', { name: 'Close preview' }).click();
		await expect(preview).toHaveCount(0);

		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click();
		await page.getByTestId('park-course-preview').getByTestId('park-course-preview-open').click();
		await page.waitForURL(`**${PARK_PATH}/5k`);
		// Back from the course pops to the park with the preview as it was.
		await page.getByTestId('park-course-back').click();
		await page.waitForURL(`**${PARK_PATH}?course=5k`);
		await expect(page.getByTestId('park-course-preview')).toBeVisible();
		await expect(page.getByTestId('park-back')).toHaveAccessibleName('Races & courses');
	});

	test('picking one card and then another previews the second without opening a course page, and Escape closes it', async ({
		page,
	}) => {
		await page.goto(PARK_PATH);
		const cards = page.getByTestId('park-course-card');
		await expect(cards).toHaveCount(2, { timeout: 15_000 });
		const first = cards.nth(0).locator('button.lc-tap');
		const second = cards.nth(1).locator('button.lc-tap');
		const heading = page.getByTestId('park-course-preview').getByRole('heading', { level: 2 });

		await first.click();
		await expect(heading).toHaveText(COURSES[0].shown);
		await second.click();
		await expect(heading).toHaveText(COURSES[1].shown);
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}\\?course=10k$`));
		await expect(second).toHaveAttribute('aria-pressed', 'true');
		await expect(first).not.toHaveAttribute('aria-pressed', 'true');
		await expect(page.getByTestId('park-course-back')).toHaveCount(0);
		await expect(page.getByRole('heading', { level: 1, name: PARK_NAME })).toBeVisible();

		await page.keyboard.press('Escape');
		await expect(page.getByTestId('park-course-preview')).toHaveCount(0);
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}$`));
		await expect(second).toBeFocused();
	});

	test('back closes an opened preview, and the park back link steps over it', async ({ page }) => {
		await page.goto('/races?show=courses');
		await page.getByTestId('park-card').filter({ hasText: PARK_NAME }).click({ timeout: 15_000 });
		await page.waitForURL(`**${PARK_PATH}`);
		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click();
		await expect(page.getByTestId('park-course-preview')).toBeVisible();

		await page.goBack();
		await expect(page.getByTestId('park-course-preview')).toHaveCount(0);
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}$`));

		await page.getByTestId('park-course-card').nth(1).locator('button.lc-tap').click();
		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click();
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}\\?course=5k$`));
		await page.getByTestId('park-back').click();
		await page.waitForURL('**/races?show=courses');
	});

	for (const order of ['before', 'after'] as const) {
		test(`one press of the park back link leaves, with the skip link used ${order} a preview opened`, async ({ page }) => {
			await page.goto('/races?show=courses');
			await page.getByTestId('park-card').filter({ hasText: PARK_NAME }).click({ timeout: 15_000 });
			await page.waitForURL(`**${PARK_PATH}`);
			const tap = page.getByTestId('park-course-card').first().locator('button.lc-tap');
			await expect(tap).toBeVisible({ timeout: 15_000 });
			if (order === 'before') await skipToMain(page);
			await tap.click();
			await expect(page.getByTestId('park-course-preview').locator(':focus')).toBeVisible();
			if (order === 'after') await skipToMain(page);
			await page.getByTestId('park-back').click();
			await page.waitForURL('**/races?show=courses');
		});
	}

	test('the preview closes on one press after the skip link', async ({ page }) => {
		await page.goto(PARK_PATH);
		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click({ timeout: 15_000 });
		const preview = page.getByTestId('park-course-preview');
		await expect(preview.locator(':focus')).toBeVisible();
		await skipToMain(page);
		await page.getByTestId('park-course-preview-close').click();
		await expect(preview).toHaveCount(0);
		await expect(page).toHaveURL(new RegExp(`${PARK_PATH}$`));
	});

	test("one press of a course page's back link returns to its park after the skip link", async ({ page }) => {
		await page.goto(PARK_PATH);
		await page.getByTestId('park-course-card').first().locator('button.lc-tap').click({ timeout: 15_000 });
		await page.getByTestId('park-course-preview-open').click();
		await page.waitForURL(`**${PARK_PATH}/5k`);
		await expect(page.getByTestId('park-course-back')).toHaveAccessibleName(PARK_NAME, { timeout: 15_000 });
		await skipToMain(page);
		await page.getByTestId('park-course-back').click();
		await page.waitForURL(`**${PARK_PATH}?course=5k`);
	});

	test('on a wide screen the courses and the map start on one line, the preview under the map', async ({ page }) => {
		await page.setViewportSize({ width: 1440, height: 900 });
		await page.goto(`${PARK_PATH}?course=10k`);
		const cards = page.getByTestId('park-course-card');
		await expect(cards).toHaveCount(2, { timeout: 15_000 });
		const map = page.locator('.map-frame');
		await expect(map).toBeVisible();
		const courses = await page.locator('section.courses').boundingBox();
		const frame = await map.boundingBox();
		expect(Math.abs((courses?.y ?? 0) - (frame?.y ?? 99))).toBeLessThanOrEqual(1);
		const preview = await page.getByTestId('park-course-preview').boundingBox();
		expect((preview?.y ?? 0) > (frame?.y ?? 0) + (frame?.height ?? 0) - 1, 'the preview sits under the map').toBe(true);
		await expect(page.getByTestId('park-website')).toHaveCount(0);
	});

	test("a closed course's preview gives no directions and no button: its name is the way on", async ({ page }) => {
		const admin = getAdminClient();
		const closed = await admin
			.from('park_courses')
			.update({ status: 'closed', status_note: CLOSED_NOTE })
			.eq('park_id', parkId as string)
			.eq('slug', '10k');
		if (closed.error) throw closed.error;
		try {
			await page.goto(`${PARK_PATH}?course=10k`);
			const preview = page.getByTestId('park-course-preview');
			await expect(preview.getByTestId('park-course-preview-closed')).toHaveText(CLOSED_NOTE, { timeout: 15_000 });
			await expect(preview.getByTestId('park-course-preview-status')).toHaveText('Closed');
			await expect(preview.getByTestId('park-course-preview-directions')).toHaveCount(0);
			await expect(preview.getByTestId('park-course-preview-start')).toHaveCount(0);
			const details = preview.getByTestId('park-course-preview-open');
			await expect(details).toHaveAttribute('href', `${PARK_PATH}/10k`);
			await expect(preview.locator('.btn')).toHaveCount(0);
		} finally {
			const reopened = await admin
				.from('park_courses')
				.update({ status: 'open', status_note: null })
				.eq('park_id', parkId as string)
				.eq('slug', '10k');
			if (reopened.error) throw reopened.error;
		}
	});

	test('a course closed for an alert names its source as a link, in the preview and on its page', async ({ page }) => {
		const lead = 'Closed: the National Park Service lists the Limberlost Trail as closed.';
		const source = 'https://www.nps.gov/zzzy/planyourvisit/conditions.htm';
		const admin = getAdminClient();
		const closed = await admin
			.from('park_courses')
			.update({ status: 'closed', status_note: `${lead} Source: National Park Service, ${source}` })
			.eq('park_id', parkId as string)
			.eq('slug', '10k');
		if (closed.error) throw closed.error;
		try {
			await page.goto(`${PARK_PATH}?course=10k`);
			const note = page.getByTestId('park-course-preview').getByTestId('park-course-preview-closed');
			await expect(note).toContainText(lead, { timeout: 15_000 });
			await expect(note).not.toContainText('https://');
			const link = note.getByRole('link', { name: 'Source: National Park Service' });
			await expect(link).toHaveAttribute('href', source);
			await expect(link).toHaveAttribute('rel', 'noopener noreferrer nofollow');
			await expect(link).toHaveAttribute('target', '_blank');

			await page.goto(`${PARK_PATH}/10k`);
			const onPage = page.getByTestId('park-course-closure-source');
			await expect(onPage).toHaveAttribute('href', source, { timeout: 15_000 });
			await expect(onPage).toHaveText('Source: National Park Service');
			await expect(page.locator('p.status-line', { has: onPage })).toContainText(lead);
			await expect(page.locator('p.status-line', { has: onPage })).not.toContainText('https://');
		} finally {
			const reopened = await admin
				.from('park_courses')
				.update({ status: 'open', status_note: null })
				.eq('park_id', parkId as string)
				.eq('slug', '10k');
			if (reopened.error) throw reopened.error;
		}
	});
});
