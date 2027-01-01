import type { Browser, BrowserContext, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { expectStackSeat } from '../fixtures/map-seat';
import { expectFilled, expectOnlyStackOverMap } from '../fixtures/map-page-rules';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { readRow, readRows } from '../fixtures/db-read';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { setUserSetting } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * A group run posted without a club (#1623, docs/features/clubless_group_runs.md).
 * seed.sql turns the `clubless_group_runs` flag on for local stacks and CI.
 *
 * One host posts a run in Richmond through the form; a stranger meets it in
 * Near you and on its page; the host's run never shows as a club; the admin
 * hides it from the reports queue. The host's own pin is dropped on the map
 * centre, which opens on the position the browser already allows.
 */

const RICHMOND = { latitude: 37.5407, longitude: -77.436 };
const HOST_NAME = 'Group Run Host';

async function contextFor(browser: Browser, user: { storageStatePath: string }): Promise<BrowserContext> {
	const ctx = await browser.newContext({ storageState: user.storageStatePath, geolocation: RICHMOND });
	await ctx.grantPermissions(['geolocation']);
	await acceptCookieConsent(ctx);
	return ctx;
}

async function fillRun(page: Page, title: string) {
	await page.getByTestId('group-run-title').fill(title);
	await page.getByTestId('group-run-weekday').selectOption('SA');
	await page.getByTestId('group-run-time').fill('08:00');
	await page.getByTestId('group-run-cadence-weekly').check();
	await page.getByTestId('group-run-distance').fill('5');
	await page.getByTestId('group-run-place').fill('Fountain at the park gates');
	const canvas = page.locator('[data-testid="group-run-map-consent-map"] .maplibregl-canvas');
	await expect(canvas).toBeVisible({ timeout: 15_000 });
	await expectStackSeat(page.getByTestId('group-run-pin-controls'));
	// The canvas sits below the fold: a locator click scrolls it into view
	// and lands on its centre, the position the map opened on.
	await canvas.click();
	await expect(page.locator('[data-testid="group-run-map-consent-map"] .maplibregl-marker')).toBeVisible();
}

test.describe.serial('posting a group run without a club', () => {
	let host: SagaUser;
	let stranger: SagaUser;
	let eventId = '';
	let hostClubId = '';
	let hostSlug = '';
	const title = `E2E Group Run ${Date.now()}`;
	const reportIds: string[] = [];

	test.beforeAll(async () => {
		[host, stranger] = await createSagaUsers(2, { displayNames: [HOST_NAME, 'Group Run Stranger'] });
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		if (reportIds.length) await admin.from('reports').delete().in('id', reportIds);
		await deleteSagaUsers([host, stranger].filter(Boolean));
	});

	test('the host posts a run: Post waits for the public-place tick, then opens the run', async ({ browser }) => {
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto('/group-runs/new');
			await expect(page.getByTestId('group-run-form')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('group-run-public-note')).toContainText('Unverified');
			await expect(page.getByTestId('group-run-public-note')).toContainText('3 posted runs');
			await expect(page.getByTestId('group-run-meet-public-hint')).toHaveText(
				'Anyone can see this meeting point, signed in or not.',
			);
			await fillRun(page, title);
			await expectOnlyStackOverMap(page.getByTestId('group-run-pin-controls'));
			await expectFilled(page, [/Post/], 'the posting form');

			const submit = page.getByTestId('group-run-submit');
			await expect(submit).toBeDisabled();
			await page.getByTestId('group-run-ack').check();
			await expect(submit).toBeEnabled();
			await submit.click();

			await page.waitForURL(/\/events\/[0-9a-f-]{36}$/, { timeout: 15_000 });
			eventId = page.url().split('/').pop() ?? '';
			await expect(page.getByTestId('group-run-heading')).toHaveText(title);
			await expect(page.getByTestId('group-run-unverified')).toBeVisible();
			await expect(page.getByTestId('group-run-posted-by')).toHaveText('Posted by a runner, not a club');
			await expect(page.getByTestId('group-run-host')).toHaveText(`Hosted by ${HOST_NAME}`);
			// Edit and Delete are rows of the page menu, as on the phone: never
			// buttons under the RSVP.
			await expect(page.getByTestId('group-run-delete')).toHaveCount(0);
			await expect(page.getByRole('button', { name: 'Delete run' })).toHaveCount(0);
			await page.getByTestId('group-run-actions-trigger').click();
			const hostMenu = page.getByRole('menu', { name: 'More actions' });
			await expect(hostMenu.getByTestId('group-run-edit')).toBeVisible();
			await expect(hostMenu.getByTestId('group-run-delete')).toHaveAccessibleName('Delete run');
			await expect(hostMenu.getByTestId('report-event')).toHaveCount(0);
			await page.keyboard.press('Escape');
			const hostGoing = (await page.getByTestId('group-run-going').getAttribute('aria-pressed')) === 'true';
			await expectFilled(page, hostGoing ? [] : [/I'm going/], "the run's page");

			const row = await readRow(
				'group run event',
				getAdminClient().from('events').select('club_id, is_public, clubs(kind, slug)').eq('id', eventId).single(),
			);
			const club = (Array.isArray(row.clubs) ? row.clubs[0] : row.clubs) as { kind: string; slug: string };
			expect(club.kind).toBe('host');
			expect(row.is_public).toBe(true);
			hostClubId = row.club_id as string;
			hostSlug = club.slug;
		} finally {
			await ctx.close();
		}
	});

	test('a fourth live run is refused with the limit, in words', async ({ browser }) => {
		const client = await getUserClient({ email: host.email, password: host.password });
		const extra: string[] = [];
		for (let i = 0; i < 2; i++) {
			const { data, error } = await client.rpc('post_group_run', {
				p_title: `E2E Extra Run ${i} ${Date.now()}`,
				p_weekday: 'SU',
				p_start_time: '09:00',
				p_cadence: 'weekly',
				p_timezone: 'America/New_York',
				p_meet_label: 'Library steps',
				p_meet_lat: RICHMOND.latitude + 0.2,
				p_meet_lng: RICHMOND.longitude + 0.2,
				p_public_place_ack: true,
			});
			if (error) throw new Error(`extra run failed: ${error.message}`);
			extra.push(data as string);
		}

		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto('/group-runs/new');
			await expect(page.getByTestId('group-run-form')).toBeVisible({ timeout: 15_000 });
			await fillRun(page, `E2E Over Limit ${Date.now()}`);
			await page.getByTestId('group-run-ack').check();
			await page.getByTestId('group-run-submit').click();
			await expect(page.getByTestId('group-run-error')).toHaveText(
				'You already have 3 posted runs, the most at a time. Delete one to post another.',
			);
			await expect(page).toHaveURL(/\/group-runs\/new$/);

			// The host deletes one of them from its page: a confirm, since it
			// cannot be undone, and the host club goes with it.
			await page.goto(`/events/${extra[0]}`);
			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-delete').click();
			await page.getByRole('dialog').getByRole('button', { name: 'Delete', exact: true }).click();
			await page.waitForURL(/\/dashboard$/, { timeout: 15_000 });
			const gone = await readRows('the deleted run', getAdminClient().from('events').select('id').eq('id', extra[0]));
			expect(gone).toHaveLength(0);
		} finally {
			await ctx.close();
			await getAdminClient().from('events').delete().in('id', extra);
		}
	});

	test('the host edits the run name from its page', async ({ browser }) => {
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-edit').click();
			const form = page.getByTestId('group-run-form');
			await expect(form).toBeVisible();
			await expect(form.getByTestId('group-run-ack')).toHaveCount(0);
			await expect(form.getByTestId('group-run-meet-public-hint')).toBeVisible();
			await expectStackSeat(form.getByTestId('group-run-pin-controls'));
			await expectOnlyStackOverMap(form.getByTestId('group-run-pin-controls'));
			await expect(page.getByRole('dialog').locator('.btn-primary:visible')).toHaveCount(1);
			await expect(form.getByTestId('group-run-submit')).toHaveClass(/btn-primary/);
			await form.getByTestId('group-run-title').fill(`${title} edited`);
			await form.getByTestId('group-run-submit').click();
			await expect(page.getByTestId('group-run-heading')).toHaveText(`${title} edited`);
		} finally {
			await ctx.close();
		}
	});

	test('a pace the host types per mile reads back as typed (decisions § 2991)', async ({ browser }) => {
		const setUnit = async (unit: 'km' | 'mi') => {
			await setUserSetting(host.id, 'preferred_unit', unit);
			await getAdminClient().from('user_profiles').update({ preferred_unit: unit }).eq('id', host.id);
		};
		await setUnit('mi');
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-edit').click();
			const form = page.getByTestId('group-run-form');
			await expect(form).toBeVisible();
			await form.getByTestId('group-run-pace-min').fill('9');
			await form.getByTestId('group-run-pace-sec').fill('0');
			await form.getByTestId('group-run-submit').click();
			await expect(page.getByTestId('group-run-page')).toContainText('9:00');

			const row = await readRow(
				'the run after the pace edit',
				getAdminClient().from('events').select('pace_target_sec').eq('id', eventId).single(),
			);
			expect(Number(row.pace_target_sec)).toBe(335.54);

			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('group-run-edit').click();
			await expect(form.getByTestId('group-run-pace-min')).toHaveValue('9');
			await expect(form.getByTestId('group-run-pace-sec')).toHaveValue('0');
		} finally {
			await ctx.close();
			await setUnit('km');
		}
	});

	test('a stranger meets the run in Near you, Unverified and hosted by a runner', async ({ browser }) => {
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			await page.goto('/dashboard');
			const section = page.getByTestId('near-you');
			await expect(section).toBeVisible({ timeout: 15_000 });
			const useLocation = page.getByTestId('near-you-use-location');
			if (await useLocation.isVisible()) await useLocation.click();
			const row = section.locator('[data-testid="near-you-row"][data-kind="event"]').filter({ hasText: `${title} edited` });
			await expect(row).toBeVisible({ timeout: 15_000 });
			await expect(row.getByTestId('unverified-tag')).toBeVisible();
			await expect(row).toContainText(`Hosted by ${HOST_NAME}`);
			await expect(row.locator('a')).toHaveAttribute('href', `/events/${eventId}`);
		} finally {
			await ctx.close();
		}
	});

	test('the stranger opens the run: the public meeting point and Report, no club controls', async ({ browser }) => {
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			await expect(page.getByTestId('group-run-page')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('group-run-meet-public')).toHaveText('The host made this meeting point public');
			await expect(page.getByTestId('event-meet-point')).toBeVisible();
			await page.getByTestId('group-run-actions-trigger').click();
			await expect(page.getByTestId('report-event')).toBeVisible();
			await expect(page.getByTestId('group-run-edit')).toHaveCount(0);
			await page.keyboard.press('Escape');
			await expect(page.getByRole('button', { name: /join/i })).toHaveCount(0);

			await page.getByTestId('group-run-going').click();
			await expect(page.getByTestId('group-run-going')).toHaveAttribute('aria-pressed', 'true');
			await expect(page.getByTestId('group-run-going-count')).toHaveText('1 going');

			await page.getByTestId('group-run-actions-trigger').click();
			await page.getByTestId('report-event').click();
			await expect(page.getByRole('dialog')).toBeVisible();
		} finally {
			await ctx.close();
		}
	});

	test('dropping out keeps the page up when the read after it fails', async ({ browser, mockRoute }) => {
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			let fail = false;
			let refused = 0;
			await mockRoute(
				page,
				(url) => url.pathname.endsWith('/rest/v1/events'),
				async (route) => {
					if (!fail) return route.continue();
					refused++;
					await route.fulfill({ status: 400, contentType: 'application/json', body: '{"message":"boom"}' });
				},
			);
			await page.goto(`/events/${eventId}`);
			const going = page.getByTestId('group-run-going');
			await expect(going).toHaveAttribute('aria-pressed', 'true', { timeout: 15_000 });

			fail = true;
			await going.click();
			await expect.poll(() => refused).toBe(1);
			await expect(page.getByTestId('group-run-rsvp-unknown')).toBeVisible();
			await expect(page.getByTestId('group-run-heading')).toHaveText(`${title} edited`);
			await expect(page.getByRole('heading', { name: 'Event not found' })).toHaveCount(0);

			// The drop-out itself landed; going again leaves the run as it was.
			fail = false;
			await page.reload();
			await expect(going).toHaveAttribute('aria-pressed', 'false', { timeout: 15_000 });
			await going.click();
			await expect(going).toHaveAttribute('aria-pressed', 'true');
		} finally {
			await ctx.close();
		}
	});

	test('going to a run the host moved after the page loaded is refused, and the page shows the new date', async ({
		browser,
	}) => {
		const admin = getAdminClient();
		const client = await getUserClient({ email: host.email, password: host.password });
		const { data: movedId, error: postError } = await client.rpc('post_group_run', {
			p_title: `E2E Moved Run ${Date.now()}`,
			p_weekday: 'SU',
			p_start_time: '09:00',
			p_cadence: 'once',
			p_timezone: 'America/New_York',
			p_meet_label: 'Library steps',
			p_meet_lat: RICHMOND.latitude + 0.2,
			p_meet_lng: RICHMOND.longitude + 0.2,
			p_public_place_ack: true,
		});
		if (postError) throw new Error(`run to move failed: ${postError.message}`);
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${movedId}`);
			const going = page.getByTestId('group-run-going');
			await expect(going).toHaveAttribute('aria-pressed', 'false', { timeout: 15_000 });
			const shown = (await page.getByTestId('group-run-next').textContent()) ?? '';
			expect(shown).not.toBe('');

			const before = await readRow(
				'the run before it moves',
				admin.from('events').select('starts_at').eq('id', movedId).single(),
			);
			const movedTo = new Date(new Date(before.starts_at).getTime() + 24 * 3600 * 1000);
			const { error } = await admin.from('events').update({ starts_at: movedTo.toISOString() }).eq('id', movedId);
			expect(error).toBeNull();

			const isRsvp = (r: { request(): { method(): string }; url(): string }) =>
				r.request().method() === 'POST' && r.url().includes('/rest/v1/event_attendees');
			const refused = page.waitForResponse(isRsvp);
			await going.click();
			expect(await (await refused).json()).toMatchObject({ message: 'event_occurrence_not_found' });
			await expect(page.getByTestId('toast-live-assertive')).toContainText('This date is no longer on the schedule');
			await expect(page.getByTestId('group-run-next')).not.toHaveText(shown);
			await expect(going).toHaveAttribute('aria-disabled', 'false');
			await expect(going).toHaveAttribute('aria-pressed', 'false');

			await going.click();
			await expect(going).toHaveAttribute('aria-pressed', 'true');
			const rows = await readRows(
				'the moved run\'s answers',
				admin.from('event_attendees').select('status, instance_start').eq('event_id', movedId).eq('user_id', stranger.id),
			);
			expect(rows.map((r) => [r.status, new Date(r.instance_start).getTime()])).toEqual([['going', movedTo.getTime()]]);
		} finally {
			await ctx.close();
			await admin.from('events').delete().eq('id', movedId);
		}
	});

	test('the run\'s share page asks not to be indexed while it is unverified', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: { cookies: [], origins: [] } });
		const page = await ctx.newPage();
		try {
			await page.goto(`/share/event/${eventId}`);
			await expect(page.getByTestId('share-event-unverified')).toBeVisible({ timeout: 15_000 });
			await expect(page.locator('meta[name="robots"]')).toHaveAttribute('content', 'noindex');
		} finally {
			await ctx.close();
		}
	});

	test('the host club has no page: its addresses open the run', async ({ browser }) => {
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			await page.goto(`/clubs/${hostSlug}`);
			await page.waitForURL(new RegExp(`/events/${eventId}$`), { timeout: 15_000 });
			await page.goto(`/clubs/${hostSlug}/events/${eventId}`);
			await page.waitForURL(new RegExp(`/events/${eventId}$`), { timeout: 15_000 });
			await expect(page.getByTestId('group-run-page')).toBeVisible();
		} finally {
			await ctx.close();
		}
	});

	test('the host club is in neither the Clubs tab nor a club picker', async ({ browser }) => {
		const ctx = await contextFor(browser, host);
		const page = await ctx.newPage();
		try {
			await page.goto('/social?tab=clubs');
			await expect(page.getByRole('tab', { name: 'My clubs' })).toBeVisible({ timeout: 15_000 });
			await expect(page.getByRole('heading', { name: "You haven't joined a club yet" })).toBeVisible({ timeout: 15_000 });
			await expect(page.locator(`a[href="/clubs/${hostSlug}"]`)).toHaveCount(0);

			await page.goto('/challenges/new');
			const picker = page.locator('select[aria-describedby="challenge-club-hint"]');
			await expect(picker).toBeVisible({ timeout: 15_000 });
			await expect(picker.locator(`option[value="${hostClubId}"]`)).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('a block ends the run\'s page for the stranger once they are not going', async ({ browser }) => {
		const admin = getAdminClient();
		const { error } = await admin.from('user_blocks').insert({ blocker_id: host.id, blocked_id: stranger.id });
		expect(error).toBeNull();
		const ctx = await contextFor(browser, stranger);
		const page = await ctx.newPage();
		try {
			await page.goto(`/events/${eventId}`);
			const going = page.getByTestId('group-run-going');
			await expect(going).toHaveAttribute('aria-pressed', 'true', { timeout: 15_000 });
			await expect(page.getByTestId('event-meet-point')).toBeVisible();

			await going.click();
			await expect(page.getByTestId('event-gone')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('group-run-heading')).toBeVisible();
			await expect(going).toHaveAttribute('aria-pressed', 'false');
			await expect(going).toHaveAttribute('aria-disabled', 'true');

			await page.reload();
			await expect(page.getByTestId('event-not-found')).toBeVisible({ timeout: 15_000 });
		} finally {
			await ctx.close();
			await admin.from('user_blocks').delete().eq('blocker_id', host.id).eq('blocked_id', stranger.id);
		}
	});

	test('the admin hides the run from the reports queue and it leaves Near you', async ({ browser }) => {
		const admin = getAdminClient();
		const { data, error } = await admin
			.from('reports')
			.insert({ reporter_id: stranger.id, target_kind: 'event', target_id: eventId, reason: 'spam', status: 'pending' })
			.select('id');
		if (error) throw error;
		for (const r of data ?? []) reportIds.push(r.id as string);

		const adminCtx = await browser.newContext({ storageState: USER_A.storageStatePath });
		await acceptCookieConsent(adminCtx);
		const page = await adminCtx.newPage();
		try {
			await page.goto('/admin/reports');
			const queueRow = page.getByTestId('admin-queue-row').filter({ hasText: eventId.slice(0, 8) });
			await expect(queueRow).toBeVisible({ timeout: 15_000 });
			await queueRow.locator('.kind').click();
			const modal = page.getByTestId('admin-detail-modal');
			await modal.getByTestId('admin-hide').click();
			await expect(modal.getByTestId('admin-hidden-notice')).toBeVisible();
			// Reversible, so no dialog: the write waits out the undo window.
			await page.getByTestId('undo-dismiss').click();
			await expect
				.poll(async () => {
					const club = await readRow(
						'host club',
						admin.from('clubs').select('shadow_hidden').eq('id', hostClubId).single(),
					);
					return club.shadow_hidden;
				})
				.toBe(true);

			// The queue reads the hide back from the server: after a reload the
			// run is still hidden, so Unhide stays and Hide does not come back.
			await page.reload();
			const reloadedRow = page.getByTestId('admin-queue-row').filter({ hasText: eventId.slice(0, 8) });
			await expect(reloadedRow).toBeVisible({ timeout: 15_000 });
			await reloadedRow.locator('.kind').click();
			await expect(modal.getByTestId('admin-hidden-notice')).toBeVisible();
			await expect(modal.getByTestId('admin-unhide')).toBeVisible();
			await expect(modal.getByTestId('admin-hide')).toHaveCount(0);
		} finally {
			await adminCtx.close();
		}

		const ctx = await contextFor(browser, stranger);
		const near = await ctx.newPage();
		try {
			await near.goto('/dashboard');
			const section = near.getByTestId('near-you');
			await expect(section).toBeVisible({ timeout: 15_000 });
			const useLocation = near.getByTestId('near-you-use-location');
			if (await useLocation.isVisible()) await useLocation.click();
			await expect(section.getByTestId('near-you-row').first()).toBeVisible({ timeout: 15_000 });
			await expect(section.getByTestId('near-you-row').filter({ hasText: title })).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});
