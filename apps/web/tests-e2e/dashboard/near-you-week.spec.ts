import type { Browser, BrowserContext, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { browserDayAt } from '../fixtures/dates';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { deleteClub, deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { EXPLORE_MAP_VIEW_KEY } from '../../src/lib/routes/map_view_memory';

/**
 * The "This week near you" row on an established runner's Home (#1596).
 *
 * One optional row: the soonest club event or race within a week of a place
 * the web already knows, never an event of a club the runner is in. It asks
 * the browser for nothing and draws nothing when it has no row.
 *
 * The planted club sits north-west of Richmond, apart from the seeded clubs
 * (which USER_A owns), and the remembered map view is centred on it, so its
 * event is the nearest one `happening_near` returns.
 */

const NEAR_RICHMOND = { latitude: 37.62, longitude: -77.52 };
const SOUTH_PACIFIC = { latitude: -45, longitude: -125 };
const REMEMBERED_VIEW = `${NEAR_RICHMOND.latitude},${NEAR_RICHMOND.longitude},11`;

async function establishedHome(
	browser: Browser,
	rememberedMapView?: string
): Promise<{ ctx: BrowserContext; page: Page; nearReads: () => number }> {
	const ctx = await browser.newContext({
		storageState: USER_A.storageStatePath,
		geolocation: SOUTH_PACIFIC,
	});
	await acceptCookieConsent(ctx);
	if (rememberedMapView) {
		await setStorageOnLoad(ctx, { local: { [EXPLORE_MAP_VIEW_KEY]: rememberedMapView } });
	}
	await ctx.addInitScript(() => {
		const w = window as unknown as { __locationAsks: number };
		w.__locationAsks = 0;
		const geo = navigator.geolocation;
		const current = geo.getCurrentPosition.bind(geo);
		const watch = geo.watchPosition.bind(geo);
		geo.getCurrentPosition = (...args) => {
			w.__locationAsks += 1;
			current(...args);
		};
		geo.watchPosition = (...args) => {
			w.__locationAsks += 1;
			return watch(...args);
		};
	});
	const page = await ctx.newPage();
	let reads = 0;
	page.on('request', (request) => {
		if (/\/rest\/v1\/rpc\/happening_near(\?|$)/.test(request.url())) reads += 1;
	});
	await page.goto('/dashboard');
	await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
	await expect(page.getByTestId('dash-first-run')).toHaveCount(0);
	return { ctx, page, nearReads: () => reads };
}

function locationAsks(page: Page): Promise<number> {
	return page.evaluate(() => (window as unknown as { __locationAsks: number }).__locationAsks);
}

test.describe('This week near you on an established runner’s Home', () => {
	let host: SagaUser;
	let clubId: string | null = null;
	let clubSlug: string;
	let eventId: string | null = null;
	let eventTitle: string;

	test.beforeAll(async () => {
		const stamp = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`;
		[host] = await createSagaUsers(1, { displayNames: [`Near Week Host ${stamp}`] });
		clubSlug = `near-week-${stamp}`;
		const { data: club, error } = await getAdminClient()
			.from('clubs')
			.insert({
				owner_id: host.id,
				name: `Near Week Club ${stamp}`,
				slug: clubSlug,
				description: 'near-you-week e2e seed',
				location_label: 'Richmond, VA',
				location_point: `SRID=4326;POINT(${NEAR_RICHMOND.longitude} ${NEAR_RICHMOND.latitude})`,
				is_public: true,
				join_policy: 'open',
			})
			.select('id')
			.single();
		if (error || !club) throw new Error(`near-you-week: club insert failed: ${error?.message ?? 'no row'}`);
		clubId = club.id as string;
		eventTitle = `E2E Near Week Run ${stamp}`;
		eventId = await insertEvent({
			club_id: clubId,
			author_id: host.id,
			title: eventTitle,
			starts_at: browserDayAt(3, 9),
		});
	});

	test.afterAll(async () => {
		if (eventId) await deleteEvent(eventId);
		if (clubId) await deleteClub(clubId);
		if (host) await deleteSagaUsers([host]);
	});

	test('a remembered map view shows one row linking to the event of a club the runner is not in', async ({
		browser,
	}) => {
		const { ctx, page, nearReads } = await establishedHome(browser, REMEMBERED_VIEW);
		try {
			const section = page.getByTestId('near-you-week');
			await expect(section).toBeVisible({ timeout: 15_000 });
			await expect(section.getByRole('heading', { level: 2, name: 'This week near you' })).toBeVisible();

			const row = page.getByTestId('near-you-week-row');
			await expect(row).toHaveCount(1);
			await expect(row).toHaveAttribute('data-kind', 'event');
			await expect(row).toContainText(eventTitle);
			await expect(row.getByRole('link')).toHaveAttribute('href', `/clubs/${clubSlug}/events/${eventId}`);
			await expect(page.getByTestId('near-you')).toHaveCount(0);
			expect(await locationAsks(page)).toBe(0);
			expect(nearReads()).toBe(1);

			await row.getByRole('link').click();
			await expect(page).toHaveURL(new RegExp(`/clubs/${clubSlug}/events/${eventId}$`));
			await expect(page.getByRole('heading', { name: eventTitle })).toBeVisible({ timeout: 15_000 });
		} finally {
			await ctx.close();
		}
	});

	test('with no remembered view and no location permission there is no row, no read and no location call', async ({
		browser,
	}) => {
		const { ctx, page, nearReads } = await establishedHome(browser);
		try {
			await expect(page.getByTestId('today-progress-summary')).toBeVisible();
			await expect(page.getByTestId('near-you-week')).toHaveCount(0);
			await expect(page.getByTestId('near-you-week-row')).toHaveCount(0);
			expect(await locationAsks(page)).toBe(0);
			expect(nearReads()).toBe(0);
		} finally {
			await ctx.close();
		}
	});

	test('an event of a club the runner is a member of is not the row', async ({ browser }) => {
		const admin = getAdminClient();
		const { error } = await admin
			.from('club_members')
			.insert({ club_id: clubId, user_id: USER_A.id, role: 'member', status: 'active' });
		if (error) throw new Error(`near-you-week: membership insert failed: ${error.message}`);
		try {
			const { ctx, page, nearReads } = await establishedHome(browser, REMEMBERED_VIEW);
			try {
				await expect.poll(nearReads, { timeout: 15_000 }).toBeGreaterThan(0);
				await page.waitForLoadState('networkidle');
				await expect(page.locator(`a[href="/clubs/${clubSlug}/events/${eventId}"]`)).toHaveCount(0);
				await expect(page.getByTestId('near-you-week-row').filter({ hasText: eventTitle })).toHaveCount(0);
			} finally {
				await ctx.close();
			}
		} finally {
			const { error: removeError } = await admin
				.from('club_members')
				.delete()
				.eq('club_id', clubId)
				.eq('user_id', USER_A.id);
			if (removeError) throw new Error(`near-you-week: membership delete failed: ${removeError.message}`);
		}
	});
});
