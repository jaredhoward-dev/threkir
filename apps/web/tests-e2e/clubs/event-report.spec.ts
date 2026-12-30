import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';
import { openEventActions } from '../fixtures/event-actions';

/**
 * /clubs/[slug]/events/[id] — an event is a report target of its own
 * (`reports.target_kind = 'event'`, migration 20280204100000).
 *
 * Richmond Run Club (seed slug `richmond-run-club`) is owned by USER_A, who
 * hosts the event here. USER_B, signed in and not the host, gets the Report
 * action, and submitting it files a pending report against the event. The
 * host gets no Report action on their own event.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs/[slug]/events/[id] — report an event', () => {
	let eventId: string | null = null;

	test.afterEach(async () => {
		if (!eventId) return;
		const admin = getAdminClient();
		try {
			await admin.from('reports').delete().eq('target_kind', 'event').eq('target_id', eventId);
			await deleteEvent(eventId);
		} catch (_) {
			/* best-effort cleanup */
		}
		eventId = null;
	});

	test('a signed-in viewer who is not the host reports the event; the host cannot', async ({
		browser,
	}) => {
		const title = `e2e-event-report ${Date.now()}`;
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
		});

		const ctxHost = await browser.newContext({ storageState: USER_A.storageStatePath });
		const ctxViewer = await browser.newContext({ storageState: USER_B.storageStatePath });
		const host = await ctxHost.newPage();
		const viewer = await ctxViewer.newPage();

		try {
			await host.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(host.getByRole('heading', { level: 1, name: title })).toBeVisible({
				timeout: 15_000,
			});
			await openEventActions(host);
			await expect(host.getByTestId('edit-event')).toBeVisible();
			await expect(host.getByTestId('report-event')).toHaveCount(0);

			await viewer.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(viewer.getByRole('heading', { level: 1, name: title })).toBeVisible({
				timeout: 15_000,
			});
			await openEventActions(viewer);
			await viewer.getByTestId('report-event').click();

			const dialog = viewer.locator('.modal', { hasText: /Report this event/ });
			await expect(dialog).toBeVisible({ timeout: 5_000 });
			await expect(dialog).toContainText(title);
			await dialog.getByRole('radio', { name: /Inappropriate content/ }).check();
			await dialog.getByRole('button', { name: 'Submit report' }).click();
			await expect(viewer.getByText('Report submitted. Thanks for flagging.')).toBeVisible({
				timeout: 10_000,
			});

			const { data: rows, error } = await getAdminClient()
				.from('reports')
				.select('reporter_id, reason, status, snapshot_body')
				.eq('target_kind', 'event')
				.eq('target_id', eventId);
			if (error) throw error;
			expect(rows).toEqual([
				{ reporter_id: USER_B.id, reason: 'inappropriate', status: 'pending', snapshot_body: null },
			]);
		} finally {
			await ctxHost.close();
			await ctxViewer.close();
		}
	});
});
