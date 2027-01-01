import type { Page, Request } from '@playwright/test';

import { expireSignIn, signInReturns } from '../fixtures/expired-sign-in';
import { getAdminClient } from '../fixtures/local-supabase';
import { insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The pages a visitor may open, opened by a runner whose stored sign-in has
 * expired and cannot be refreshed: the public parts show, the runner's own say
 * they could not be loaded instead of reading as none, and they come back by
 * themselves. Each is opened by its address and inside a running app, which
 * read the failure in different places.
 *
 * Every token request is answered here, so the shared user's refresh token is
 * never rotated.
 */

const SAVED = "Your sign-in is still saved on this browser";
const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const parkSlug = `e2e-unread-${tag}`;
const parkName = `E2E Unread Park ${tag}`;
const parkPath = `/parks/us-wv/${parkSlug}`;
const coursePath = `${parkPath}/loop`;
const listPath = `/parks?view=list&q=${encodeURIComponent(parkName)}`;
const fuelPath = '/nutrition/fuel?duration=3600';
let parkId: string | null = null;
let segmentId: string | null = null;
let runId: string | null = null;
let notificationId: string | null = null;
const startedAt = new Date().toISOString();

const parts = (page: Page) => page.getByTestId('sign-in-unread-parts');

function asVisitor(request: Request): boolean {
	const { apikey, authorization } = request.headers();
	return !authorization || authorization === `Bearer ${apikey}`;
}

test.beforeAll(async () => {
	const admin = getAdminClient();
	const seg = await admin
		.from('global_segments')
		.insert({
			name: `E2E unread loop ${tag}`,
			waypoints: [
				{ lat: 37.46, lng: -78.14 },
				{ lat: 37.469, lng: -78.14 },
			],
			distance_m: 1000,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (seg.error) throw seg.error;
	segmentId = seg.data.id;
	const park = await admin
		.from('parks')
		.insert({
			slug: parkSlug,
			name: parkName,
			agency: 'other',
			kind: 'trail',
			region_code: 'US-WV',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	const course = await admin.from('park_courses').insert({
		park_id: park.data.id,
		global_segment_id: seg.data.id,
		slug: 'loop',
		course_shape: 'loop',
		geometry_source: 'osm',
	});
	if (course.error) throw course.error;
	const ranAt = new Date(Date.now() - 60 * 60 * 1000).toISOString();
	runId = await insertRun({
		user_id: USER_A.id,
		started_at: ranAt,
		duration_s: 900,
		distance_m: 1000,
		is_public: true,
	});
	const effort = await admin.from('global_segment_efforts').insert({
		global_segment_id: seg.data.id,
		run_id: runId,
		user_id: USER_A.id,
		time_seconds: 840,
		started_at: ranAt,
	});
	if (effort.error) throw effort.error;
	const note = await admin
		.from('notifications')
		.insert({ user_id: USER_A.id, kind: 'kudos', actor_id: USER_A.id, run_id: runId })
		.select('id')
		.single();
	if (note.error) throw note.error;
	notificationId = note.data.id;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (notificationId) await admin.from('notifications').delete().eq('id', notificationId).then(() => {}, () => {});
	if (runId) await admin.from('runs').delete().eq('id', runId).then(() => {}, () => {});
	await admin
		.from('achievements')
		.delete()
		.eq('user_id', USER_A.id)
		.in('badge_key', ['park_courses', 'park_complete', 'park_passport', 'park_months'])
		.gte('earned_at', startedAt)
		.then(() => {}, () => {});
	if (parkId) await admin.from('parks').delete().eq('id', parkId).then(() => {}, () => {});
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId).then(() => {}, () => {});
});

test.describe('a page open to visitors, with a sign-in that cannot be refreshed', () => {
	test.use({ storageState: USER_A.storageStatePath });
	// supabase-js retries an unreachable server for up to 30 s before giving up.
	test.setTimeout(150_000);

	test.beforeEach(async ({ page, mockRoute }) => {
		await mockRoute(page, '**/auth/v1/token**', (route) =>
			route.fulfill({ status: 503, contentType: 'application/json', body: '{}' })
		);
	});

	/** Opens the app signed in, then loses the sign-in under it. */
	async function openApp(page: Page): Promise<string> {
		await page.goto('/social');
		await expect(page.locator('nav.sidebar')).toBeVisible({ timeout: 20_000 });
		await expect(page.locator('.bell-wrap .badge')).toBeVisible({ timeout: 20_000 });
		return expireSignIn(page.context());
	}

	/** Follows a link, as the app's own do, so the page is not loaded again. */
	async function follow(page: Page, href: string) {
		await page.evaluate((to) => {
			(window as unknown as { __stayed: boolean }).__stayed = true;
			const a = document.createElement('a');
			a.href = to;
			document.body.append(a);
			a.click();
			a.remove();
		}, href);
	}

	const stayed = (page: Page) =>
		page.evaluate(() => (window as unknown as { __stayed?: boolean }).__stayed === true);

	async function says(page: Page, missing: string) {
		await expect(parts(page)).toContainText(missing, { timeout: 60_000 });
		await expect(parts(page)).toContainText(SAVED);
		await expect(parts(page).getByRole('button', { name: 'Try again' })).toBeVisible();
		await expect(parts(page).getByRole('link', { name: 'Sign In' })).toHaveAttribute('href', /^\/login\?return_to=/);
	}

	async function comesBack(page: Page, signIn: string) {
		await page.evaluate(() => ((window as unknown as { __stayed: boolean }).__stayed = true));
		await signInReturns(page, signIn);
		await expect(parts(page)).toHaveCount(0, { timeout: 30_000 });
		await expect(page.locator('nav.sidebar')).toBeVisible();
		expect(await stayed(page)).toBe(true);
	}

	// Nothing of the runner's own is asked for here, so this holds what the page
	// says. That a request is held is for the case in an open app.
	test('the parks list, by its address, says so', async ({ page, context }) => {
		const signIn = await expireSignIn(context);
		await page.goto(listPath);
		const card = page.getByTestId('park-card').filter({ hasText: parkName });
		await expect(card).toBeVisible({ timeout: 60_000 });
		await says(page, "Couldn't load your progress.");
		await comesBack(page, signIn);
		await expect(card.getByTestId('park-card-done')).toHaveCount(1);
	});

	test('the parks list, in an open app, keeps the unread badge', async ({ page }) => {
		const signIn = await openApp(page);
		const badge = page.locator('.bell-wrap .badge');
		const unread = await badge.innerText();
		await follow(page, listPath);
		const card = page.getByTestId('park-card').filter({ hasText: parkName });
		await expect(card).toBeVisible({ timeout: 60_000 });
		const counted = page.waitForEvent('console', {
			predicate: (msg) => msg.text().includes('notification refresh failed'),
			timeout: 60_000,
		});
		await page.evaluate(() => window.dispatchEvent(new Event('focus')));
		await counted;
		await expect(badge).toHaveText(unread);
		await says(page, "Couldn't load your progress.");
		await comesBack(page, signIn);
		await expect(card.getByTestId('park-card-done')).toHaveCount(1);
	});

	test('a park page', async ({ page, context }) => {
		const signIn = await expireSignIn(context);
		await page.goto(parkPath);
		await expect(page.getByTestId('park-course-card')).toBeVisible({ timeout: 60_000 });
		await says(page, "Couldn't load this season's fastest times.");
		await comesBack(page, signIn);
		await expect(page.getByTestId('park-course-record')).toBeVisible();

		await expireSignIn(context);
		await follow(page, listPath);
		await expect(page.getByTestId('park-card').filter({ hasText: parkName })).toBeVisible({ timeout: 60_000 });
		await follow(page, parkPath);
		await says(page, "Couldn't load this season's fastest times.");
		await expect(page.getByTestId('park-records-failed')).toHaveCount(0);
		await comesBack(page, signIn);
		await expect(page.getByTestId('park-course-record')).toBeVisible();
	});

	test('a course page', async ({ page, context }) => {
		const signIn = await expireSignIn(context);
		await page.goto(coursePath);
		const board = page.getByTestId('park-board-section');
		await expect(board).toBeVisible({ timeout: 60_000 });
		await board.scrollIntoViewIfNeeded();
		await says(page, "Couldn't load this board.");
		await expect(page.getByText("Sign in to see this course's boards.")).toHaveCount(0);
		await comesBack(page, signIn);
		await expect(page.getByTestId('park-board').locator('li')).toHaveCount(1);

		await expireSignIn(context);
		await follow(page, listPath);
		await expect(page.getByTestId('park-card').filter({ hasText: parkName })).toBeVisible({ timeout: 60_000 });
		await follow(page, coursePath);
		await says(page, "Couldn't load this board.");
		await board.scrollIntoViewIfNeeded();
		await comesBack(page, signIn);
		await expect(page.getByTestId('park-board').locator('li')).toHaveCount(1);
	});

	test('Explore, by its address', async ({ page, context }) => {
		const signIn = await expireSignIn(context);
		await page.goto('/explore?show=parks');
		await expect(page.getByTestId('explore-sheet')).toBeVisible({ timeout: 60_000 });
		const note = page.getByTestId('explore-note');
		await expect(note).toContainText("Couldn't load your progress.", { timeout: 60_000 });
		await expect(note).toContainText(SAVED);
		await expect(note.getByRole('button', { name: 'Try again' })).toBeVisible();
		await page.evaluate(() => ((window as unknown as { __stayed: boolean }).__stayed = true));
		await signInReturns(page, signIn);
		await expect(page.locator('nav.sidebar')).toBeVisible({ timeout: 30_000 });
		await expect(note).toHaveCount(0);
		expect(await stayed(page)).toBe(true);
	});

	test('Explore, in an open app, never says there are no runs', async ({ page }) => {
		const signIn = await openApp(page);
		await follow(page, '/explore?show=heat&heat=mine');
		const note = page.getByTestId('explore-note');
		await expect(note).toBeVisible({ timeout: 60_000 });
		await expect(note).toContainText("Couldn't load your heatmap. Your sign-in is still saved", { timeout: 60_000 });
		await signInReturns(page, signIn);
		await expect(note).not.toContainText("Couldn't load your heatmap", { timeout: 30_000 });
		expect(await stayed(page)).toBe(true);
	});

	test('while the sign-in is still being checked, nothing is said about the runner', async ({ page, context, mockRoute }) => {
		// Never answered, so the check lasts as long as the case does.
		await mockRoute(page, '**/auth/v1/token**', () => {});
		await expireSignIn(context);

		await page.goto(fuelPath);
		await expect(page.getByTestId('fuel-totals-loading')).toBeVisible({ timeout: 20_000 });
		await expect(page.getByTestId('fuel-carbs-source')).toHaveText('Loading…');
		await expect(page.getByTestId('fuel-fluid-source')).toHaveText('Loading…');
		await expect(page.getByTestId('fuel-carbs-rate')).toHaveValue('');
		await expect(page.getByTestId('fuel-weight-hint')).toHaveText('Loading…');
		await expect(page.getByTestId('fuel-totals')).toHaveCount(0);

		await page.goto(coursePath);
		await expect(page.getByRole('link', { name: 'Back' })).toBeVisible({ timeout: 20_000 });
		// Past the 3 s a page waits before it opens as a visitor's.
		await page.waitForTimeout(4_000);
		await expect(page.getByText("Sign in to see this course's boards.")).toHaveCount(0);

		await page.goto('/explore?show=heat&heat=mine');
		await expect(page.getByTestId('explore-note')).toContainText('Loading your runs', { timeout: 20_000 });

		await page.goto('/recap/2026');
		await expect(page.getByText('Loading your year…')).toBeVisible({ timeout: 20_000 });
		await page.waitForTimeout(4_000);
		await expect(page.getByText('Sign in to see your year in running.')).toHaveCount(0);
	});

	test('a recap, of a year and of a month, never says there are no runs', async ({ page, context }) => {
		const now = new Date(startedAt);
		const year = `/recap/${now.getUTCFullYear()}`;
		const paths = [year, `${year}/${now.getUTCMonth() + 1}`];
		for (const path of paths) {
			const signIn = await expireSignIn(context);
			await page.goto(path);
			await says(page, "Couldn't load your runs.");
			await expect(page.getByText('Sign in to see your year in running.')).toHaveCount(0);
			await comesBack(page, signIn);
			await expect(page.getByRole('button', { name: 'Publish & copy link' })).toBeVisible({ timeout: 20_000 });
		}
		for (const path of paths) {
			const signIn = await expireSignIn(context);
			await follow(page, listPath);
			await expect(page.getByTestId('park-card').filter({ hasText: parkName })).toBeVisible({ timeout: 60_000 });
			await follow(page, path);
			await says(page, "Couldn't load your runs.");
			await expect(page.getByText(/^No runs in/)).toHaveCount(0);
			await comesBack(page, signIn);
			await expect(page.getByRole('button', { name: 'Publish & copy link' })).toBeVisible({ timeout: 20_000 });
		}
	});

	test('the fuelling plan', async ({ page, context, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/user_settings?**', (route) =>
			route.request().method() !== 'GET' || asVisitor(route.request())
				? route.fallback()
				: route.fulfill({ json: { prefs: { carbs_per_hour: 75, fluid_per_hour: 650 } } })
		);
		const signIn = await expireSignIn(context);
		await page.goto(fuelPath);
		await expect(page.getByTestId('fuel-total-carbs')).toHaveText('60 g', { timeout: 60_000 });
		await says(page, "Couldn't load your saved rates, so the app defaults are used.");
		await expect(page.getByTestId('fuel-weight-hint')).toContainText("Couldn't load your body metrics.");
		await comesBack(page, signIn);
		await expect(page.getByTestId('fuel-total-carbs')).toHaveText('75 g');
		await expect(page.getByTestId('fuel-carbs-source')).toHaveText('From your settings');
	});
});

test.describe('a real visitor', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('waits for no check, even with the sign-in server out of reach', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/auth/v1/**', () => {}, { neverFires: 'a visitor has no sign-in to check' });
		await page.addInitScript(() => {
			const seen = ((window as unknown as { __waited: string[] }).__waited = []) as string[];
			const look = () => {
				for (const id of ['fuel-totals-loading', 'fuel-carbs-source', 'fuel-weight-hint', 'park-board-section']) {
					const text = document.querySelector(`[data-testid="${id}"]`)?.textContent ?? '';
					if (text.includes('Loading…')) seen.push(id);
				}
			};
			new MutationObserver(look).observe(document, { childList: true, subtree: true, characterData: true });
		});
		const waited = () => page.evaluate(() => (window as unknown as { __waited: string[] }).__waited);
		await page.goto(fuelPath);
		await expect(page.getByTestId('fuel-total-carbs')).toHaveText('60 g');
		await expect(page.getByTestId('fuel-weight-hint')).toContainText('add your weight');
		expect(await waited()).toEqual([]);
		await page.goto(coursePath);
		await expect(page.getByTestId('park-course-sign-in')).toBeVisible({ timeout: 20_000 });
		expect(await waited()).toEqual([]);
	});

	test('sees no word about a sign-in, and is asked to sign in for the boards', async ({ page }) => {
		await page.goto(listPath);
		await expect(page.getByTestId('park-card').filter({ hasText: parkName })).toBeVisible({ timeout: 20_000 });
		await expect(parts(page)).toHaveCount(0);
		await page.goto(parkPath);
		await expect(page.getByTestId('park-course-card')).toBeVisible({ timeout: 20_000 });
		await expect(parts(page)).toHaveCount(0);
		await page.goto(coursePath);
		await expect(page.getByTestId('park-course-sign-in')).toBeVisible({ timeout: 20_000 });
		await expect(parts(page)).toHaveCount(0);
		await page.goto('/explore?show=parks');
		await expect(page.getByTestId('explore-sheet')).toBeVisible({ timeout: 20_000 });
		await expect(page.getByTestId('explore-note')).toHaveCount(0);
		await page.goto(fuelPath);
		await expect(page.getByTestId('fuel-total-carbs')).toHaveText('60 g');
		await expect(parts(page)).toHaveCount(0);
	});
});

test.describe('one read of several refused', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const refused = { status: 504, json: { code: 'sign_in_unread', message: 'The stored sign-in could not be refreshed' } };

	test('a park page names the month\'s runners alone', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/park_course_month_runners**', (route) => route.fulfill(refused));
		await page.goto(parkPath);
		await expect(parts(page)).toContainText("Couldn't load how many ran each course this month.", { timeout: 20_000 });
		await expect(parts(page)).not.toContainText('fastest times');
		await expect(page.getByTestId('park-course-record')).toBeVisible();
	});

	test('Explore names the saved routes alone', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/saved_routes?**', (route) => route.fulfill(refused));
		await page.goto('/explore?show=routes,parks');
		const note = page.getByTestId('explore-note');
		await expect(note).toContainText("Couldn't load your routes.", { timeout: 20_000 });
		await expect(note).not.toContainText("Couldn't load your progress.");
	});
});

test.describe('park ticks that fail for another reason', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the parks list and the Explore list say so, and Retry brings them', async ({ page, mockRoute }) => {
		let down = true;
		await mockRoute(page, '**/rest/v1/rpc/park_ticks**', (route) =>
			down ? route.fulfill({ status: 500, json: { code: 'XX000', message: 'down' } }) : route.fallback()
		);
		await page.goto(listPath);
		const failed = page.getByTestId('parks-ticks-failed');
		await expect(failed).toContainText("Couldn't load your progress.", { timeout: 20_000 });
		await expect(parts(page)).toHaveCount(0);
		down = false;
		await failed.getByRole('button', { name: 'Retry' }).click();
		await expect(failed).toHaveCount(0);
		const card = page.getByTestId('park-card').filter({ hasText: parkName });
		await expect(card.getByTestId('park-card-done')).toHaveCount(1);

		down = true;
		await page.goto('/explore?show=parks&view=list');
		const listed = page.getByTestId('explore-ticks-failed');
		await expect(listed).toContainText("Couldn't load your progress.", { timeout: 20_000 });
		await expect(page.getByTestId('explore-note')).toHaveCount(0);
		down = false;
		await listed.getByRole('button', { name: 'Try again' }).click();
		await expect(listed).toHaveCount(0);
	});
});
