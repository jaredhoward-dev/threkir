import { expect, test } from '../fixtures/test';

import { browserDayAt } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Upcoming group runs on the park and course pages (issue #1627): an event
 * that names a park course is listed on that course's page and on its park's
 * page, where the row also names the course; a weekly series is one row; an
 * event that has already been run is not listed; a row opens the event's
 * page; and a signed-out reader sees a public club's run.
 *
 * Every row is planted (service role) in one park under a unique slug, at
 * (37.1, -78.9), which no seed row or other spec uses, and removed afterwards.
 */

const M_PER_DEG_LAT = 111_320;
const BASE_LAT = 37.1;
const LNG = -78.9;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-group-runs-park-${TAG}`;
const CLUB_SLUG = `e2e-group-runs-club-${TAG}`;
const CLUB_NAME = `E2E Course Runners ${TAG}`;
const UPCOMING = `E2E Saturday Loop ${TAG}`;
const PAST = `E2E Last Week Loop ${TAG}`;
const SERIES = `E2E Weekly Ten ${TAG}`;
const WEEKDAYS = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'] as const;

const COURSES = [
	{ slug: '5k', name: `Group 5 km ${TAG}`, distanceM: 5_000 },
	{ slug: '10k', name: `Group 10 km ${TAG}`, distanceM: 10_000 },
] as const;

let parkId: string | null = null;
let clubId: string | null = null;
let upcomingId = '';
const segmentIds: string[] = [];
const eventIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: `E2E Group Runs State Park ${TAG}`,
			kind: 'park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-group-runs-park',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;

	const courseIds: Record<string, string> = {};
	for (const [i, c] of COURSES.entries()) {
		const lng = LNG + i * 0.01;
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: BASE_LAT, lng },
					{ lat: BASE_LAT + 1000 / M_PER_DEG_LAT, lng },
				],
				distance_m: c.distanceM,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentIds.push(seg.data.id);
		const course = await admin
			.from('park_courses')
			.insert({
				park_id: parkId,
				global_segment_id: seg.data.id,
				slug: c.slug,
				course_shape: 'loop',
				geometry_source: 'osm',
				checkpoints: [{ lat: BASE_LAT + 500 / M_PER_DEG_LAT, lng }],
				laps: 1,
			})
			.select('id')
			.single();
		if (course.error) throw course.error;
		courseIds[c.slug] = course.data.id;
	}

	const club = await admin
		.from('clubs')
		.insert({ owner_id: USER_A.id, name: CLUB_NAME, slug: CLUB_SLUG, is_public: true })
		.select('id')
		.single();
	if (club.error) throw club.error;
	clubId = club.data.id;

	const seriesStart = browserDayAt(-28, 7);
	const events = [
		{ title: UPCOMING, starts_at: browserDayAt(3, 9), park_course_id: courseIds['5k'] },
		{ title: PAST, starts_at: browserDayAt(-3, 9), park_course_id: courseIds['5k'] },
		{
			title: SERIES,
			starts_at: seriesStart,
			park_course_id: courseIds['10k'],
			recurrence_freq: 'weekly',
			recurrence_byday: [WEEKDAYS[new Date(seriesStart).getUTCDay()]],
		},
	];
	for (const e of events) {
		const inserted = await admin
			.from('events')
			.insert({ club_id: clubId, author_id: USER_A.id, category: 'run', timezone: 'UTC', is_public: true, ...e })
			.select('id')
			.single();
		if (inserted.error) throw inserted.error;
		eventIds.push(inserted.data.id);
		if (e.title === UPCOMING) upcomingId = inserted.data.id;
	}
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (eventIds.length) await admin.from('events').delete().in('id', eventIds);
	if (clubId) await admin.from('clubs').delete().eq('id', clubId);
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

test.describe('group runs on park and course pages', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the course page lists its upcoming run and not the one already run', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const section = page.getByTestId('park-group-runs');
		await expect(section).toBeVisible({ timeout: 15_000 });
		await expect(section.getByRole('heading', { name: 'Group runs on this course' })).toBeVisible();

		const rows = section.getByTestId('park-group-run');
		await expect(rows).toHaveCount(1);
		const row = rows.first();
		await expect(row.getByTestId('park-group-run-title')).toHaveText(UPCOMING);
		await expect(row.getByTestId('park-group-run-when')).toContainText('9:00');
		await expect(row.getByTestId('park-group-run-host')).toHaveText(`Hosted by ${CLUB_NAME}`);
		await expect(row.getByTestId('park-group-run-course')).toHaveCount(0);
		await expect(row).toHaveAttribute('href', `/clubs/${CLUB_SLUG}/events/${upcomingId}`);
		await expect(section).not.toContainText(PAST);
		await expect(section).not.toContainText(SERIES);

		await row.click();
		await expect(page).toHaveURL(new RegExp(`/clubs/${CLUB_SLUG}/events/${upcomingId}`));
	});

	test('the park page lists the runs on every course, each naming its course', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}`);
		const section = page.getByTestId('park-group-runs');
		await expect(section).toBeVisible({ timeout: 15_000 });
		await expect(section.getByRole('heading', { name: 'Group runs in this park' })).toBeVisible();

		const rows = section.getByTestId('park-group-run');
		await expect(rows).toHaveCount(2);
		await expect(section).not.toContainText(PAST);

		const upcoming = rows.filter({ hasText: UPCOMING });
		await expect(upcoming.getByTestId('park-group-run-course')).toContainText(COURSES[0].name);
		await expect(upcoming).toHaveAttribute('href', `/clubs/${CLUB_SLUG}/events/${upcomingId}`);

		// The weekly series began four weeks ago and is one row, at its next
		// occurrence, on the course it names.
		const series = rows.filter({ hasText: SERIES });
		await expect(series).toHaveCount(1);
		await expect(series.getByTestId('park-group-run-course')).toContainText(COURSES[1].name);
		await expect(series.getByTestId('park-group-run-when')).toContainText('7:00');
	});
});

test.describe('group runs on a course, signed out', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('a public club run on the course is listed for a signed-out reader', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const rows = page.getByTestId('park-group-runs').getByTestId('park-group-run');
		await expect(rows).toHaveCount(1, { timeout: 15_000 });
		await expect(rows.first().getByTestId('park-group-run-title')).toHaveText(UPCOMING);
		await expect(rows.first()).toHaveAttribute('href', `/clubs/${CLUB_SLUG}/events/${upcomingId}`);
	});
});
