import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/// A field past a hundred draws a hundred rows and the viewer's own
/// (decisions § 3521).

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const FIELD = 150;

test.describe('/clubs/[slug]/events/[id], a long result board', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;
	test.afterEach(async () => {
		if (eventId) await deleteEvent(eventId).catch(() => {});
		eventId = null;
	});

	test('keeps the viewer, finds a finisher by name, and keeps the row an organiser edits', async ({ page }) => {
		const startsAt = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e-long-board ${Date.now()}`,
			starts_at: startsAt,
			distance_m: 10000
		});
		const base = {
			event_id: eventId,
			instance_start: startsAt,
			distance_m: 10000,
			finisher_status: 'finished',
			organiser_approved: true
		};
		const { error } = await getAdminClient()
			.from('event_results')
			.insert([
				...Array.from({ length: FIELD }, (_, i) => ({
					...base,
					user_id: null,
					bib: `${i + 1}`,
					finisher_name: `Finisher ${String(i + 1).padStart(3, '0')}`,
					duration_s: 2400 + i,
					rank: i + 1
				})),
				{ ...base, user_id: USER_A.id, bib: null, finisher_name: null, duration_s: 9000, rank: FIELD + 1 }
			]);
		expect(error).toBeNull();

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		const rows = page.locator('li.result');
		await expect(rows).toHaveCount(101, { timeout: 15_000 });
		await expect(page.locator('li.result.me')).toHaveAttribute('aria-posinset', String(FIELD + 1));
		await expect(page.locator('li.result.me')).toHaveAttribute('aria-setsize', String(FIELD + 1));

		const search = page.getByTestId('event-results-search');
		await search.fill('Finisher 140');
		await expect(rows).toHaveCount(1);
		await rows.getByTestId('edit-result').click();
		await expect(page.getByTestId('edit-result-panel')).toBeVisible();
		await search.fill('');
		await expect(rows).toHaveCount(102);
		await page.getByTestId('edit-result-panel').getByRole('button', { name: 'Cancel' }).click();
		await expect(rows.filter({ hasText: 'Finisher 140' }).getByTestId('edit-result')).toBeFocused();

		await page.getByTestId('event-results-more').click();
		await expect(rows).toHaveCount(FIELD + 1);
	});
});
