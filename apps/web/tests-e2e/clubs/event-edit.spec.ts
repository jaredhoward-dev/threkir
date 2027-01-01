import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { readRow, readRows } from '../fixtures/db-read';
import { openEventActions } from '../fixtures/event-actions';

/**
 * /clubs/[slug]/events/[id] — an organiser edits an existing event (issue #335).
 *
 * Before this, EventEditor was create-only: fixing a typo'd title or wrong
 * meeting point meant delete-and-recreate, discarding attendees + results.
 * These cover the two contracts:
 *   1. An organiser edits title + meeting point and the change persists, while
 *      the event's attendee + result rows stay intact (no delete-recreate).
 *   2. Switching an event that already has results to a non-athletic category
 *      warns first (ConfirmDialog); confirming applies the change and the
 *      result row stays stored, hidden until the type is changed back.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs/[slug]/events/[id] — organiser event edit', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;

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

	test('organiser edits title + meeting point; the change persists and attendees/results survive', async ({
		page
	}) => {
		const title = `e2e-event-edit ${Date.now()}`;
		const startsAt = new Date(Date.now() + 5 * 24 * 3600 * 1000).toISOString();
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt
		});

		const admin = getAdminClient();
		const { error: attErr } = await admin.from('event_attendees').insert({
			event_id: eventId,
			user_id: USER_A.id,
			instance_start: startsAt,
			status: 'going'
		});
		if (attErr) throw attErr;
		const { error: resErr } = await admin.from('event_results').insert({
			event_id: eventId,
			instance_start: startsAt,
			user_id: USER_A.id,
			duration_s: 1800,
			distance_m: 5000,
			finisher_status: 'finished'
		});
		if (resErr) throw resErr;

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const modal = page.locator('.modal', { hasText: 'Edit event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		const newTitle = `${title} (edited)`;
		const titleInput = modal.getByPlaceholder('Sunday long run');
		await titleInput.fill(newTitle);
		await modal.getByPlaceholder('e.g. North Gate, Central Park').fill('Tan track, boathouse end');
		await modal.getByRole('button', { name: 'Save changes' }).click();

		// Heading reflects the edit (page reloaded on save).
		await expect(page.getByRole('heading', { level: 1, name: newTitle })).toBeVisible({
			timeout: 10_000
		});
		await expect(page.getByText('Tan track, boathouse end')).toBeVisible({ timeout: 5_000 });

		// The row was UPDATEd, not delete-and-recreated: same id, new fields.
		const row = await readRow(
			'events by id',
			admin
				.from('events')
				.select('title, meet_label')
				.eq('id', eventId)
				.single()
		);
		expect(row.title).toBe(newTitle);
		expect(row.meet_label).toBe('Tan track, boathouse end');

		// Attendee + result rows survive the edit (the whole point of #335).
		const attRows = await readRows(
			'event_attendees by event_id',
			admin
				.from('event_attendees')
				.select('event_id')
				.eq('event_id', eventId)
		);
		expect(attRows.length).toBe(1);
		const resRows = await readRows(
			'event_results by event_id',
			admin
				.from('event_results')
				.select('event_id')
				.eq('event_id', eventId)
		);
		expect(resRows.length).toBe(1);
	});

	test('the start date stops at 1 January 2000, and that midnight is saved', async ({ page }) => {
		const title = `e2e-event-edit-floor ${Date.now()}`;
		const startsAt = new Date(Date.now() + 5 * 24 * 3600 * 1000).toISOString();
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt
		});
		const id = eventId;
		const storedStart = async () => {
			const row = await readRow(
				'the event start',
				getAdminClient().from('events').select('starts_at').eq('id', id).single()
			);
			return Date.parse(row.starts_at as string);
		};

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});
		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const modal = page.locator('.modal', { hasText: 'Edit event' });
		const date = modal.locator('input[type="date"][aria-describedby="event-when-hint"]');
		const time = modal.locator('input[type="time"][aria-describedby="event-when-hint"]');
		const tooEarly = () => date.evaluate((el: HTMLInputElement) => el.validity.rangeUnderflow);

		await date.fill('1999-12-31');
		await time.fill('00:00');
		await modal.getByRole('button', { name: 'Save changes' }).click();
		// The browser refuses the form and puts focus on the field it refused.
		await expect(date).toBeFocused();
		expect(await tooEarly()).toBe(true);
		await expect(modal).toBeVisible();
		expect(await storedStart()).toBe(Date.parse(startsAt));

		await date.fill('2000-01-01');
		expect(await tooEarly()).toBe(false);
		await modal.getByRole('button', { name: 'Save changes' }).click();
		await expect(modal).toHaveCount(0, { timeout: 10_000 });
		expect(await storedStart()).toBe(Date.parse('2000-01-01T00:00:00Z'));
	});

	test('switching an event with results to a non-athletic category warns first, then applies on confirm', async ({
		page
	}) => {
		const title = `e2e-event-edit-warn ${Date.now()}`;
		const startsAt = new Date(Date.now() + 6 * 24 * 3600 * 1000).toISOString();
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt
		});

		const admin = getAdminClient();
		const { error: resErr } = await admin.from('event_results').insert({
			event_id: eventId,
			instance_start: startsAt,
			user_id: USER_A.id,
			duration_s: 1500,
			distance_m: 5000,
			finisher_status: 'finished'
		});
		if (resErr) throw resErr;

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const modal = page.locator('.modal', { hasText: 'Edit event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		// Switch run -> class, then save: the category-change guard fires.
		await modal.getByRole('radio', { name: 'Class' }).click();
		await modal.getByRole('button', { name: 'Save changes' }).click();

		// The ConfirmDialog renders nested inside the edit modal's subtree, so
		// scope by the dialog's accessible name rather than a substring match.
		const warn = page.getByRole('dialog', { name: 'Change event type?' });
		await expect(warn).toBeVisible({ timeout: 5_000 });
		await expect(warn).toContainText('They show again if you change the type back.');
		await warn.getByRole('button', { name: 'Change type' }).click();

		// Confirming hides the warning synchronously and only then kicks off the
		// save, so the editor closing — which `onsaved` does after the update
		// resolves — is the signal the write has actually landed. Reading the
		// row off the warning's disappearance races the request.
		await expect(warn).toBeHidden({ timeout: 5_000 });
		await expect(modal).toBeHidden({ timeout: 10_000 });
		const row = await readRow(
			'events by id',
			admin
				.from('events')
				.select('category')
				.eq('id', eventId)
				.single()
		);
		expect(row.category).toBe('class');

		// The warning promises the result is hidden, not deleted.
		const resRows = await readRows(
			'event_results by event_id',
			admin
				.from('event_results')
				.select('event_id')
				.eq('event_id', eventId)
		);
		expect(resRows.length).toBe(1);
		const results = page.locator('#event-results-title');
		await expect(results).toHaveCount(0);

		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		await expect(modal).toBeVisible({ timeout: 5_000 });
		await modal.getByRole('radio', { name: 'Group run' }).click();
		await modal.getByRole('button', { name: 'Save changes' }).click();
		await expect(modal).toBeHidden({ timeout: 10_000 });
		await expect(results).toHaveText('Results (1)', { timeout: 10_000 });
	});

	test('an organiser in another zone edits a New York series on the New York clock', async ({
		page
	}) => {
		// The browser context runs in UTC (playwright.config.ts); the series is
		// Wednesdays 21:30 in New York, which is 02:30 Thursday on that clock.
		const title = `e2e-event-edit-zone ${Date.now()}`;
		const startsAt = '2027-01-14T02:30:00.000Z';
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt,
			timezone: 'America/New_York',
			recurrence_freq: 'weekly',
			recurrence_byday: ['WE']
		});

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		await openEventActions(page);
		await page.getByTestId('edit-event').click();
		const modal = page.locator('.modal', { hasText: 'Edit event' });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		const dateInput = modal.locator('input[type="date"]');
		const timeInput = modal.locator('input[type="time"]');
		await expect(dateInput).toHaveValue('2027-01-13');
		await expect(timeInput).toHaveValue('21:30');
		await expect(modal.getByTestId('event-when-hint')).toContainText('America/New_York');

		// Moving the start an hour earlier is an hour earlier in New York, not
		// 20:30 on the editor's clock, and the stored zone is left alone.
		await timeInput.fill('20:30');
		await modal.getByRole('button', { name: 'Save changes' }).click();
		await expect(modal).toBeHidden({ timeout: 10_000 });

		const admin = getAdminClient();
		const row = await readRow(
			'events by id',
			admin.from('events').select('starts_at, timezone, recurrence_byday').eq('id', eventId).single()
		);
		expect(new Date(row.starts_at as string).toISOString()).toBe('2027-01-14T01:30:00.000Z');
		expect(row.timezone).toBe('America/New_York');
		expect(row.recurrence_byday).toEqual(['WE']);
	});
});
