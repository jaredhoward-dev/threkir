import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import {
	deleteEvent,
	deleteRaceListing,
	deleteRun,
	insertEvent,
	insertKudos,
	insertRaceListing,
	insertRun
} from '../fixtures/simulate';
import { USER_A, USER_B, USER_C_PRO } from '../fixtures/users';

/**
 * A failed read says so and offers Retry; it is never drawn as "there is
 * nothing" (decisions § 3416). Each case also lets the read through on Retry,
 * so the ordinary state is seen to come back.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

type MockRoute = (
	target: Page,
	url: string,
	handler: (route: import('@playwright/test').Route) => unknown
) => Promise<unknown>;

// Every matching read fails until released: the dev server can mount the page
// twice while it hydrates (decisions § 2722).
async function failUntilReleased(
	mockRoute: MockRoute,
	page: Page,
	path: string,
	marker = '',
	method = 'GET'
): Promise<() => void> {
	let fail = true;
	await mockRoute(page, `**/rest/v1/${path}*`, async (route) => {
		const req = route.request();
		if (!fail || req.method() !== method || !req.url().includes(marker)) {
			await route.fallback();
			return;
		}
		await route.fulfill({
			status: 500,
			contentType: 'application/json',
			body: JSON.stringify({ message: `simulated ${path} failure` })
		});
	});
	return () => {
		fail = false;
	};
}

test.describe('failed reads are told, not drawn as empty', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const created: string[] = [];
	test.afterEach(async () => {
		for (const id of created.splice(0)) await deleteEvent(id).catch(() => {});
	});

	const WEEK_MS = 7 * 24 * 3600 * 1000;

	async function addEvent(category: 'class' | 'run' = 'class', startsInMs = WEEK_MS): Promise<{ id: string; title: string }> {
		const title = `e2e-failed-read ${Date.now()}-${created.length}`;
		const id = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			category,
			starts_at: new Date(Date.now() + startsInMs).toISOString()
		});
		created.push(id);
		return { id, title };
	}

	async function openEvent(page: Page, category?: 'run', startsInMs?: number): Promise<{ id: string; title: string }> {
		const event = await addEvent(category, startsInMs);
		await page.goto(`/clubs/richmond-run-club/events/${event.id}`);
		await expect(page.getByRole('heading', { level: 1, name: event.title })).toBeVisible({ timeout: 15_000 });
		return event;
	}

	test('an event that could not be read is not "not found"', async ({ page, mockRoute }) => {
		const { id, title } = await addEvent();
		const release = await failUntilReleased(mockRoute, page, 'events', `&id=eq.${id}`);
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		await expect(page.getByTestId('club-event-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText('Event not found')).toHaveCount(0);

		release();
		await page.getByTestId('club-event-load-retry').click();
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 10_000 });
	});

	test('a paid event sells nothing while the RSVP could not be read', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/event_pricing*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{
						id: 'e2e-price',
						event_id: 'e2e-event',
						instance_start: null,
						price_cents: 1500,
						currency: 'usd',
						refund_policy: 'full_until_start',
						sales_close_offset_minutes: 0
					}
				])
			})
		);
		const release = await failUntilReleased(mockRoute, page, 'event_attendees', 'select=status');
		await openEvent(page);
		await expect(page.getByTestId('register-unknown')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('register-cta')).toHaveCount(0);

		release();
		await page.getByTestId('register-unknown-retry').click();
		await expect(page.getByTestId('register-cta')).toBeVisible({ timeout: 10_000 });
	});

	test('a free event keeps its RSVP when the RSVP could not be read', async ({ page, mockRoute }) => {
		await failUntilReleased(mockRoute, page, 'event_attendees', 'select=status');
		await openEvent(page);
		await expect(page.getByTestId('club-event-instance-error')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('group', { name: /RSVP/i })).toBeVisible();
	});

	test('a link from one event to another shows the other event', async ({ page }) => {
		const other = await addEvent();
		const first = await openEvent(page);
		// The bell links between events without a page load; Kit follows any anchor.
		await page.evaluate((href) => {
			const a = document.createElement('a');
			a.href = href;
			a.textContent = 'e2e next event';
			document.querySelector('#main-content')?.prepend(a);
		}, `/clubs/richmond-run-club/events/${other.id}`);
		await page.getByRole('link', { name: 'e2e next event' }).click();
		await expect(page).toHaveURL(new RegExp(other.id));
		await expect(page.getByRole('heading', { level: 1, name: other.title })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('heading', { level: 1, name: first.title })).toHaveCount(0);
	});

	test('an event whose price could not be read offers no free RSVP', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'event_pricing');
		await openEvent(page);
		await expect(page.getByTestId('club-event-instance-error')).toBeVisible();
		await expect(page.getByRole('group', { name: /RSVP/i })).toHaveCount(0);

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByRole('group', { name: /RSVP/i })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('club-event-instance-error')).toHaveCount(0);
	});

	test('event results that could not be read leave RSVP working', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'event_results_redacted');
		// A class keeps no results, so it draws no results section.
		await openEvent(page, 'run');
		await expect(page.getByText("Couldn't load the results.")).toBeVisible();
		await expect(page.getByRole('group', { name: /RSVP/i })).toBeVisible();

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByText(/^No results yet/)).toBeVisible({ timeout: 10_000 });
	});

	test('public results that could not be read are not "no such event"', async ({ page, mockRoute }) => {
		const { id } = await addEvent();
		const release = await failUntilReleased(mockRoute, page, 'events', `&id=eq.${id}`);
		await page.goto(`/share/event/${id}/results`);
		const error = page.getByTestId('public-results-error');
		await expect(error).toBeVisible({ timeout: 15_000 });

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	// The markers pick the tab's own list: the club's header also reads
	// `club_members`, and failing that fails the whole page.
	for (const { tab, path, marker } of [
		{ tab: /^Feed/, path: 'club_posts', marker: 'parent_post_id=is.null' },
		{ tab: /^Events/, path: 'events', marker: 'club_id=eq.' },
		{ tab: /^Members/, path: 'club_members', marker: 'order=joined_at' }
	]) {
		test(`club ${path} shows the failure with Retry`, async ({ page, mockRoute }) => {
			const release = await failUntilReleased(mockRoute, page, path, marker);
			await page.goto('/clubs/richmond-run-club');
			await page.getByRole('tab', { name: tab }).click();
			const error = page.getByTestId('club-section-error');
			await expect(error).toBeVisible({ timeout: 10_000 });

			release();
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(error).toHaveCount(0, { timeout: 10_000 });
		});
	}

	test('a club event shows no count and says so when the going counts could not be read', async ({ page, mockRoute }) => {
		const { title } = await addEvent('run');
		let fail = true;
		// The count is a POST, which failUntilReleased lets through.
		await mockRoute(page, '**/rest/v1/rpc/event_next_instance_going_counts*', (route) =>
			fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' }) : route.fallback()
		);
		await page.goto('/clubs/richmond-run-club');
		await page.getByRole('tab', { name: /^Events/ }).click();
		const row = page.locator('.event-row', { hasText: title });
		await expect(row).toBeVisible({ timeout: 10_000 });
		const unread = page.getByTestId('club-going-unread');
		await expect(unread).toBeVisible();
		await expect(row.getByText(/\d going/)).toHaveCount(0);

		fail = false;
		await unread.getByRole('button', { name: 'Retry' }).click();
		await expect(row.getByText('0 going')).toBeVisible({ timeout: 10_000 });
		await expect(unread).toHaveCount(0);
	});

	test('a club says so when it could not check whether a date was called off, on the feed and on Events', async ({ page, mockRoute }) => {
		const { title } = await addEvent('run');
		let fail = true;
		await mockRoute(page, '**/rest/v1/event_exceptions*', (route) =>
			fail && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback()
		);
		await page.goto('/clubs/richmond-run-club');
		const unread = page.getByTestId('club-cancellations-unread');
		await expect(unread).toBeVisible({ timeout: 10_000 });
		await expect(unread).toContainText("Couldn't check whether any date was called off.");

		await page.getByRole('tab', { name: /^Events/ }).click();
		// The run is still listed: hiding a live one is worse.
		await expect(page.locator('.event-row', { hasText: title })).toBeVisible({ timeout: 10_000 });
		await expect(unread).toBeVisible();

		fail = false;
		await unread.getByRole('button', { name: 'Retry' }).click();
		await expect(unread).toHaveCount(0, { timeout: 10_000 });
		await expect(page.locator('.event-row', { hasText: title })).toBeVisible();
	});

	test('the event page prints no going count it could not read, and Retry reads it', async ({ page, mockRoute }) => {
		const { id, title } = await addEvent('run');
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/event_next_instance_going_counts*', (route) =>
			fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' }) : route.fallback()
		);
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
		const unread = page.getByTestId('club-event-going-unread');
		await expect(unread).toBeVisible();
		await expect(unread).toContainText('Couldn’t check who’s going.');
		const count = page.getByTestId('club-event-going-count');
		await expect(count).toHaveText('—');

		fail = false;
		await unread.getByRole('button', { name: 'Retry' }).click();
		await expect(unread).toHaveCount(0, { timeout: 10_000 });
		await expect(count).toHaveText('0');
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible();
	});

	test('the event page says so when it could not check whether its date was called off', async ({ page, mockRoute }) => {
		const { id, title } = await addEvent('run');
		let fail = true;
		await mockRoute(page, '**/rest/v1/event_exceptions*', (route) =>
			fail && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback()
		);
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
		const unread = page.getByTestId('club-event-cancellations-unread');
		await expect(unread).toBeVisible();
		await expect(unread).toContainText("Couldn't check whether any date was called off.");

		fail = false;
		await unread.getByRole('button', { name: 'Retry' }).click();
		await expect(unread).toHaveCount(0, { timeout: 10_000 });
	});

	test('an unread invite link offers no new one', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'rpc/get_club_invite_token');
		await page.goto('/clubs/richmond-run-club');
		const card = page.getByTestId('club-invite-card');
		await expect(card.getByTestId('club-invite-error')).toBeVisible({ timeout: 15_000 });
		await expect(card.getByRole('button', { name: 'Generate invite link' })).toHaveCount(0);

		release();
		await card.getByRole('button', { name: 'Retry' }).click();
		await expect(card.getByTestId('club-invite-error')).toHaveCount(0, { timeout: 10_000 });
	});

	test('payouts does not offer setup when the account could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'instructor_payout_accounts');
		await page.goto('/settings/payouts');
		const error = page.getByTestId('payout-account-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('button', { name: 'Set up payments' })).toHaveCount(0);

		release();
		await error.getByRole('button').click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('integrations offers no Connect when the accounts could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'integrations');
		await page.goto('/settings/integrations');
		const error = page.getByTestId('integrations-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('integration-strava')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('a failed people search is not "no match"', async ({ page, mockRoute }) => {
		await page.goto('/social?tab=people');
		const search = page.getByPlaceholder('Search runners by name');
		await expect(search).toBeVisible({ timeout: 10_000 });
		const release = await failUntilReleased(mockRoute, page, 'rpc/search_user_profiles');
		await search.fill('Alex');
		const error = page.getByTestId('people-search-error');
		await expect(error).toBeVisible({ timeout: 10_000 });

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.locator('.person-row', { hasText: 'Alex Chen' })).toBeVisible({ timeout: 10_000 });
	});

	test('a people search shows no one while the block list could not be read', async ({ page, mockRoute }) => {
		await page.goto('/social?tab=people');
		const search = page.getByPlaceholder('Search runners by name');
		await expect(search).toBeVisible({ timeout: 10_000 });
		const release = await failUntilReleased(mockRoute, page, 'rpc/blocked_with_me', '', 'POST');
		await search.fill('Alex');
		const error = page.getByTestId('people-search-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await expect(page.locator('.person-row')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.locator('.person-row', { hasText: 'Alex Chen' })).toBeVisible({ timeout: 10_000 });
	});

	test('nutrition asks for no body metrics when the weight could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'body_metrics');
		await page.goto('/nutrition');
		const error = page.getByTestId('body-load-failed');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('macro-rings')).toBeVisible();
		await expect(page.getByTestId('no-targets')).toHaveCount(0);
		await expect(page.getByTestId('water-budget')).toHaveCount(0);

		release();
		await page.getByTestId('body-retry').click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByTestId('water-budget')).toBeVisible();
	});

	test('the body page shows no empty form when the weight could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'body_metrics');
		await page.goto('/settings/body');
		await expect(page.getByTestId('prefs-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('weight')).toHaveCount(0);

		release();
		await page.getByTestId('prefs-load-retry').click();
		await expect(page.getByTestId('weight')).not.toHaveValue('', { timeout: 10_000 });
	});

	test('gear that could not be read is not "No shoes yet"', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'gear_with_distance');
		await page.goto('/settings/gear');
		const error = page.getByTestId('gear-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('gear-empty')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('coaching says which list could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'coach_athletes', 'athlete_id=eq.');
		await page.goto('/coaching');
		const error = page.getByTestId('coaching-coaches-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText("You're not linked to any coach yet.")).toHaveCount(0);
		await expect(page.getByTestId('coaching-load-error')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('Home says the next event could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'event_attendees', 'instance_start=lte.');
		await page.goto('/dashboard');
		const error = page.getByTestId('dash-event-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });

		release();
		await page.getByTestId('dash-event-load-error-retry').click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('Progress shows no total when the run count could not be read', async ({ page, mockRoute }) => {
		let fail = true;
		// The count is a HEAD request, which failUntilReleased lets through.
		await mockRoute(page, '**/rest/v1/runs*', (route) =>
			fail && route.request().method() === 'HEAD' ? route.fulfill({ status: 500 }) : route.fallback()
		);
		await page.goto('/dashboard/progress');
		const error = page.getByTestId('dash-totals-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('dash-total-runs')).toHaveCount(0);

		fail = false;
		await page.getByTestId('dash-totals-load-error-retry').click();
		await expect(page.getByTestId('dash-total-runs')).toBeVisible({ timeout: 10_000 });
		await expect(error).toHaveCount(0);
	});

	test('the live race page keeps what did load, and Retry reads the board in place', async ({ page, mockRoute }) => {
		const { id, title } = await addEvent('run');
		const release = await failUntilReleased(mockRoute, page, 'rpc/latest_race_pings');
		const startsAt = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
		await page.goto(`/live/event/${id}/${encodeURIComponent(startsAt)}`);
		const error = page.getByTestId('live-event-stale');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible();
		await expect(page.getByText(/No live position data yet/)).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByText(/No live position data yet/)).toBeVisible();
	});

	test('no Arm button while the race could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'race_sessions_redacted');
		await openEvent(page, 'run');
		await expect(page.getByTestId('club-event-instance-error')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('race-arm')).toHaveCount(0);

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByTestId('race-arm')).toBeVisible({ timeout: 10_000 });
	});

	test('a scheduled race that could not be asked for is not "not open yet"', async ({ page, mockRoute }) => {
		// Due within a day, and past the half hour the per-minute job creates in.
		const id = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e-failed-read scheduled ${Date.now()}`,
			starts_at: new Date(Date.now() + 3 * 3600 * 1000).toISOString(),
			timezone: 'UTC',
			race_start_mode: 'scheduled',
			race_scheduled_offset_s: 0,
			race_window_length_s: 3600
		});
		created.push(id);
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/ensure_race_session*', (route) =>
			fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }) : route.fallback()
		);
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		await expect(page.getByTestId('club-event-instance-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('race-mode-panel')).toHaveCount(0);

		fail = false;
		await page.getByTestId('club-event-instance-retry').click();
		await expect(page.getByTestId('race-mode-panel')).toHaveAttribute('data-race-status', 'armed', { timeout: 15_000 });
		await expect(page.getByTestId('club-event-instance-error')).toHaveCount(0);
	});

	test('the event page says so once its race poll has failed for a while', async ({ page, mockRoute }) => {
		// Three failures, each waited out twice as long as the last.
		test.setTimeout(90_000);
		let fail = false;
		await mockRoute(page, '**/rest/v1/race_sessions_redacted*', (route) =>
			fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }) : route.fallback()
		);
		// Near its start, when the race is asked for every two seconds.
		await openEvent(page, 'run', 10 * 60 * 1000);
		await expect(page.getByTestId('race-arm')).toBeVisible({ timeout: 10_000 });

		fail = true;
		const stale = page.getByTestId('race-stale');
		await expect(stale).toBeVisible({ timeout: 45_000 });
		await expect(page.getByTestId('race-arm')).toBeVisible();

		fail = false;
		await expect(stale).toHaveCount(0, { timeout: 30_000 });
	});

	test('a race offers no plan while the plans could not be read', async ({ page, mockRoute }) => {
		const id = await insertRaceListing({
			provider: 'runsignup',
			name: `e2e-failed-read race ${Date.now()}`,
			race_date: browserDate(70),
			distance_m: 21_097
		});
		try {
			const release = await failUntilReleased(mockRoute, page, 'training_plans', 'is_template=eq.false');
			await page.goto(`/races/${id}`);
			const error = page.getByTestId('race-detail-plans-error');
			await expect(error).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('race-detail-train')).toHaveCount(0);

			release();
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(page.getByTestId('race-detail-train')).toBeVisible({ timeout: 10_000 });
			await expect(error).toHaveCount(0);
		} finally {
			await deleteRaceListing(id).catch(() => {});
		}
	});

	test('the bell does not say "Nothing yet" when the list could not be read', async ({ page, mockRoute }) => {
		await page.goto('/dashboard');
		const release = await failUntilReleased(mockRoute, page, 'notifications', 'limit=15');
		await page.getByRole('button', { name: /^Notifications/ }).click();
		const error = page.getByTestId('notif-popover-error');
		await expect(error).toBeVisible({ timeout: 10_000 });
		await expect(page.getByText(/^Nothing yet/)).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('the run form does not say "no saved routes" when they could not be read', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'saved_routes');
		await page.goto('/runs/new');
		const error = page.getByTestId('run-editor-routes-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('run-editor-build-route')).toHaveCount(0);

		release();
		await page.locator('#run-route-hint').getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});

	test('a workout that could not be read is not "not found"', async ({ page, mockRoute }) => {
		const id = 'c1111111-0000-0000-0000-00000000dead';
		const release = await failUntilReleased(mockRoute, page, 'gym_workouts', `id=eq.${id}`);
		await page.goto(`/gym/${id}`);
		const error = page.getByTestId('gym-detail-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText('Workout not found.')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByText('Workout not found.')).toBeVisible({ timeout: 10_000 });
	});

	test('a segment that could not be read is not "not found"', async ({ page, mockRoute }) => {
		const id = 'c1111111-0000-0000-0000-00000000dead';
		const release = await failUntilReleased(mockRoute, page, 'global_segments', `id=eq.${id}`);
		await page.goto(`/segments/${id}`);
		const error = page.getByTestId('segment-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText('Segment not found')).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByText('Segment not found')).toBeVisible({ timeout: 10_000 });
	});

	test('a recipe whose ingredients could not be read is not logged', async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const name = `e2e-failed-read recipe ${Date.now()}`;
		const { data: recipe, error } = await admin
			.from('recipes')
			.insert({ user_id: USER_A.id, name, servings: 1, ingredient_count: 1 })
			.select('id')
			.single();
		if (error) throw error;
		try {
			await failUntilReleased(mockRoute, page, 'recipe_ingredients');
			await page.goto('/nutrition');
			const row = page.getByTestId('recipes').locator('li', { hasText: name });
			await row.getByTestId('log-recipe').click();
			await expect(page.getByText(/^Couldn't log the recipe/)).toBeVisible({ timeout: 10_000 });
		} finally {
			await admin.from('recipes').delete().eq('id', recipe.id);
		}
	});
});

// The marker is on the runner's own club list alone: `enrichClubs` and the
// member pages read `club_members` without the embedded kind.
const MY_CLUBS = 'clubs.kind=eq.club';

test.describe('clubs that could not be read are told, not drawn as none', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const cleanUps: (() => PromiseLike<unknown>)[] = [];
	test.afterEach(async () => {
		for (const undo of cleanUps.splice(0)) await undo();
	});

	test('the new challenge form says who can enter, and Retry brings the clubs', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'club_members', MY_CLUBS);
		await page.goto('/challenges/new');
		const note = page.getByTestId('my-clubs-unread');
		await expect(note).toContainText('open to anyone', { timeout: 15_000 });
		await expect(page.getByRole('option', { name: 'Open (anyone)' })).toHaveCount(0);

		release();
		await note.getByRole('button').click();
		await expect(note).toHaveCount(0, { timeout: 10_000 });
		const clubs = page.locator('select[aria-describedby="challenge-club-hint"]');
		await expect(clubs.locator(`option[value="${RICHMOND_CLUB_ID}"]`)).toHaveCount(1);
		await expect(clubs).toBeFocused();
	});

	async function insertCollection(tag: string): Promise<{ id: string; title: string }> {
		const admin = getAdminClient();
		const title = `E2E unread collection ${tag}`;
		const { data, error } = await admin
			.from('park_collections')
			.insert({ slug: `e2e-unread-${tag}`, title, rule_park_slugs: [`e2e-none-${tag}`] })
			.select('id')
			.single();
		if (error) throw error;
		cleanUps.push(() => admin.from('park_collections').delete().eq('id', data.id));
		return { id: data.id, title };
	}

	test('the new challenge form says any park counts while the collections are unread, and Retry brings them', async ({
		page,
		mockRoute
	}) => {
		const collection = await insertCollection(`${Date.now()}`);
		const release = await failUntilReleased(mockRoute, page, 'park_collections');
		await page.goto('/challenges/new');
		const metric = page.locator('select[aria-describedby="challenge-metric-hint"]');
		await metric.selectOption('parks');
		const note = page.getByTestId('challenge-collections-error');
		await expect(note).toContainText('counts any park', { timeout: 15_000 });
		await metric.selectOption('distance');
		await expect(note).toHaveCount(0);
		await metric.selectOption('parks');
		await expect(note).toBeVisible();
		await page.getByLabel(/Title/).fill('e2e never sent');
		await expect(page.getByRole('button', { name: 'Create challenge' })).toHaveAttribute('aria-disabled', 'false');

		release();
		await note.getByRole('button').click();
		const picker = page.getByTestId('challenge-collection');
		await expect(picker.locator(`option[value="${collection.id}"]`)).toHaveCount(1, { timeout: 10_000 });
		await expect(note).toHaveCount(0);
		await expect(picker).toBeFocused();
	});

	test('editing a challenge whose collection could not be read says it is kept, and saving keeps it', async ({
		page,
		mockRoute
	}) => {
		const admin = getAdminClient();
		const collection = await insertCollection(`${Date.now()}`);
		const id = crypto.randomUUID();
		// Before the collection, which it references.
		cleanUps.unshift(() => admin.from('challenges').delete().eq('id', id));
		const { error } = await admin.from('challenges').insert({
			id,
			creator_id: USER_A.id,
			title: `e2e-kept ${id.slice(0, 8)}`,
			metric: 'parks',
			scope: 'individual',
			goal_value: 3,
			park_collection_id: collection.id,
			is_public: true,
			starts_at: new Date(Date.now() - 86_400_000).toISOString(),
			ends_at: new Date(Date.now() + 7 * 86_400_000).toISOString()
		});
		expect(error).toBeNull();

		await failUntilReleased(mockRoute, page, 'park_collections');
		await page.goto(`/challenges/${id}`);
		await page.getByRole('button', { name: 'Edit challenge' }).click({ timeout: 10_000 });
		const modal = page.locator('.modal');
		await expect(modal.getByTestId('challenge-collections-error')).toContainText('keeps the one it has', {
			timeout: 15_000
		});
		await modal.getByLabel(/Title/).fill(`e2e-kept edited ${id.slice(0, 8)}`);
		await modal.locator('button[type="submit"]').click();
		await expect(modal).toHaveCount(0, { timeout: 10_000 });
		const { data: after, error: readError } = await admin
			.from('challenges')
			.select('title, park_collection_id')
			.eq('id', id)
			.single();
		expect(readError).toBeNull();
		expect(after).toEqual({ title: `e2e-kept edited ${id.slice(0, 8)}`, park_collection_id: collection.id });
	});

	test("a club admin's controls stay hidden on a challenge, and the page says why", async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const id = crypto.randomUUID();
		cleanUps.push(() => admin.from('challenges').delete().eq('id', id));
		const { error } = await admin.from('challenges').insert({
			id,
			creator_id: USER_B.id,
			club_id: RICHMOND_CLUB_ID,
			title: `e2e-failed-read ${id.slice(0, 8)}`,
			metric: 'distance',
			scope: 'individual',
			goal_value: 100_000,
			is_public: true,
			starts_at: new Date(Date.now() - 86_400_000).toISOString(),
			ends_at: new Date(Date.now() + 7 * 86_400_000).toISOString()
		});
		expect(error).toBeNull();

		const release = await failUntilReleased(mockRoute, page, 'club_members', MY_CLUBS);
		await page.goto(`/challenges/${id}`);
		const note = page.getByTestId('my-clubs-unread');
		await expect(note).toContainText('as a club admin', { timeout: 15_000 });
		await expect(page.getByRole('button', { name: 'Delete challenge' })).toHaveCount(0);

		release();
		await note.getByRole('button').click();
		await expect(page.getByRole('button', { name: 'Delete challenge' })).toBeVisible({ timeout: 10_000 });
		await expect(note).toHaveCount(0);
	});

	test('the publish picker on a routine says the clubs could not be read', async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const { data, error } = await admin
			.from('gym_routines')
			.insert({ author_id: USER_A.id, title: `e2e-failed-read ${Date.now()}`, exercise_count: 0 })
			.select('id')
			.single();
		if (error) throw error;
		cleanUps.push(() => admin.from('gym_routines').delete().eq('id', data.id));

		const release = await failUntilReleased(mockRoute, page, 'club_members', MY_CLUBS);
		await page.goto(`/gym/routines/${data.id}`);
		const note = page.getByTestId('my-clubs-unread');
		await expect(note).toContainText("Couldn't load your clubs.", { timeout: 15_000 });
		await expect(page.getByTestId('routine-publish')).toHaveCount(0);

		release();
		await note.getByRole('button').click();
		await expect(page.getByTestId('routine-publish')).toBeVisible({ timeout: 10_000 });
	});

	test('an unfinished session whose routine could not be read is told', async ({ page, mockRoute }) => {
		const admin = getAdminClient();
		const title = `e2e-failed-read ${Date.now()}`;
		const { data, error } = await admin
			.from('gym_routines')
			.insert({ author_id: USER_A.id, title, exercise_count: 0 })
			.select('id')
			.single();
		if (error) throw error;
		cleanUps.push(() => admin.from('gym_routines').delete().eq('id', data.id));
		// A draft from before drafts carried their own steps, and the newest
		// workout, so it is the one the page picks.
		const { data: draft, error: draftError } = await admin
			.from('gym_workouts')
			.insert({
				user_id: USER_A.id,
				title,
				started_at: new Date().toISOString(),
				metadata: { routine_id: data.id, gym_session_draft: { step_index: 0, results: [] } }
			})
			.select('id')
			.single();
		if (draftError) throw draftError;
		cleanUps.push(() => admin.from('gym_workouts').delete().eq('id', draft.id));

		const release = await failUntilReleased(mockRoute, page, 'gym_routines', `id=eq.${data.id}`);
		await page.goto('/gym');
		const note = page.getByTestId('gym-draft-unread');
		await expect(note).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('gym-session-draft-card')).toHaveCount(0);

		release();
		await note.getByRole('button').click();
		await expect(page.getByTestId('gym-session-draft-card')).toContainText(title, { timeout: 10_000 });
		await expect(note).toHaveCount(0);
	});
});

