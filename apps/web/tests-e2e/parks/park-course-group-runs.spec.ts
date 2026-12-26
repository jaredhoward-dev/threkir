import { expect, test } from '../fixtures/test';

import { browserDayAt } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { USER_A } from '../fixtures/users';

/**
 * Upcoming group runs on the park and course pages (issue #1627): an event
 * that names a park course is listed on that course's page and on its park's
 * page, where the row also names the course; a weekly series is one row; an
 * event that has already been run is not listed; a row opens the event's
 * page; past five, Show more reveals the rest (decisions § 3352), and a read
 * that met the server's bound (mocked) says there may be more; a
 * signed-out reader sees a public club's run; and a runner's posted
 * run is listed for another runner and not for one its host has blocked
 * (decisions § 3339).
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
const courseIds: Record<string, string> = {};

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

test.describe('more group runs than the first block', () => {
	const EXTRA = 7;
	const extraIds: string[] = [];

	test.beforeAll(async () => {
		const inserted = await getAdminClient()
			.from('events')
			.insert(
				Array.from({ length: EXTRA }, (_, i) => ({
					club_id: clubId!,
					author_id: USER_A.id,
					title: `E2E Extra Loop ${i} ${TAG}`,
					category: 'run',
					timezone: 'UTC',
					is_public: true,
					starts_at: browserDayAt(10 + i, 9),
					park_course_id: courseIds['5k'],
				})),
			)
			.select('id');
		if (inserted.error) throw inserted.error;
		extraIds.push(...inserted.data.map((e) => e.id));
	});

	test.afterAll(async () => {
		if (extraIds.length) await getAdminClient().from('events').delete().in('id', extraIds);
	});

	test('show more reveals the rest in place, leaves, and hands focus to the first new run', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
		const section = page.getByTestId('park-group-runs');
		const rows = section.getByTestId('park-group-run');
		await expect(rows).toHaveCount(5, { timeout: 15_000 });
		await expect(rows.first().getByTestId('park-group-run-title')).toHaveText(UPCOMING);

		const more = section.getByTestId('park-group-runs-more');
		await expect(more).toHaveText('Show 3 more');
		await more.press('Enter');
		await expect(rows).toHaveCount(1 + EXTRA);
		await expect(more).toHaveCount(0);
		await expect(rows.nth(5)).toBeFocused();
		await expect(section.getByTestId('park-group-runs-capped')).toHaveCount(0);
	});
});

test('a read that met the server bound says there may be more once every row is shown', async ({
	page,
	mockRoute,
}) => {
	const READ_MAX = 100;
	const rows = Array.from({ length: READ_MAX }, (_, i) => ({
		id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
		title: `E2E Capped Loop ${i} ${TAG}`,
		starts_at: browserDayAt(1 + i, 9),
		timezone: 'UTC',
		recurrence_freq: null,
		recurrence_byday: null,
		recurrence_until: null,
		recurrence_count: null,
		park_course_id: courseIds['5k'],
		clubs: { name: CLUB_NAME, slug: CLUB_SLUG, kind: 'club' },
	}));
	await mockRoute(page, '**/rest/v1/rpc/park_course_group_runs*', (route) =>
		route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(rows) })
	);

	await page.goto(`/parks/us-va/${PARK_SLUG}/5k`);
	const section = page.getByTestId('park-group-runs');
	const listed = section.getByTestId('park-group-run');
	const more = section.getByTestId('park-group-runs-more');
	const capped = section.getByTestId('park-group-runs-capped');
	await expect(listed).toHaveCount(5, { timeout: 15_000 });

	for (let shown = 5; shown < READ_MAX; shown += 10) {
		await expect(capped).toHaveCount(0);
		await more.click();
		await expect(listed).toHaveCount(Math.min(shown + 10, READ_MAX));
	}
	await expect(more).toHaveCount(0);
	await expect(capped).toBeVisible();
});

// Last in the file: the posted run lands on the 10 km course, which the
// counts above also read through the park page.
test.describe.serial('a posted run on a course page, and a block', () => {
	const POSTED = `E2E Posted Ten ${TAG}`;
	const HOST_NAME = 'Course Run Host';
	let host: SagaUser;
	let blocked: SagaUser;
	let other: SagaUser;

	test.beforeAll(async () => {
		[host, blocked, other] = await createSagaUsers(3, {
			displayNames: [HOST_NAME, 'Course Run Blocked', 'Course Run Other'],
		});
		const client = await getUserClient({ email: host.email, password: host.password });
		const posted = await client.rpc('post_group_run', {
			p_title: POSTED,
			p_weekday: 'SA',
			p_start_time: '08:00',
			p_cadence: 'weekly',
			p_timezone: 'America/New_York',
			p_meet_label: 'Trailhead car park',
			p_meet_lat: BASE_LAT,
			p_meet_lng: LNG + 0.01,
			p_public_place_ack: true,
			p_park_course_id: courseIds['10k'],
		});
		if (posted.error) throw new Error(`post_group_run failed: ${posted.error.message}`);
		const block = await getAdminClient().from('user_blocks').insert({ blocker_id: host.id, blocked_id: blocked.id });
		if (block.error) throw block.error;
	});

	test.afterAll(async () => {
		await deleteSagaUsers([host, blocked, other].filter(Boolean));
	});

	test('a runner the host has not blocked sees the posted run', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: other.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		try {
			await page.goto(`/parks/us-va/${PARK_SLUG}/10k`);
			const rows = page.getByTestId('park-group-runs').getByTestId('park-group-run');
			await expect(rows).toHaveCount(2, { timeout: 15_000 });
			const row = rows.filter({ hasText: POSTED });
			await expect(row.getByTestId('park-group-run-host')).toContainText(`Posted by ${HOST_NAME}`);
		} finally {
			await ctx.close();
		}
	});

	test('a runner the host blocked sees the club run and not the posted one', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: blocked.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		try {
			await page.goto(`/parks/us-va/${PARK_SLUG}/10k`);
			const section = page.getByTestId('park-group-runs');
			const rows = section.getByTestId('park-group-run');
			await expect(rows).toHaveCount(1, { timeout: 15_000 });
			await expect(rows.first().getByTestId('park-group-run-title')).toHaveText(SERIES);
			await expect(section).not.toContainText(POSTED);
		} finally {
			await ctx.close();
		}
	});
});
