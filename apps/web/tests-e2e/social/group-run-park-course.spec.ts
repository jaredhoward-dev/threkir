import type { Browser, BrowserContext } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { readRow } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * A posted group run names the park course it runs (issue #1627,
 * migration 20280223100500): `post_group_run` takes the course, and the
 * host's edit form carries the same "Runs a park course" picker as the club
 * event editor. A course that is not live is refused beside the field and
 * nothing is saved.
 *
 * The picker's own search and ranking are pinned by
 * clubs/event-park-course-picker.spec.ts; this pins the posted run's wiring.
 *
 * Fixtures sit at (47.63, 9.85), which no seed row or other spec touches.
 */

const TAG = crypto.randomUUID().slice(0, 8);
const PARK_NAME = `E2E Posted Run Park ${TAG}`;
const COURSE_NAME = `E2E Posted Run Loop ${TAG}`;
const CLOSED_NAME = `E2E Posted Run Closed ${TAG}`;
const AT = { latitude: 47.63, longitude: 9.85 };

async function contextFor(browser: Browser, user: { storageStatePath: string }): Promise<BrowserContext> {
	const ctx = await browser.newContext({ storageState: user.storageStatePath });
	await acceptCookieConsent(ctx);
	return ctx;
}

test.describe.serial('a posted group run on a park course (web)', () => {
	let host: SagaUser;
	let parkId: string | null = null;
	const segmentIds: string[] = [];
	let courseId = '';
	let closedId = '';
	let eventId = '';

	test.beforeAll(async () => {
		[host] = await createSagaUsers(1, { displayNames: ['Course Run Host'] });
		const admin = getAdminClient();
		for (const name of [COURSE_NAME, CLOSED_NAME]) {
			const seg = await admin
				.from('global_segments')
				.insert({
					name,
					waypoints: [
						{ lat: AT.latitude, lng: AT.longitude },
						{ lat: AT.latitude + 0.0045, lng: AT.longitude },
						{ lat: AT.latitude, lng: AT.longitude + 0.0001 },
					],
					distance_m: 1000,
					surface: 'trail',
					country_code: 'US',
				})
				.select('id')
				.single();
			if (seg.error) throw seg.error;
			segmentIds.push(seg.data.id);
		}
		const park = await admin
			.from('parks')
			.insert({
				slug: `e2e-posted-run-park-${TAG}`,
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
		// One insert of two rows sends the union of their keys, and PostgREST
		// writes null, not the column default, for a key a row leaves out, so
		// both rows name their status.
		const courses = await admin
			.from('park_courses')
			.insert([
				{
					park_id: parkId,
					global_segment_id: segmentIds[0],
					slug: 'posted-loop',
					course_shape: 'loop',
					geometry_source: 'osm',
					checkpoints: [{ lat: AT.latitude + 0.0045, lng: AT.longitude }],
					laps: 1,
					status: 'open',
				},
				{
					park_id: parkId,
					global_segment_id: segmentIds[1],
					slug: 'posted-closed',
					course_shape: 'loop',
					geometry_source: 'osm',
					checkpoints: [{ lat: AT.latitude + 0.0045, lng: AT.longitude }],
					laps: 1,
					status: 'closed',
				},
			])
			.select('id, slug');
		if (courses.error) throw courses.error;
		courseId = courses.data.find((c) => c.slug === 'posted-loop')!.id;
		closedId = courses.data.find((c) => c.slug === 'posted-closed')!.id;
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		if (eventId) await admin.from('events').delete().eq('id', eventId);
		if (parkId) await admin.from('parks').delete().eq('id', parkId);
		if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
		await deleteSagaUsers([host].filter(Boolean));
	});

	test('post_group_run stores the course it is given, and refuses a closed one', async () => {
		const client = await getUserClient({ email: host.email, password: host.password });
		const base = {
			p_weekday: 'SA',
			p_start_time: '08:00',
			p_cadence: 'weekly',
			p_timezone: 'Europe/Zurich',
			p_meet_label: 'Boathouse',
			p_meet_lat: AT.latitude,
			p_meet_lng: AT.longitude,
			p_public_place_ack: true,
		};
		const refused = await client.rpc('post_group_run', {
			...base,
			p_title: `E2E Closed Course Run ${TAG}`,
			p_park_course_id: closedId,
		});
		expect(refused.error?.code).toBe('23514');
		expect(refused.error?.message).toContain('event_park_course_not_live');

		const { data, error } = await client.rpc('post_group_run', {
			...base,
			p_title: `E2E Course Run ${TAG}`,
			p_park_course_id: courseId,
		});
		if (error) throw new Error(`post_group_run failed: ${error.message}`);
		eventId = data as string;
		const row = await readRow(
			'posted run',
			getAdminClient().from('events').select('park_course_id').eq('id', eventId).single(),
		);
		expect(row.park_course_id).toBe(courseId);
	});

	test('the host sees the course in the edit form, removes it and links it again', async ({ browser }) => {
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-edit').click();
			const form = page.getByTestId('group-run-form');
			await expect(form).toBeVisible();
			const chosen = form.getByTestId('event-park-course-chosen');
			await expect(chosen).toContainText(COURSE_NAME, { timeout: 10_000 });

			await form.getByTestId('event-park-course-clear').click();
			await form.getByTestId('group-run-submit').click();
			await expect(form).toHaveCount(0, { timeout: 10_000 });
			const cleared = await readRow(
				'run after removing the course',
				getAdminClient().from('events').select('park_course_id').eq('id', eventId).single(),
			);
			expect(cleared.park_course_id).toBeNull();

			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-edit').click();
			await form.getByTestId('event-park-course-search').fill(PARK_NAME);
			const option = form.getByTestId('event-park-course-option').filter({ hasText: COURSE_NAME });
			await expect(option).toBeVisible({ timeout: 10_000 });
			await option.click();
			await form.getByTestId('group-run-submit').click();
			await expect(form).toHaveCount(0, { timeout: 10_000 });
			const linked = await readRow(
				'run after linking the course',
				getAdminClient().from('events').select('park_course_id').eq('id', eventId).single(),
			);
			expect(linked.park_course_id).toBe(courseId);
		} finally {
			await ctx.close();
		}
	});

	test('the posted run page says which course it runs, links it and lists its course times', async ({ browser }) => {
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			const section = page.getByTestId('event-park-course');
			const link = section.getByTestId('event-park-course-link');
			await expect(link).toHaveText(`Runs ${COURSE_NAME}`, { timeout: 10_000 });
			await expect(link).toHaveAttribute('href', `/parks/us-va/e2e-posted-run-park-${TAG}/posted-loop`);
			await expect(section.getByTestId('event-park-course-park')).toContainText(PARK_NAME);
			// The run gives no distance of its own, so the course's length shows.
			await expect(section.getByTestId('event-park-course-distance')).toBeVisible();
			await expect(section.getByRole('heading', { name: 'Course times from this run' })).toBeVisible();
			// Its first Saturday is still ahead, so nobody has a time yet.
			await expect(section.getByTestId('event-course-times-empty')).toBeVisible({ timeout: 10_000 });
		} finally {
			await ctx.close();
		}
	});
});
