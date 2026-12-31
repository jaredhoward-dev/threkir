import { expect, test } from '../fixtures/test';

import { browserDayAt } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, deleteRun, insertEvent, insertRun } from '../fixtures/simulate';
import { USER_A, USER_B, USER_C_PRO } from '../fixtures/users';

/**
 * A group run that names a park course (issue #1627). The event page says
 * "Runs <course>" with a link to the course page, shows the course's length
 * when the event gives no distance, says when the course is closed, and
 * lists "Course times from this run": each going attendee's time on the
 * course that started inside the occurrence's window (30 minutes before to
 * 2 hours after). The club's event list says "Runs <course>" too.
 *
 * USER_A owns Richmond and reads the page. Alex (USER_B) and Morgan
 * (USER_C_PRO) are going; Alex ran the course ten minutes after the start,
 * Morgan three hours after it.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const HOUR_MS = 3600 * 1000;
const tag = () => `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;

interface Planted {
	parkId: string;
	parkSlug: string;
	courseId: string;
	courseName: string;
	segmentId: string;
	runIds: string[];
	eventIds: string[];
}

async function plant(): Promise<Planted> {
	const admin = getAdminClient();
	const t = tag();
	const courseName = `E2E Group Loop ${t}`;
	const { data: seg, error: segErr } = await admin
		.from('global_segments')
		.insert({
			name: courseName,
			waypoints: [
				{ lat: 37.31, lng: -78.71 },
				{ lat: 37.319, lng: -78.71 },
			],
			distance_m: 1000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (segErr) throw segErr;
	const parkSlug = `e2e-group-park-${t}`;
	const { data: park, error: parkErr } = await admin
		.from('parks')
		.insert({
			slug: parkSlug,
			name: `E2E Group State Park ${t}`,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (parkErr) throw parkErr;
	const { data: course, error: courseErr } = await admin
		.from('park_courses')
		.insert({
			park_id: park.id,
			global_segment_id: seg.id,
			slug: 'group-loop',
			course_shape: 'out_and_back',
			geometry_source: 'osm',
		})
		.select('id')
		.single();
	if (courseErr) throw courseErr;
	return {
		parkId: park.id,
		parkSlug,
		courseId: course.id,
		courseName,
		segmentId: seg.id,
		runIds: [],
		eventIds: [],
	};
}

async function effort(p: Planted, userId: string, timeS: number, at: Date): Promise<string> {
	const runId = await insertRun({
		user_id: userId,
		started_at: at.toISOString(),
		duration_s: timeS + 60,
		distance_m: 1000,
		is_public: true,
	});
	p.runIds.push(runId);
	const { error } = await getAdminClient().from('global_segment_efforts').insert({
		global_segment_id: p.segmentId,
		run_id: runId,
		user_id: userId,
		time_seconds: timeS,
		started_at: at.toISOString(),
		matched_by: 'gate',
	});
	if (error) throw error;
	return runId;
}

async function courseEvent(p: Planted, title: string, startsAt: string): Promise<string> {
	const admin = getAdminClient();
	const id = await insertEvent({
		club_id: RICHMOND_CLUB_ID,
		author_id: USER_A.id,
		title,
		category: 'run',
		starts_at: startsAt,
	});
	p.eventIds.push(id);
	const { error } = await admin.from('events').update({ park_course_id: p.courseId }).eq('id', id);
	if (error) throw error;
	return id;
}

async function teardown(p: Planted | null) {
	if (!p) return;
	for (const id of p.eventIds) await deleteEvent(id).catch(() => {});
	for (const id of p.runIds) await deleteRun(id).catch(() => {});
	const admin = getAdminClient();
	await admin.from('parks').delete().eq('id', p.parkId).then(() => {}, () => {});
	await admin.from('global_segments').delete().eq('id', p.segmentId).then(() => {}, () => {});
}

test.describe('a group run on a park course', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let planted: Planted | null = null;

	test.afterEach(async () => {
		await teardown(planted);
		planted = null;
	});

	test('the event page links the course and lists the times set inside the window', async ({ page }) => {
		planted = await plant();
		const startsAt = browserDayAt(-2, 8);
		const start = new Date(startsAt);
		const eventId = await courseEvent(planted, `e2e-course-run ${tag()}`, startsAt);
		await getAdminClient()
			.from('event_attendees')
			.insert([
				{ event_id: eventId, user_id: USER_B.id, status: 'going', instance_start: startsAt },
				{ event_id: eventId, user_id: USER_C_PRO.id, status: 'going', instance_start: startsAt },
			]);
		const alexRun = await effort(planted, USER_B.id, 1500, new Date(start.getTime() + 10 * 60 * 1000));
		await effort(planted, USER_C_PRO.id, 1400, new Date(start.getTime() + 3 * HOUR_MS));

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { name: /e2e-course-run/ })).toBeVisible({ timeout: 10_000 });

		const section = page.getByTestId('event-park-course');
		const link = section.getByTestId('event-park-course-link');
		await expect(link).toHaveText(`Runs ${planted.courseName}`);
		await expect(link).toHaveAttribute('href', `/parks/us-va/${planted.parkSlug}/group-loop`);
		await expect(section.getByTestId('event-park-course-park')).toContainText('E2E Group State Park');
		await expect(section.getByTestId('event-park-course-distance')).toBeVisible();
		await expect(section.getByTestId('event-park-course-closure')).toHaveCount(0);

		await expect(section.getByRole('heading', { name: 'Course times from this run' })).toBeVisible();
		const times = section.getByTestId('event-course-time');
		await expect(times).toHaveCount(1);
		await expect(times).toContainText('Alex Chen');
		await expect(times).toContainText('25:00');
		await expect(times).toHaveAttribute('href', `/runs/${alexRun}`);
		await expect(section).not.toContainText('Morgan Lee');
	});

	test("a weekly run keeps the times from this morning's occurrence for a day, not next week's empty list", async ({
		page,
	}) => {
		planted = await plant();
		// The series began a week before an occurrence that started three hours
		// ago; the page's next occurrence is four days and 21 hours away.
		const minute = 60 * 1000;
		const latest = new Date(Math.floor((Date.now() - 3 * HOUR_MS) / minute) * minute);
		const first = new Date(latest.getTime() - 7 * 24 * HOUR_MS);
		const weekday = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'][first.getUTCDay()];
		const admin = getAdminClient();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e-course-weekly ${tag()}`,
			category: 'run',
			starts_at: first.toISOString(),
			recurrence_freq: 'weekly',
			recurrence_byday: [weekday],
			timezone: 'UTC',
		});
		planted.eventIds.push(eventId);
		const linked = await admin.from('events').update({ park_course_id: planted.courseId }).eq('id', eventId);
		if (linked.error) throw linked.error;
		const going = await admin.from('event_attendees').insert([
			{ event_id: eventId, user_id: USER_B.id, status: 'going', instance_start: latest.toISOString() },
			{ event_id: eventId, user_id: USER_C_PRO.id, status: 'going', instance_start: first.toISOString() },
		]);
		if (going.error) throw going.error;
		// Alex ran this morning's occurrence; Morgan ran last week's.
		const alexRun = await effort(planted, USER_B.id, 1500, new Date(latest.getTime() + 10 * minute));
		await effort(planted, USER_C_PRO.id, 1400, new Date(first.getTime() + 10 * minute));

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { name: /e2e-course-weekly/ })).toBeVisible({ timeout: 10_000 });

		const section = page.getByTestId('event-park-course');
		await expect(section.getByRole('heading', { name: 'Course times from this run' })).toBeVisible();
		const times = section.getByTestId('event-course-time');
		await expect(times).toHaveCount(1, { timeout: 10_000 });
		await expect(times).toContainText('Alex Chen');
		await expect(times).toHaveAttribute('href', `/runs/${alexRun}`);
		await expect(section).not.toContainText('Morgan Lee');
	});

	test('course times that fail to load offer Retry, which reads only the times again', async ({
		page,
		mockRoute,
	}) => {
		planted = await plant();
		const startsAt = browserDayAt(-2, 8);
		const start = new Date(startsAt);
		const eventId = await courseEvent(planted, `e2e-course-retry ${tag()}`, startsAt);
		await getAdminClient()
			.from('event_attendees')
			.insert([{ event_id: eventId, user_id: USER_B.id, status: 'going', instance_start: startsAt }]);
		await effort(planted, USER_B.id, 1500, new Date(start.getTime() + 10 * 60 * 1000));

		let failing = true;
		await mockRoute(page, '**/rest/v1/rpc/event_course_times*', async (route) => {
			if (failing) {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated course times failure' }),
				});
				return;
			}
			await route.fallback();
		});

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { name: /e2e-course-retry/ })).toBeVisible({ timeout: 10_000 });
		await page.evaluate(() => {
			document.body.dataset.e2eKept = 'yes';
		});

		const section = page.getByTestId('event-park-course');
		const status = section.getByTestId('event-course-times-status');
		await expect(status).toHaveAttribute('aria-live', 'polite');
		await expect(status.getByTestId('event-course-times-failed')).toHaveText("Couldn't load the course times.");
		// The rest of the block read fine and stays.
		await expect(section.getByTestId('event-park-course-link')).toHaveText(`Runs ${planted.courseName}`);

		const retry = status.getByTestId('event-course-times-retry');
		await expect(retry).toHaveText('Retry');
		await retry.click();
		await expect(status.getByTestId('event-course-times-failed')).toBeVisible();
		await expect(retry).toBeFocused();

		failing = false;
		await retry.click();
		const times = section.getByTestId('event-course-time');
		await expect(times).toHaveCount(1);
		await expect(times).toContainText('Alex Chen');
		await expect(status).toBeEmpty();
		await expect(section.getByTestId('event-course-times')).toBeFocused();
		// The page was not reloaded to get there.
		await expect(page.locator('body')).toHaveAttribute('data-e2e-kept', 'yes');
	});

	test('an event with nobody timed says so, and a closed course is named on the event', async ({ page }) => {
		planted = await plant();
		const startsAt = browserDayAt(-2, 8);
		const eventId = await courseEvent(planted, `e2e-course-closed ${tag()}`, startsAt);
		const { error } = await getAdminClient()
			.from('park_courses')
			.update({ status: 'closed' })
			.eq('id', planted.courseId);
		if (error) throw error;

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { name: /e2e-course-closed/ })).toBeVisible({ timeout: 10_000 });

		const section = page.getByTestId('event-park-course');
		await expect(section.getByTestId('event-park-course-link')).toHaveText(`Runs ${planted.courseName}`);
		await expect(section.getByTestId('event-park-course-closure')).toContainText('This course is closed right now');
		await expect(section.getByTestId('event-course-times-empty')).toBeVisible();
		await expect(section.getByTestId('event-course-time')).toHaveCount(0);
	});

	test('an event naming no course shows no course block', async ({ page }) => {
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e-no-course ${tag()}`,
			category: 'run',
			starts_at: browserDayAt(-2, 8),
		});
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.getByRole('heading', { name: /e2e-no-course/ })).toBeVisible({ timeout: 10_000 });
			await expect(page.getByRole('heading', { name: /Attendees/ })).toBeVisible();
			await expect(page.getByTestId('event-park-course')).toHaveCount(0);
		} finally {
			await deleteEvent(eventId).catch(() => {});
		}
	});

	test("the club's event list says which course an upcoming run is on", async ({ page }) => {
		planted = await plant();
		const title = `e2e-course-upcoming ${tag()}`;
		await courseEvent(planted, title, browserDayAt(7, 8));

		await page.goto('/clubs/richmond-run-club?tab=events');
		const row = page.locator('.event-row', { hasText: title });
		await expect(row).toBeVisible({ timeout: 10_000 });
		await expect(row.getByTestId('event-row-course')).toContainText(`Runs ${planted.courseName}`);
	});
});
