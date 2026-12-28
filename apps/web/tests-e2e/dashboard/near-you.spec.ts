import type { Browser, BrowserContext, Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { browserDayAt } from '../fixtures/dates';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { EXPLORE_MAP_VIEW_KEY } from '../../src/lib/routes/map_view_memory';

/**
 * The Near you section on a new runner's Home (#1596).
 *
 * The section reads `happening_near` around a position the runner hands over
 * by pressing a button; nothing is asked of the browser before that press and
 * nothing is stored. Richmond is where seed.sql puts a public club, an open
 * park course and its route, so a position there has rows without this spec
 * planting any place of its own.
 */

const RICHMOND = { latitude: 37.5407, longitude: -77.436 };
const SOUTH_PACIFIC = { latitude: -45, longitude: -125 };
const RICHMOND_RUN_CLUB = 'c1111111-0000-0000-0000-000000000001';
const KIND_ORDER = ['event', 'club', 'race', 'park_course', 'route'];

async function firstRunHome(
	browser: Browser,
	user: SagaUser,
	position: { latitude: number; longitude: number },
	rememberedMapView?: string
): Promise<{ ctx: BrowserContext; page: Page }> {
	const ctx = await browser.newContext({
		storageState: user.storageStatePath,
		geolocation: position,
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
	await page.goto('/dashboard');
	await expect(page.getByTestId('dash-first-run')).toBeVisible({ timeout: 15_000 });
	return { ctx, page };
}

function locationAsks(page: Page): Promise<number> {
	return page.evaluate(() => (window as unknown as { __locationAsks: number }).__locationAsks);
}

test.describe('Near you on the first-run Home', () => {
	let user: SagaUser;
	let eventId: string | null = null;

	test.beforeAll(async () => {
		[user] = await createSagaUsers(1, { displayNames: ['Near You Runner'] });
		eventId = await insertEvent({
			club_id: RICHMOND_RUN_CLUB,
			author_id: USER_A.id,
			title: `E2E Near You Run ${Date.now()}`,
			starts_at: browserDayAt(3, 9),
		});
	});

	test.afterAll(async () => {
		if (eventId) await deleteEvent(eventId);
		if (user) await deleteSagaUsers([user]);
	});

	test('asks before locating, then lists what is near in kind order with links that resolve', async ({
		browser,
	}) => {
		const { ctx, page } = await firstRunHome(browser, user, RICHMOND);
		try {
			const section = page.getByTestId('near-you');
			await expect(section).toBeVisible();
			await expect(section.getByRole('heading', { level: 2, name: 'Near you' })).toBeVisible();
			await expect(section.getByRole('link', { name: 'See the map' })).toHaveAttribute(
				'href',
				'/explore'
			);
			await expect(page.getByTestId('near-you-ask')).toBeVisible();
			await expect(page.getByTestId('near-you-type-place')).toBeVisible();
			await expect(page.getByTestId('near-you-row')).toHaveCount(0);
			expect(await locationAsks(page)).toBe(0);

			await ctx.grantPermissions(['geolocation']);
			await page.getByTestId('near-you-use-location').click();

			const rows = page.getByTestId('near-you-row');
			await expect(rows.first()).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-ask')).toHaveCount(0);
			await expect(page.getByTestId('near-you-fallback')).toHaveCount(0);
			await expect(section.getByRole('button', { name: 'Change' })).toBeFocused();
			expect(await locationAsks(page)).toBeGreaterThan(0);

			const kinds = await rows.evaluateAll((els) =>
				els.map((el) => el.getAttribute('data-kind') ?? '')
			);
			expect(kinds.length).toBeLessThanOrEqual(5);
			const firsts = [...new Set(kinds)];
			expect(firsts).toEqual(KIND_ORDER.filter((kind) => firsts.includes(kind)));
			expect(kinds).toEqual(expect.arrayContaining(['event', 'club', 'park_course']));

			const hrefs = await rows.evaluateAll((els) => els.map((el) => el.querySelector('a')?.getAttribute('href') ?? ''));
			for (const href of hrefs) {
				expect(href).toMatch(/^\//);
				const response = await page.goto(href);
				expect(response?.status(), href).toBeLessThan(400);
				await expect(page.locator('#main-content')).toBeVisible();
				await expect(page.getByRole('heading', { name: /not found/i }), href).toHaveCount(0);
			}
		} finally {
			await ctx.close();
		}
	});

	test('a remembered Explore map view lists rows with no ask card and no location call', async ({
		browser,
	}) => {
		const { ctx, page } = await firstRunHome(
			browser,
			user,
			SOUTH_PACIFIC,
			`${RICHMOND.latitude},${RICHMOND.longitude},11`
		);
		try {
			const rows = page.getByTestId('near-you-row');
			await expect(rows.first()).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-ask')).toHaveCount(0);
			await expect(page.getByTestId('near-you-fallback')).toHaveCount(0);
			expect(await locationAsks(page)).toBe(0);

			const parkCourse = page.locator('[data-testid="near-you-row"][data-kind="park_course"] a').first();
			await expect(parkCourse).toBeVisible();
			expect(await parkCourse.getAttribute('href')).toMatch(/^\/parks\/us-va\//);
		} finally {
			await ctx.close();
		}
	});

	test('a position with nothing within 200 km shows the fallback, not an empty list', async ({
		browser,
	}) => {
		const { ctx, page } = await firstRunHome(browser, user, SOUTH_PACIFIC);
		try {
			await expect(page.getByTestId('near-you-ask')).toBeVisible();
			await ctx.grantPermissions(['geolocation']);
			await page.getByTestId('near-you-use-location').click();

			await expect(page.getByTestId('near-you-fallback')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-row')).toHaveCount(0);
			await expect(page.getByTestId('near-you-error')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('a position that never comes says so and leaves both ways in', async ({ browser }) => {
		const { ctx, page } = await firstRunHome(browser, user, RICHMOND);
		try {
			await page.evaluate(() => {
				navigator.geolocation.getCurrentPosition = (_ok, fail) =>
					fail?.({ code: 3, PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3, message: 'late' } as GeolocationPositionError);
			});
			await page.getByTestId('near-you-use-location').click();
			await expect(page.getByTestId('near-you-place-error')).toHaveText(
				"Couldn't find your location. Try again outdoors or in a moment."
			);
			await expect(page.getByTestId('near-you-use-location')).toBeEnabled();
			await expect(page.getByTestId('near-you-type-place')).toBeVisible();
		} finally {
			await ctx.close();
		}
	});

	test('a failed read shows Retry, Retry recovers, and the rest of Home still renders', async ({
		browser,
		mockRoute,
	}) => {
		const { ctx, page } = await firstRunHome(browser, user, RICHMOND);
		try {
			let failing = true;
			await mockRoute(page, /\/rest\/v1\/rpc\/happening_near(\?|$)/, (route) =>
				failing
					? route.fulfill({
							status: 500,
							contentType: 'application/json',
							body: JSON.stringify({ code: 'XX000', message: 'e2e: happening_near down' }),
						})
					: route.fallback()
			);

			await ctx.grantPermissions(['geolocation']);
			await page.getByTestId('near-you-use-location').click();

			await expect(page.getByTestId('near-you-error')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-row')).toHaveCount(0);
			await expect(page.getByTestId('dash-first-run')).toBeVisible();
			await expect(page.getByTestId('dash-first-run-log')).toHaveAttribute('href', '/runs/new');

			failing = false;
			await page.getByTestId('near-you-retry').click();

			await expect(page.getByTestId('near-you-row').first()).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you-error')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});

test.describe('Near you is for a runner with no runs', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a runner with runs does not get the section on Home', async ({ page }) => {
		await page.goto('/dashboard');
		await expect(page.getByTestId('today-progress-summary')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('dash-first-run')).toHaveCount(0);
		await expect(page.getByTestId('near-you')).toHaveCount(0);
	});
});
