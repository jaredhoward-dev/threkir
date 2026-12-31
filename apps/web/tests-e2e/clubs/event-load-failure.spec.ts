import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { closeEventActions, openEventActions } from '../fixtures/event-actions';

const SYDNEY_RUN_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

/**
 * /clubs/[slug]/events/[id] — a failed session-plan read must not take the
 * event page down.
 *
 * `fetchSessionPlan` rethrows, and `loadSessionPlan()` was awaited from a
 * `load()` with no try/catch that cleared `loading` only on the success path.
 * So on an event with an attached session plan, one failed read left the
 * race-day page on its aria-busy skeletons indefinitely — no RSVP, no roster,
 * no results, nothing said, nothing to retry.
 *
 * The attached plan is auxiliary to the event, so the read now degrades to
 * "no plan" and the rest of the page renders (the L0–L4 layering contract).
 */
test.describe('/clubs/[slug]/events/[id] — session-plan read failure', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;
	let planId: string | null = null;

	test.afterEach(async () => {
		const admin = getAdminClient();
		if (eventId) {
			try {
				await deleteEvent(eventId);
			} catch (_) {
				/* best-effort cleanup */
			}
			eventId = null;
		}
		if (planId) {
			try {
				await admin.from('session_plans').delete().eq('id', planId);
			} catch (_) {
				/* best-effort cleanup */
			}
			planId = null;
		}
	});

	test('the event still renders when its attached session plan fails to load', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const title = `e2e-event-plan-failure ${Date.now()}`;

		const { data: plan, error: planErr } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, title: `e2e-plan ${Date.now()}` })
			.select('id')
			.single();
		if (planErr || !plan) throw planErr ?? new Error('session plan insert failed');
		planId = plan.id as string;

		eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title,
			category: 'class',
		});
		const { error: attachErr } = await admin
			.from('events')
			.update({ session_plan_id: planId })
			.eq('id', eventId);
		if (attachErr) throw attachErr;

		await page.route('**/rest/v1/session_plans*', (route) =>
			route.fulfill({ status: 500, body: 'boom' })
		);

		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);

		// The page resolves onto the real event rather than skeletoning forever.
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 15_000,
		});
		await expect(page.locator('[aria-busy="true"]')).toHaveCount(0);
	});
});

/**
 * An event deleted or hidden while its page is open (decisions § 3480). The
 * page keeps what it shows and what was typed, and holds its writes. Only a
 * read that worked and found no row says so.
 */
test.describe('/clubs/[slug]/events/[id] — the event goes while its page is open', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let eventId: string | null = null;
	test.afterEach(async () => {
		if (eventId) await deleteEvent(eventId).catch(() => {});
		eventId = null;
	});

	test('the page stays with its writes off, and a check that fails says nothing', async ({
		page,
		mockRoute,
	}) => {
		const title = `e2e-event-gone ${Date.now()}`;
		eventId = await insertEvent({ club_id: SYDNEY_RUN_CLUB_ID, author_id: USER_A.id, title });
		let answer: 'real' | 'fails' | 'none' = 'real';
		let checks = 0;
		await mockRoute(
			page,
			(url) => url.pathname.endsWith('/rest/v1/events') && url.searchParams.get('id') === `eq.${eventId}`,
			async (route) => {
				if (answer === 'real') return route.continue();
				checks++;
				if (answer === 'fails') return route.fulfill({ status: 400, contentType: 'application/json', body: '{"message":"boom"}' });
				await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
			},
		);
		await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
		const heading = page.getByRole('heading', { level: 1, name: title });
		await expect(heading).toBeVisible({ timeout: 15_000 });
		await expect(page.locator('.page.realtime-ready')).toBeVisible({ timeout: 15_000 });
		const draft = page.locator('.post-form textarea');
		await draft.fill('meet at the gate');
		const comeBack = () => page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));

		answer = 'fails';
		await comeBack();
		await expect.poll(() => checks).toBeGreaterThan(0);
		await expect(page.getByTestId('event-gone')).toHaveCount(0);

		answer = 'none';
		await comeBack();
		await expect(page.getByTestId('event-gone')).toBeVisible();
		await expect(heading).toBeVisible();
		await expect(draft).toHaveValue('meet at the gate');
		await expect(page.locator('.rsvp-going')).toHaveAttribute('aria-disabled', 'true');
		let writes = 0;
		page.on('request', (r) => {
			if (r.method() !== 'GET' && r.url().includes('/rest/v1/event_attendees')) writes++;
		});
		await page.locator('.rsvp-going').click({ force: true });
		await openEventActions(page);
		await expect(page.getByTestId('edit-event')).toHaveAttribute('aria-disabled', 'true');
		await page.getByTestId('edit-event').click({ force: true });
		await expect(page.getByRole('dialog')).toHaveCount(0);
		expect(writes).toBe(0);
		await closeEventActions(page);

		answer = 'real';
		await page.getByTestId('event-gone-retry').click();
		await expect(page.getByTestId('event-gone')).toHaveCount(0);
		await expect(draft).toHaveValue('meet at the gate');
		await expect(page.locator('.rsvp-going')).toHaveAttribute('aria-disabled', 'false');
	});
});
