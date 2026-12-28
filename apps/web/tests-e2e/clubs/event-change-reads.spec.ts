import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/// An open event page reads what realtime said has changed, not the whole page
/// (decisions § 3505).

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs/[slug]/events/[id], somebody else answers', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;
	test.afterEach(async () => {
		if (eventId) await deleteEvent(eventId).catch(() => {});
		eventId = null;
	});

	test('the list shows them without the rest of the page being read again', async ({ page }) => {
		const startsAt = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
		const title = `e2e-change-reads ${Date.now()}`;
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt
		});
		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
		await expect(page.locator('.page.realtime-ready')).toBeVisible({ timeout: 20_000 });
		await expect(page.locator('.attendees .attendee')).toHaveCount(0);

		const asked: string[] = [];
		page.on('request', (r) => {
			const path = new URL(r.url()).pathname;
			if (path.includes('/rest/v1/')) asked.push(path.split('/rest/v1/')[1]);
		});
		const { error } = await getAdminClient()
			.from('event_attendees')
			.insert({ event_id: eventId, user_id: USER_B.id, instance_start: startsAt, status: 'going' });
		expect(error).toBeNull();

		await expect(page.locator('.attendees .attendee')).toHaveCount(1, { timeout: 15_000 });
		expect(asked).toContain('event_attendees');
		for (const table of ['club_posts', 'event_results_redacted', 'event_pricing', 'run_photos']) {
			expect(asked).not.toContain(table);
		}
	});
});