test.describe('a coach whose plans could not be read', () => {
	test.use({ storageState: USER_B.storageStatePath });

	async function clean(): Promise<void> {
		const admin = getAdminClient();
		await admin.from('coach_athletes').delete().eq('coach_id', USER_B.id);
		await admin.from('coach_athletes').delete().eq('athlete_id', USER_C_PRO.id);
	}
	test.beforeEach(clean);
	test.afterEach(clean);

	test('is not told they have none to assign', async ({ page, mockRoute }) => {
		const { error: linkError } = await getAdminClient().from('coach_athletes').insert({
			coach_id: USER_B.id,
			athlete_id: USER_C_PRO.id,
			status: 'active',
			invite_token: 'e2efailedreadcoachplanstoken0001',
			accepted_at: new Date().toISOString()
		});
		if (linkError) throw linkError;
		const release = await failUntilReleased(mockRoute, page, 'training_plans', `user_id=eq.${USER_B.id}`);
		await page.goto(`/coaching/athletes/${USER_C_PRO.id}`);
		const error = page.getByTestId('assign-plans-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText(/^You have no plans to assign yet/)).toHaveCount(0);
		await expect(page.getByRole('heading', { name: 'Recent runs' })).toBeVisible();

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
	});
});

// Reads whose failure was a definite, wrong answer (decisions § 3460).

const ADMIN_PAGES = [
	{ path: '/admin/reports', refused: 'admin-not-authorized' },
	{ path: '/admin/earnings', refused: 'earnings-not-authorized' },
	{ path: '/admin/home-metrics', refused: 'home-metrics-not-authorized' },
	{ path: '/admin/signal-quality', refused: 'signal-quality-not-authorized' },
	{ path: '/admin/club-verification', refused: 'club-verification-not-authorized' },
	{ path: '/admin/park-alerts', refused: 'park-alerts-not-authorized' },
	{ path: '/admin/park-alerts/activity', refused: 'park-activity-not-authorized' }
];

test.describe('an admin page whose admin check failed', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const { path, refused } of ADMIN_PAGES) {
		test(`${path} says so, shows nothing of the page, and Retry opens it`, async ({ page, mockRoute }) => {
			const adminReads: string[] = [];
			page.on('request', (r) => {
				if (/\/rpc\/(admin_|fetch_pending|club_verification_queue|platform_fee)/.test(r.url())) adminReads.push(r.url());
			});
			const release = await failUntilReleased(mockRoute, page, 'rpc/am_i_admin');
			await page.goto(path);
			const error = page.getByTestId('admin-access-error');
			await expect(error).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId(refused)).toHaveCount(0);
			await expect(page.locator('.page button')).toHaveCount(1);
			expect(adminReads).toEqual([]);

			release();
			await page.getByTestId('admin-access-retry').click();
			await expect(error).toHaveCount(0, { timeout: 15_000 });
			await expect(page.getByTestId(refused)).toHaveCount(0);
			await expect(page.locator('.page h1')).toBeVisible();
		});
	}
});

