import { expect, test } from '../fixtures/test';

import {
	deleteEvent,
	insertEvent,
	insertCheckpoint,
	insertCrossing
} from '../fixtures/simulate';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Race-director checkpoint operations (race_director_ops.md):
 *  - P1 web side: organiser checkpoint management on the event page.
 *  - P2: the organiser live-results + cutoff board.
 *  - P4: the public account-optional results page.
 *
 * USER_A owns Richmond Run Club (slug richmond-run-club), so they are an event
 * organiser and can manage checkpoints + read the organiser board. Crossings
 * are seeded via the service-role admin client (the table is RPC-write-only for
 * clients, but the board read is what we're exercising).
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('race-director checkpoint board + public results', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('organiser creates a checkpoint on the event page', async ({ page }) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e checkpoint mgmt ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 30000
		});
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			const manager = page.getByTestId('checkpoint-manager');
			await expect(manager).toBeVisible();
			await expect(page.getByText('No checkpoints yet.')).toBeVisible();

			await page.getByTestId('checkpoint-add').click();
			await page.getByTestId('checkpoint-name').fill('Aid Station 1');
			await page.getByTestId('checkpoint-save').click();

			await expect(manager.getByText('Aid Station 1')).toBeVisible();
			await expect(page.getByTestId('checkpoint-row')).toHaveCount(1);
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('checkpoints that could not be read are said, and none can be added until they are', async ({ page, mockRoute }) => {
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e checkpoint unread ${Date.now()}`,
			starts_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
			distance_m: 30000
		});
		try {
			await insertCheckpoint({ event_id: eventId, created_by: USER_A.id, name: 'Alpha', ordinal: 1 });
			let down = true;
			await mockRoute(page, '**/rest/v1/event_checkpoints*', (route) =>
				down ? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' }) : route.fallback()
			);
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			const error = page.getByTestId('checkpoint-load-error');
			await expect(error).toContainText("Couldn't load the checkpoints.");
			await expect(page.getByText('No checkpoints yet.')).toHaveCount(0);
			await expect(page.getByTestId('checkpoint-add')).toHaveAttribute('aria-disabled', 'true');

			down = false;
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(page.getByTestId('checkpoint-row')).toHaveCount(1);
			await expect(page.getByTestId('checkpoint-add')).toHaveAttribute('aria-disabled', 'false');
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('a moved checkpoint keeps focus on its button, and on the other one at the end', async ({ page }) => {
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e checkpoint move ${Date.now()}`,
			starts_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
			distance_m: 30000
		});
		try {
			for (const [i, name] of ['Alpha', 'Bravo', 'Charlie'].entries()) {
				await insertCheckpoint({ event_id: eventId, created_by: USER_A.id, name, ordinal: i + 1 });
			}
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			const rows = page.getByTestId('checkpoint-row');
			await expect(rows.locator('strong')).toHaveText(['Alpha', 'Bravo', 'Charlie']);

			await rows.nth(0).getByRole('button', { name: 'Move down' }).press('Enter');
			await expect(rows.locator('strong')).toHaveText(['Bravo', 'Alpha', 'Charlie']);
			await expect(rows.nth(1).getByRole('button', { name: 'Move down' })).toBeFocused();

			await page.keyboard.press('Enter');
			await expect(rows.locator('strong')).toHaveText(['Bravo', 'Charlie', 'Alpha']);
			await expect(rows.nth(2).getByRole('button', { name: 'Move up' })).toBeFocused();
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('board projects per-runner progress + cutoff verdicts', async ({ page }) => {
		const startsAt = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString(); // 2h ago
		const startMs = new Date(startsAt).getTime();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e checkpoint board ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 30000
		});
		try {
			const cp1 = await insertCheckpoint({
				event_id: eventId,
				created_by: USER_A.id,
				name: 'Aid 1',
				ordinal: 1,
				position_m: 10000,
				cutoff_elapsed_s: 3600
			});
			const cp2 = await insertCheckpoint({
				event_id: eventId,
				created_by: USER_A.id,
				name: 'Finish',
				ordinal: 2,
				position_m: 30000,
				cutoff_elapsed_s: 10800
			});
			// Bib runner reached Aid 1 at +30min (safe vs the 1h cutoff).
			await insertCrossing({
				event_id: eventId,
				checkpoint_id: cp1,
				instance_start: startsAt,
				bib: '101',
				runner_name: 'Ada Aidstation',
				in_time: new Date(startMs + 30 * 60 * 1000).toISOString()
			});
			// Account runner blew Aid 1 (+90min vs 1h cutoff) → DNF.
			await insertCrossing({
				event_id: eventId,
				checkpoint_id: cp2,
				instance_start: startsAt,
				bib: '101',
				runner_name: 'Ada Aidstation',
				in_time: new Date(startMs + 100 * 60 * 1000).toISOString()
			});

			await page.goto(
				`/clubs/richmond-run-club/events/${eventId}/board?instance=${encodeURIComponent(startsAt)}`
			);
			const table = page.getByTestId('board-table');
			await expect(table).toBeVisible();
			await expect(page.getByTestId('board-row')).toHaveCount(1);
			await expect(table.getByText('Ada Aidstation')).toBeVisible();
			// Reached both checkpoints inside cutoff → finished.
			await expect(table.getByText('Finished')).toBeVisible();
			// At least one safe verdict chip shows.
			await expect(table.getByText('Safe').first()).toBeVisible();

			// Mark DNF.
			await page.getByTestId('mark-dnf').click();
			await page.getByRole('button', { name: 'Mark DNF' }).last().click();
			await expect(table.getByText('DNF')).toBeVisible();
			// The button that asked is gone from the row; the row itself holds focus.
			await expect(page.getByTestId('mark-dnf')).toHaveCount(0);
			await expect(page.getByTestId('board-row')).toBeFocused();
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('Refresh keeps the board and its focus, and a failed one says so above what was shown', async ({
		page,
		mockRoute
	}) => {
		const startsAt = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e board refresh ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 30000
		});
		try {
			const cp1 = await insertCheckpoint({
				event_id: eventId,
				created_by: USER_A.id,
				name: 'Aid 1',
				ordinal: 1,
				position_m: 10000
			});
			await insertCrossing({
				event_id: eventId,
				checkpoint_id: cp1,
				instance_start: startsAt,
				bib: '303',
				runner_name: 'Refresh Runner',
				in_time: new Date(new Date(startsAt).getTime() + 40 * 60 * 1000).toISOString()
			});
			await page.goto(
				`/clubs/richmond-run-club/events/${eventId}/board?instance=${encodeURIComponent(startsAt)}`
			);
			const row = page.getByTestId('board-row').filter({ hasText: 'Refresh Runner' });
			await expect(row).toBeVisible();

			let fail = true;
			let release = () => {};
			const held = new Promise<void>((resolve) => (release = resolve));
			await mockRoute(page, '**/rest/v1/event_checkpoints*', async (route) => {
				if (!fail) return route.continue();
				await held;
				await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
			});
			const refresh = page.getByTestId('board-refresh');
			await refresh.press('Enter');
			await expect(refresh).toHaveAttribute('aria-busy', 'true');
			await expect(row).toBeVisible();
			await expect(refresh).toBeFocused();
			release();
			const failed = page.getByTestId('board-load-failed');
			await expect(failed).toContainText("Couldn't refresh the board.");
			await expect(row).toBeVisible();
			await expect(refresh).toBeFocused();

			fail = false;
			await page.keyboard.press('Enter');
			await expect(failed).toHaveCount(0);
			await expect(row).toBeVisible();
			await expect(refresh).toBeFocused();

			// The race's start time sets every elapsed time, so a read that
			// fails is not the same as a race with no session.
			const before = await row.innerText();
			await mockRoute(page, '**/rest/v1/race_sessions_redacted*', (route) =>
				route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
			);
			await page.keyboard.press('Enter');
			await expect(failed).toBeVisible();
			expect(await row.innerText()).toBe(before);
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('public results page lists finishers + splits', async ({ page }) => {
		const startsAt = new Date(Date.now() - 3 * 60 * 60 * 1000).toISOString();
		const startMs = new Date(startsAt).getTime();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e public results ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 30000
		});
		try {
			const cp1 = await insertCheckpoint({
				event_id: eventId,
				created_by: USER_A.id,
				name: 'Aid 1',
				ordinal: 1,
				position_m: 10000
			});
			await insertCrossing({
				event_id: eventId,
				checkpoint_id: cp1,
				instance_start: startsAt,
				bib: '202',
				runner_name: 'Pub Lic',
				in_time: new Date(startMs + 40 * 60 * 1000).toISOString()
			});

			await page.goto(
				`/share/event/${eventId}/results?instance=${encodeURIComponent(startsAt)}`
			);
			const results = page.getByTestId('public-results');
			await expect(results).toBeVisible();
			await expect(page.getByTestId('public-results-row')).toHaveCount(1);
			await expect(results.getByText('Pub Lic')).toBeVisible();
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('a long public results page draws a hundred, finds anyone, and keeps your own row', async ({ page }) => {
		const startsAt = new Date(Date.now() - 3 * 60 * 60 * 1000).toISOString();
		const startMs = new Date(startsAt).getTime();
		const eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e long results ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 30000
		});
		try {
			const cp1 = await insertCheckpoint({
				event_id: eventId,
				created_by: USER_A.id,
				name: 'Aid 1',
				ordinal: 1,
				position_m: 10000
			});
			const { error } = await getAdminClient().from('checkpoint_crossings').insert(
				Array.from({ length: 130 }, (_, i) => ({
					event_id: eventId,
					checkpoint_id: cp1,
					instance_start: startsAt,
					user_id: i === 119 ? USER_A.id : null,
					bib: String(1001 + i),
					runner_name: `Field Runner ${1001 + i}`,
					in_time: new Date(startMs + (40 * 60 + i) * 1000).toISOString()
				}))
			);
			expect(error).toBeNull();

			await page.goto(`/share/event/${eventId}/results?instance=${encodeURIComponent(startsAt)}`);
			const rows = page.getByTestId('public-results-row');
			await expect(rows).toHaveCount(101);
			await expect(rows.last()).toContainText('120');
			await expect(rows.last()).toContainText('#1120');

			await page.getByTestId('public-results-search').fill('1130');
			await expect(rows).toHaveCount(1);
			await expect(rows.first()).toHaveAttribute('aria-rowindex', '131');
			await page.getByTestId('public-results-search-clear').click();

			await page.getByTestId('public-results-more').press('Enter');
			await expect(rows).toHaveCount(130);
			await expect(rows.nth(100)).toBeFocused();
		} finally {
			await deleteEvent(eventId);
		}
	});
});
