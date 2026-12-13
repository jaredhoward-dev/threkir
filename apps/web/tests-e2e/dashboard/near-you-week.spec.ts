import type { Browser, BrowserContext, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { browserDate, browserDayAt } from '../fixtures/dates';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { EXPLORE_MAP_VIEW_KEY } from '../../src/lib/routes/map_view_memory';

/**
 * The one "This week near you" row on an established runner's Home (#1596).
 *
 * It reads `happening_near` around a place the web already knows and shows
 * the single event or race in the next seven days, or nothing at all: no
 * heading, no skeleton, no error. A runner with no runs gets the full Near
 * you section instead and never this row.
 */

const RICHMOND_VIEW = '37.5407,-77.436,11';
const RICHMOND_RUN_CLUB = 'c1111111-0000-0000-0000-000000000001';
const HAPPENING_NEAR = /\/rest\/v1\/rpc\/happening_near(\?|$)/;

function nearRow(kind: string, id: string, extra: Record<string, unknown> = {}) {
	return {
		kind,
		id,
		name: `E2E ${kind}`,
		lat: 37.54,
		lng: -77.43,
		distance_m: 1200,
		starts_at: null,
		details: {},
		search_radius_m: 50000,
		widened: false,
		fallback: false,
		...extra,
	};
}

async function home(
	browser: Browser,
	storageStatePath: string,
	rememberedMapView: string | null
): Promise<{ ctx: BrowserContext; page: Page }> {
	const ctx = await browser.newContext({ storageState: storageStatePath });
	await acceptCookieConsent(ctx);
	if (rememberedMapView) {
		await setStorageOnLoad(ctx, { local: { [EXPLORE_MAP_VIEW_KEY]: rememberedMapView } });
	}
	await ctx.addInitScript(() => {
		const w = window as unknown as { __locationAsks: number };
		w.__locationAsks = 0;
		const geo = navigator.geolocation;
		const current = geo.getCurrentPosition.bind(geo);
		geo.getCurrentPosition = (...args) => {
			w.__locationAsks += 1;
			current(...args);
		};
	});
	return { ctx, page: await ctx.newPage() };
}

function locationAsks(page: Page): Promise<number> {
	return page.evaluate(() => (window as unknown as { __locationAsks: number }).__locationAsks);
}

test.describe('This week near you on an established Home', () => {
	let eventId: string | null = null;

	test.beforeAll(async () => {
		eventId = await insertEvent({
			club_id: RICHMOND_RUN_CLUB,
			author_id: USER_A.id,
			title: `E2E This Week Run ${Date.now()}`,
			starts_at: browserDayAt(3, 9),
			timezone: 'UTC',
		});
	});

	test.afterAll(async () => {
		if (eventId) await deleteEvent(eventId);
	});

	test('shows one dated row under the progress summary, linking to a page that resolves', async ({
		browser,
	}) => {
		const { ctx, page } = await home(browser, USER_A.storageStatePath, RICHMOND_VIEW);
		try {
			await page.goto('/dashboard');
			const section = page.getByTestId('near-you-week');
			await expect(section).toBeVisible({ timeout: 15_000 });
			await expect(section.getByRole('heading', { level: 2, name: 'This week near you' })).toBeVisible();
			await expect(page.getByTestId('near-you-week-row')).toHaveCount(1);
			await expect(page.getByTestId('near-you')).toHaveCount(0);
			await expect(page.getByTestId('dash-first-run')).toHaveCount(0);
			expect(await locationAsks(page)).toBe(0);

			const below = await page.evaluate(() => {
				const own = document.querySelector('[data-testid="today-progress-summary"]');
				const week = document.querySelector('[data-testid="near-you-week"]');
				return !!own && !!week && !!(own.compareDocumentPosition(week) & Node.DOCUMENT_POSITION_FOLLOWING);
			});
			expect(below).toBe(true);

			const href = await page.getByTestId('near-you-week-row').locator('a').getAttribute('href');
			expect(href).toMatch(/^\/(clubs\/[^/]+\/events|races)\//);
			const response = await page.goto(href ?? '/');
			expect(response?.status(), href ?? '').toBeLessThan(400);
			await expect(page.locator('#main-content')).toBeVisible();
			await expect(page.getByRole('heading', { name: /not found/i })).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('picks the soonest dated item out of a mixed read', async ({ browser, mockRoute }) => {
		const { ctx, page } = await home(browser, USER_A.storageStatePath, RICHMOND_VIEW);
		try {
			await mockRoute(page, HAPPENING_NEAR, (route) =>
				route.fulfill({
					status: 200,
					contentType: 'application/json',
					body: JSON.stringify([
						nearRow('event', 'e2e-later', {
							name: 'E2E Later Run',
							starts_at: browserDayAt(4, 9),
							details: { club_slug: 'richmond-run-club', timezone: 'UTC' },
						}),
						nearRow('club', 'e2e-club', { details: { slug: 'richmond-run-club' } }),
						nearRow('race', 'e2e-race', {
							name: 'E2E Sooner Race',
							distance_m: 30000,
							details: { race_date: browserDate(2) },
						}),
						nearRow('park_course', 'e2e-course'),
					]),
				})
			);
			await page.goto('/dashboard');
			const row = page.getByTestId('near-you-week-row');
			await expect(row).toBeVisible({ timeout: 15_000 });
			await expect(row).toContainText('E2E Sooner Race');
			await expect(row.locator('a')).toHaveAttribute('href', '/races/e2e-race');
		} finally {
			await ctx.close();
		}
	});

	test('renders nothing when the read holds nothing dated this week', async ({ browser, mockRoute }) => {
		const { ctx, page } = await home(browser, USER_A.storageStatePath, RICHMOND_VIEW);
		try {
			await mockRoute(page, HAPPENING_NEAR, (route) =>
				route.fulfill({
					status: 200,
					contentType: 'application/json',
					body: JSON.stringify([
						nearRow('event', 'e2e-next-week', {
							starts_at: browserDayAt(9, 9),
							details: { club_slug: 'richmond-run-club', timezone: 'UTC' },
						}),
						nearRow('club', 'e2e-club', { details: { slug: 'richmond-run-club' } }),
						nearRow('race', 'e2e-race', { details: { race_date: browserDate(30) } }),
						nearRow('park_course', 'e2e-course'),
						nearRow('route', 'e2e-route'),
					]),
				})
			);
			const read = page.waitForResponse(HAPPENING_NEAR);
			await page.goto('/dashboard');
			await read;
			await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-week')).toHaveCount(0);
			await expect(page.getByRole('heading', { name: 'This week near you' })).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('renders nothing when the read fails, and the rest of Home stands', async ({ browser, mockRoute }) => {
		const { ctx, page } = await home(browser, USER_A.storageStatePath, RICHMOND_VIEW);
		try {
			await mockRoute(page, HAPPENING_NEAR, (route) =>
				route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ code: 'XX000', message: 'e2e: happening_near down' }),
				})
			);
			const read = page.waitForResponse(HAPPENING_NEAR);
			await page.goto('/dashboard');
			await read;
			await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-week')).toHaveCount(0);
			await expect(page.getByTestId('near-you-error')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('with no known place it reads nothing, shows nothing and never asks for location', async ({
		browser,
	}) => {
		const { ctx, page } = await home(browser, USER_A.storageStatePath, null);
		try {
			let reads = 0;
			page.on('request', (request) => {
				if (HAPPENING_NEAR.test(request.url())) reads += 1;
			});
			await page.goto('/dashboard');
			await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
			await page.waitForLoadState('networkidle');
			await expect(page.getByTestId('near-you-week')).toHaveCount(0);
			expect(reads).toBe(0);
			expect(await locationAsks(page)).toBe(0);
		} finally {
			await ctx.close();
		}
	});
});

test.describe('This week near you is not for a runner with no runs', () => {
	let user: SagaUser;

	test.beforeAll(async () => {
		[user] = await createSagaUsers(1, { displayNames: ['Week Row Newcomer'] });
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	test('a runless runner gets the full section and no This week row', async ({ browser }) => {
		const { ctx, page } = await home(browser, user.storageStatePath, RICHMOND_VIEW);
		try {
			await page.goto('/dashboard');
			await expect(page.getByTestId('dash-first-run')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you')).toBeVisible();
			await expect(page.getByTestId('near-you-row').first()).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-week')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});