test.describe('club reads that failed', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const events: string[] = [];
	test.afterEach(async () => {
		for (const id of events.splice(0)) await deleteEvent(id).catch(() => {});
	});

	async function addEvent(category: 'class' | 'run'): Promise<string> {
		const id = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e-wrong-answer ${Date.now()}`,
			category,
			starts_at: new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString()
		});
		events.push(id);
		return id;
	}

	test('a club opened by id is not "not found"', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'clubs', 'select=slug&');
		await page.goto(`/clubs/${RICHMOND_CLUB_ID}`);
		const error = page.getByTestId('club-load-error');
		await expect(error).toBeVisible({ timeout: 15_000 });

		release();
		await error.getByRole('button').click();
		await expect(page).toHaveURL(/\/clubs\/richmond-run-club$/, { timeout: 15_000 });
	});

	test('the new-event form does not say the club has no routines', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'gym_routines', `club_id=eq.${RICHMOND_CLUB_ID}`);
		await page.goto('/clubs/richmond-run-club/events/new');
		await page.getByRole('radio', { name: 'Class', exact: true }).click();
		const error = page.getByTestId('gym-routine-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByText(/^This club has no routine templates yet/)).toHaveCount(0);

		release();
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error).toHaveCount(0, { timeout: 10_000 });
		await expect(page.getByTestId('gym-routine-picker')).toBeFocused();
	});

	test('the event page opens no routine picker over an unread list', async ({ page, mockRoute }) => {
		const release = await failUntilReleased(mockRoute, page, 'gym_routines', `club_id=eq.${RICHMOND_CLUB_ID}`);
		await page.goto(`/clubs/richmond-run-club/events/${await addEvent('class')}`);
		const attach = page.getByRole('button', { name: 'Attach a routine' });
		await attach.click();
		await expect(page.locator('.toast-error')).toContainText('Couldn’t load this club’s templates.');
		await expect(page.getByTestId('attach-routine-select')).toHaveCount(0);

		release();
		await attach.click();
		await expect(page.getByTestId('attach-routine-select')).toBeVisible({ timeout: 10_000 });
	});

	test('an unread course pick is not "Pick a course"', async ({ page, mockRoute }) => {
		const id = await addEvent('run');
		const admin = getAdminClient();
		const { data: courses, error } = await admin
			.from('event_courses')
			.insert([
				{ event_id: id, name: '10K', distance_m: 10000, sort_order: 0 },
				{ event_id: id, name: '5K', distance_m: 5000, sort_order: 1 }
			])
			.select('id, name');
		if (error) throw error;
		const fiveK = courses.find((c) => c.name === '5K')!.id;
		const { data: event, error: eventError } = await admin.from('events').select('starts_at').eq('id', id).single();
		if (eventError) throw eventError;
		const { error: rsvpError } = await admin
			.from('event_attendees')
			.insert({ event_id: id, user_id: USER_A.id, status: 'going', instance_start: event.starts_at, course_id: fiveK });
		if (rsvpError) throw rsvpError;

		const release = await failUntilReleased(mockRoute, page, 'event_attendees', 'select=course_id&');
		await page.goto(`/clubs/richmond-run-club/events/${id}`);
		const select = page.getByTestId('rsvp-course-select');
		await expect(select.locator('option:checked')).toHaveText("Couldn't load the course you picked", { timeout: 15_000 });

		release();
		await page.getByTestId('club-event-instance-retry').click();
		await expect(select).toHaveValue(fiveK, { timeout: 10_000 });
	});
});

test.describe('a block that could not be checked', () => {
	let users: SagaUser[] = [];
	test.beforeAll(async () => {
		const stamp = Date.now().toString(36);
		users = await createSagaUsers(2, { displayNames: [`Viewer ${stamp}`, `Blocked ${stamp}`] });
		const admin = getAdminClient();
		const { error: messageError } = await admin
			.from('direct_messages')
			.insert({ sender_id: users[0].id, recipient_id: users[1].id, body: `hello ${stamp}` });
		if (messageError) throw messageError;
		const { error } = await admin.from('user_blocks').insert({ blocker_id: users[0].id, blocked_id: users[1].id });
		if (error) throw error;
	});
	test.afterAll(async () => {
		if (users.length > 0) await deleteSagaUsers(users);
	});

	for (const surface of [
		{ name: 'profile', path: '/u', unknown: 'profile-block-unknown', toggle: 'profile-block-toggle', menu: null },
		{
			name: 'conversation',
			path: '/messages',
			unknown: 'dm-block-unknown',
			toggle: 'dm-block-toggle',
			menu: 'dm-actions-trigger'
		}
	]) {
		test(`the ${surface.name} claims no state, and Retry reads it`, async ({ browser, mockRoute }) => {
			const ctx = await browser.newContext({ storageState: users[0].storageStatePath });
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			try {
				const release = await failUntilReleased(mockRoute, page, 'user_blocks', 'select=blocker_id&');
				await page.goto(`${surface.path}/${users[1].id}`);
				const unknown = page.getByTestId(surface.unknown);
				await expect(unknown).toBeVisible({ timeout: 15_000 });
				const toggle = page.getByTestId(surface.toggle);
				if (!surface.menu) expect(await toggle.getAttribute('aria-pressed')).toBeNull();

				release();
				await unknown.getByRole('button', { name: 'Retry' }).click();
				await expect(unknown).toHaveCount(0, { timeout: 10_000 });
				// The conversation's toggle is a menu row, which says its state in its name.
				if (surface.menu) {
					await page.getByTestId(surface.menu).click();
					await expect(toggle).toHaveAccessibleName('Unblock');
				} else {
					await expect(toggle).toHaveAttribute('aria-pressed', 'true', { timeout: 10_000 });
				}
			} finally {
				await ctx.close();
			}
		});
	}
});

test.describe('the feed when its side reads fail', () => {
	test.use({ storageState: USER_B.storageStatePath });

	let runId: string | null = null;
	test.beforeEach(async () => {
		const { error } = await getAdminClient()
			.from('user_follows')
			.upsert({ follower_id: USER_B.id, followee_id: USER_A.id }, { onConflict: 'follower_id,followee_id' });
		if (error) throw error;
	});
	test.afterEach(async () => {
		if (runId) await deleteRun(runId).catch(() => {});
		runId = null;
	});

	test('unread kudos are not 0, and a press keeps kudos already given', async ({ page, mockRoute }) => {
		const title = `E2E feed-unread-kudos ${Date.now()}`;
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
			distance_m: 5_000,
			duration_s: 1_500,
			is_public: true,
			metadata: { activity_type: 'run', title }
		});
		await insertKudos(runId, USER_B.id);
		const release = await failUntilReleased(mockRoute, page, 'run_kudos', `user_id=eq.${USER_B.id}`);
		await page.goto('/social?tab=feed');
		await expect(page.getByTestId('feed-engagement-error')).toBeVisible({ timeout: 15_000 });
		const pill = page.locator('article.entry').filter({ hasText: title }).locator('.kudos-pill');
		await expect(pill).toContainText('—');
		await expect(pill).not.toHaveClass(/given/);

		release();
		await pill.click();
		await expect(pill).toHaveClass(/given/, { timeout: 10_000 });
		await expect(pill).toContainText('1');
		const { count, error } = await getAdminClient()
			.from('run_kudos')
			.select('*', { count: 'exact', head: true })
			.eq('run_id', runId)
			.eq('user_id', USER_B.id);
		if (error) throw error;
		expect(count).toBe(1);
	});
});

test('an empty feed does not say it follows nobody when the follows could not be counted', async ({
	browser,
	mockRoute
}) => {
	const users = await createSagaUsers(1, { displayNames: [`Unfollowing ${Date.now().toString(36)}`] });
	const ctx = await browser.newContext({ storageState: users[0].storageStatePath });
	try {
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		let fail = true;
		await mockRoute(page, '**/rest/v1/user_follows*', (route) =>
			fail && route.request().method() === 'HEAD' ? route.fulfill({ status: 500 }) : route.fallback()
		);
		await page.goto('/social?tab=feed');
		const error = page.getByTestId('feed-following-error');
		await expect(error).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('feed-empty')).toHaveCount(0);

		fail = false;
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.getByTestId('feed-empty')).toBeVisible({ timeout: 10_000 });
	} finally {
		await ctx.close();
		await deleteSagaUsers(users);
	}
});
