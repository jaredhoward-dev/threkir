import type { Page, WebSocketRoute } from '@playwright/test';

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

/// Answers the page's channel joins in place of the server and lets a test say
/// when a change of the event's attendees arrives.
async function speakForRealtime(page: Page): Promise<{ joined: () => boolean; attendee: (type: string, row: object, old: object) => void }> {
	let say: ((type: string, row: object, old: object) => void) | null = null;
	await page.routeWebSocket(/\/realtime\//, (ws: WebSocketRoute) => {
		ws.onMessage((message) => {
			if (typeof message !== 'string') return;
			const [joinRef, ref, topic, event, payload] = JSON.parse(message);
			const asked: { table: string }[] = payload?.config?.postgres_changes ?? [];
			const bound = asked.map((b, i) => ({ ...b, id: i + 1 }));
			ws.send(JSON.stringify([joinRef, ref, topic, 'phx_reply', { status: 'ok', response: event === 'phx_join' ? { postgres_changes: bound } : {} }]));
			const attendees = bound.find((b) => b.table === 'event_attendees');
			if (event !== 'phx_join' || !attendees) return;
			say = (type, record, old_record) => {
				const columns = Object.keys({ ...record, ...old_record }).map((name) => ({ name, type: 'text' }));
				const data = { schema: 'public', table: 'event_attendees', commit_timestamp: new Date().toISOString(), type, columns, record, old_record, errors: null };
				ws.send(JSON.stringify([joinRef, null, topic, 'postgres_changes', { ids: [attendees.id], data }]));
			};
		});
	});
	return {
		joined: () => say !== null,
		attendee: (type, row, old) => {
			if (!say) throw new Error('the event channel was never joined');
			say(type, row, old);
		}
	};
}

test.describe('/clubs/[slug]/events/[id], the viewer answers', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;
	test.afterEach(async () => {
		if (eventId) await deleteEvent(eventId).catch(() => {});
		eventId = null;
	});

	test('their own answer reads the date once, and a change made elsewhere reads it again', async ({ page, mockRoute }) => {
		const startsAt = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
		const title = `e2e-own-answer ${Date.now()}`;
		eventId = await insertEvent({ club_id: RICHMOND_CLUB_ID, author_id: USER_A.id, title, starts_at: startsAt });
		const realtime = await speakForRealtime(page);
		// Only a whole read of the date asks for the price.
		let wholeReads = 0;
		let held: Promise<void> | null = null;
		await mockRoute(page, '**/rest/v1/event_pricing*', async (route) => {
			wholeReads++;
			await held;
			await route.fallback();
		});
		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
		await expect.poll(realtime.joined, { timeout: 15_000 }).toBe(true);
		await expect(page.locator('.page.realtime-ready')).toBeVisible({ timeout: 20_000 });
		expect(wholeReads).toBe(1);

		const admin = getAdminClient();
		const own = () => admin.from('event_attendees').select('*').eq('event_id', eventId!).eq('user_id', USER_A.id).single();
		const key = { event_id: eventId, user_id: USER_A.id, instance_start: startsAt };
		const going = page.locator('.rsvp-going');
		const maybe = page.locator('.rsvp-tri button').nth(1);
		const quiet = () => page.waitForTimeout(2_000);

		// The change comes while the read after the answer is still out.
		let release = () => {};
		held = new Promise((r) => (release = r));
		await going.click();
		await expect.poll(() => wholeReads).toBe(2);
		const first = (await own()).data!;
		realtime.attendee('INSERT', first, {});
		await quiet();
		held = null;
		release();
		await expect(going).toHaveAttribute('aria-pressed', 'true');
		await quiet();
		expect(wholeReads).toBe(2);

		// Another tab, or the phone.
		await admin.from('event_attendees').update({ status: 'maybe' }).eq('event_id', eventId).eq('user_id', USER_A.id);
		realtime.attendee('UPDATE', (await own()).data!, key);
		await expect(maybe).toHaveAttribute('aria-pressed', 'true');
		expect(wholeReads).toBe(3);

		// An answer taken back, its change after the read.
		await maybe.click();
		await expect(maybe).toHaveAttribute('aria-pressed', 'false');
		await expect.poll(() => wholeReads).toBe(4);
		realtime.attendee('DELETE', {}, key);
		await quiet();
		expect(wholeReads).toBe(4);

		// Changed elsewhere while the read after an answer is out.
		held = new Promise((r) => (release = r));
		await going.click();
		await expect.poll(() => wholeReads).toBe(5);
		realtime.attendee('INSERT', (await own()).data!, {});
		await admin.from('event_attendees').update({ status: 'maybe' }).eq('event_id', eventId).eq('user_id', USER_A.id);
		realtime.attendee('UPDATE', (await own()).data!, key);
		held = null;
		release();
		await expect.poll(() => wholeReads).toBe(6);
		await expect(maybe).toHaveAttribute('aria-pressed', 'true');
		await quiet();
		expect(wholeReads).toBe(6);
	});
});
