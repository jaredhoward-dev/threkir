import { expect, test } from '../fixtures/test';

import { browserDate, browserDayAt } from '../fixtures/dates';
import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { openEventActions } from '../fixtures/event-actions';

/**
 * The event editor's "Runs a park course" picker (issue #1627, decisions
 * § 3023): an organiser links a live park course to a club event, sees the
 * park's group-permit line, and the link is stored on the event without the
 * course's distance being copied. Reopening the editor shows the course, it
 * can be removed, and a course that closed after it was linked says so.
 *
 * Ranking and the refusal check are unit-tested in
 * src/lib/social/event_park_course_picker.test.ts; this pins the wiring
 * against real rows.
 *
 * Fixtures sit at (47.61, 9.83), which no seed row or other spec touches.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const TAG = crypto.randomUUID().slice(0, 8);
const PARK_NAME = `E2E Picker Park ${TAG}`;
const COURSE_NAME = `E2E Picker Loop ${TAG}`;
// The line leads with an aria-hidden icon ligature, so the notice is matched
// as its own text, not as the line's whole textContent.
const PERMIT_NOTICE =
	'Park rules apply. A group run or an event here may need a permit from the park, so check with the park first.';

let parkId: string | null = null;
let segmentId: string | null = null;
let courseId: string | null = null;

test.describe('event editor park course picker (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });
	test.describe.configure({ mode: 'serial' });

	let eventId: string | null = null;

	test.beforeAll(async () => {
		const admin = getAdminClient();
		const seg = await admin
			.from('global_segments')
			.insert({
				name: COURSE_NAME,
				waypoints: [
					{ lat: 47.61, lng: 9.83 },
					{ lat: 47.6145, lng: 9.83 },
					{ lat: 47.61, lng: 9.8301 },
				],
				distance_m: 1000,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentId = seg.data.id;
		const park = await admin
			.from('parks')
			.insert({
				slug: `e2e-picker-park-${TAG}`,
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
		const course = await admin
			.from('park_courses')
			.insert({
				park_id: parkId,
				global_segment_id: segmentId,
				slug: 'picker-loop',
				course_shape: 'loop',
				geometry_source: 'osm',
				checkpoints: [{ lat: 47.6145, lng: 9.83 }],
				laps: 1,
			})
			.select('id')
			.single();
		if (course.error) throw course.error;
		courseId = course.data.id;
	});

	test.afterEach(async () => {
		if (eventId) {
			try {
				await deleteEvent(eventId);
			} catch (_) {
				/* best-effort cleanup */
			}
			eventId = null;
		}
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		if (parkId) await admin.from('parks').delete().eq('id', parkId);
		if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
	});

	test('organiser links a course on create, sees the permit line, reopens it and removes it', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const title = `e2e-event-park-course ${TAG}`;

		await page.goto('/clubs/richmond-run-club');
		await expect(page.getByRole('heading', { level: 1, name: 'Richmond Run Club' })).toBeVisible({
			timeout: 10_000,
		});
		await page.getByRole('button', { name: /New event/ }).click();
		const modal = page.locator('.modal', { hasText: 'New event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByPlaceholder('Sunday long run').fill(title);
		await modal.locator('input[type="date"]').first().fill(browserDate(7));
		await modal.locator('input[type="time"]').first().fill('07:30');

		// Nothing is linked yet, so there is no permit line.
		await expect(modal.getByTestId('event-park-course-permit')).toHaveCount(0);

		// The park's name finds its course; the option names both.
		await modal.getByTestId('event-park-course-search').fill(PARK_NAME);
		const option = modal.getByTestId('event-park-course-option').filter({ hasText: COURSE_NAME });
		await expect(option).toBeVisible({ timeout: 10_000 });
		await expect(option).toContainText(PARK_NAME);
		await option.click();

		const chosen = modal.getByTestId('event-park-course-chosen');
		await expect(chosen).toContainText(COURSE_NAME);
		await expect(chosen).toContainText(PARK_NAME);
		await expect(
			modal.getByTestId('event-park-course-permit').getByText(PERMIT_NOTICE, { exact: true }),
		).toBeVisible();
		await expect(modal.getByTestId('event-park-course-distance-hint')).toBeVisible();
		await expect(modal.getByTestId('event-park-course-closed')).toHaveCount(0);

		await modal.getByRole('button', { name: /Create event/ }).click();
		await expect(modal).toHaveCount(0, { timeout: 10_000 });

		await page.getByRole('tab', { name: /^Events/ }).click();
		const eventRow = page.locator(`a[href*="/events/"]`, { hasText: title });
		await expect(eventRow).toBeVisible({ timeout: 10_000 });
		const href = (await eventRow.getAttribute('href')) ?? '';
		eventId = href.match(/\/events\/([0-9a-f-]+)$/)![1];

		// The course is linked and its distance is not copied onto the event.
		const created = await readRow(
			'events by id',
			admin.from('events').select('park_course_id, distance_m, route_id').eq('id', eventId).single(),
		);
		expect(created.park_course_id).toBe(courseId);
		expect(created.distance_m).toBeNull();
		expect(created.route_id).toBeNull();

		// Reopening the editor shows the course the event names.
		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 10_000 });
		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const edit = page.locator('.modal', { hasText: 'Edit event' });
		await expect(edit).toBeVisible({ timeout: 5_000 });
		await expect(edit.getByTestId('event-park-course-chosen')).toContainText(COURSE_NAME, {
			timeout: 10_000,
		});
		await expect(
			edit.getByTestId('event-park-course-permit').getByText(PERMIT_NOTICE, { exact: true }),
		).toBeVisible();

		// Removing it brings the search back and saves a null link.
		await edit.getByTestId('event-park-course-clear').click();
		await expect(edit.getByTestId('event-park-course-chosen')).toHaveCount(0);
		await expect(edit.getByTestId('event-park-course-permit')).toHaveCount(0);
		await expect(edit.getByTestId('event-park-course-search')).toBeFocused();
		await edit.getByRole('button', { name: 'Save changes' }).click();
		await expect(edit).toHaveCount(0, { timeout: 10_000 });

		const cleared = await readRow(
			'events by id',
			admin.from('events').select('park_course_id').eq('id', eventId).single(),
		);
		expect(cleared.park_course_id).toBeNull();
	});

	test('a course that closes while the form is open is refused by the server beside the field, and nothing is saved', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const title = `e2e-event-park-course-refused ${TAG}`;
		await page.goto('/clubs/richmond-run-club');
		await expect(page.getByRole('heading', { level: 1, name: 'Richmond Run Club' })).toBeVisible({
			timeout: 10_000,
		});
		await page.getByRole('button', { name: /New event/ }).click();
		const modal = page.locator('.modal', { hasText: 'New event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByPlaceholder('Sunday long run').fill(title);
		await modal.locator('input[type="date"]').first().fill(browserDate(7));
		await modal.locator('input[type="time"]').first().fill('07:30');
		await modal.getByTestId('event-park-course-search').fill(PARK_NAME);
		const option = modal.getByTestId('event-park-course-option').filter({ hasText: COURSE_NAME });
		await expect(option).toBeVisible({ timeout: 10_000 });
		await option.click();
		await expect(modal.getByTestId('event-park-course-chosen')).toContainText(COURSE_NAME);

		// The page offered it while it was open; the trigger is the last word.
		const close = await admin.from('park_courses').update({ status: 'closed' }).eq('id', courseId!);
		if (close.error) throw close.error;
		try {
			await modal.getByRole('button', { name: /Create event/ }).click();
			await expect(modal.getByTestId('event-park-course-refusal')).toHaveText(
				"This course isn't open to runners right now, so it can't be linked. Pick another course or remove it.",
				{ timeout: 10_000 },
			);
			await expect(
				modal.getByText("The event wasn't saved: the park course you picked isn't open to runners right now."),
			).toBeVisible();
			await expect(modal).toBeVisible();
			const { data, error } = await admin.from('events').select('id').eq('title', title);
			if (error) throw error;
			expect(data).toEqual([]);
		} finally {
			const reopen = await admin.from('park_courses').update({ status: 'open' }).eq('id', courseId!);
			if (reopen.error) throw reopen.error;
		}
	});

	test('switching a group run to another type drops the picked course, and a social event saves without one', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const title = `e2e-event-park-course-switch ${TAG}`;
		await page.goto('/clubs/richmond-run-club');
		await expect(page.getByRole('heading', { level: 1, name: 'Richmond Run Club' })).toBeVisible({
			timeout: 10_000,
		});
		await page.getByRole('button', { name: /New event/ }).click();
		const modal = page.locator('.modal', { hasText: 'New event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByPlaceholder('Sunday long run').fill(title);
		await modal.locator('input[type="date"]').first().fill(browserDate(7));
		await modal.locator('input[type="time"]').first().fill('07:30');

		const pickCourse = async () => {
			await modal.getByTestId('event-park-course-search').fill(PARK_NAME);
			const option = modal.getByTestId('event-park-course-option').filter({ hasText: COURSE_NAME });
			await expect(option).toBeVisible({ timeout: 10_000 });
			await option.click();
			await expect(modal.getByTestId('event-park-course-chosen')).toContainText(COURSE_NAME);
		};

		await pickCourse();
		await modal.getByRole('radio', { name: 'Class' }).click();
		await expect(modal.getByTestId('event-park-course-field')).toHaveCount(0);
		await modal.getByRole('radio', { name: 'Group run' }).click();
		await expect(modal.getByTestId('event-park-course-search')).toBeVisible();
		await expect(modal.getByTestId('event-park-course-chosen')).toHaveCount(0);

		await pickCourse();
		await modal.getByRole('radio', { name: 'Social' }).click();
		await expect(modal.getByTestId('event-park-course-field')).toHaveCount(0);
		await modal.getByRole('button', { name: /Create event/ }).click();
		await expect(modal).toHaveCount(0, { timeout: 10_000 });

		const created = await readRow(
			'events by title',
			admin.from('events').select('id, category, park_course_id').eq('title', title).single(),
		);
		eventId = created.id;
		expect(created.category).toBe('social');
		expect(created.park_course_id).toBeNull();
	});

	test('a course that closed after it was linked says so, is not offered again, and the link survives a save', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const title = `e2e-event-park-course-closed ${TAG}`;
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: browserDayAt(5, 7, 30),
		});
		const link = await admin.from('events').update({ park_course_id: courseId }).eq('id', eventId);
		if (link.error) throw link.error;
		const close = await admin.from('park_courses').update({ status: 'closed' }).eq('id', courseId!);
		if (close.error) throw close.error;

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 10_000 });
		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const edit = page.locator('.modal', { hasText: 'Edit event' });
		await expect(edit).toBeVisible({ timeout: 5_000 });
		await expect(edit.getByTestId('event-park-course-chosen')).toContainText(COURSE_NAME, {
			timeout: 10_000,
		});
		await expect(edit.getByTestId('event-park-course-closed')).toHaveText(
			'This course is closed right now. The event keeps the link, and no course times are set while it is closed.',
		);

		// An edit that leaves the link alone is not refused.
		await edit.getByPlaceholder('e.g. North Gate, Central Park').fill('Boathouse car park');
		await edit.getByRole('button', { name: 'Save changes' }).click();
		await expect(edit).toHaveCount(0, { timeout: 10_000 });
		const kept = await readRow(
			'events by id',
			admin.from('events').select('park_course_id, meet_label').eq('id', eventId).single(),
		);
		expect(kept.park_course_id).toBe(courseId);
		expect(kept.meet_label).toBe('Boathouse car park');

		// A closed course is not offered to a new pick.
		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const again = page.locator('.modal', { hasText: 'Edit event' });
		await expect(again).toBeVisible({ timeout: 5_000 });
		await again.getByTestId('event-park-course-clear').click();
		await again.getByTestId('event-park-course-search').fill(PARK_NAME);
		await expect(again.getByTestId('event-park-course-empty')).toBeVisible({ timeout: 10_000 });
		await expect(again.getByTestId('event-park-course-option')).toHaveCount(0);
	});
});
