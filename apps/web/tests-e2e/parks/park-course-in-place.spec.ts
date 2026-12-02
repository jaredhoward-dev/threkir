import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { USER_A } from '../fixtures/users';

/**
 * The park and course pages keep up with what they were asked for last.
 *
 * A link from one course to another (the notification bell's "month closed"
 * notice is one, and it sits in the layout on every page) is a client-side
 * navigation to the same route, which SvelteKit answers by reusing the page
 * component: a page that reads its park and course once in `onMount` kept
 * showing the course it opened on under the new course's address. The same
 * holds for the park page.
 *
 * The board reads once per kind, period and filter, and an answer can arrive
 * after a later one: the board must show the last filter's rows, never an
 * earlier filter's that came back late.
 *
 * Every row is planted (service role) under a unique slug at (37.6, -78.6),
 * which no seed row or other spec uses, and removed afterwards.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 37.6;
const LNG = -78.6;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARKS = [
	{ slug: `e2e-inplace-a-${TAG}`, name: `E2E In Place Park A ${TAG}` },
	{ slug: `e2e-inplace-b-${TAG}`, name: `E2E In Place Park B ${TAG}` },
] as const;
const COURSES = [
	{ park: 0, slug: 'one', name: `In Place One ${TAG}` },
	{ park: 0, slug: 'two', name: `In Place Two ${TAG}` },
	{ park: 1, slug: 'three', name: `In Place Three ${TAG}` },
] as const;

const parkIds: string[] = [];
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	for (const p of PARKS) {
		const park = await admin
			.from('parks')
			.insert({
				slug: p.slug,
				name: p.name,
				kind: 'park',
				agency: 'state',
				region_code: 'US-VA',
				country_code: 'US',
				timezone: 'America/New_York',
			})
			.select('id')
			.single();
		if (park.error) throw park.error;
		parkIds.push(park.data.id);
	}
	for (const [i, c] of COURSES.entries()) {
		const lng = LNG + i * 0.01;
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: LAT, lng },
					{ lat: LAT + 1000 / M_PER_DEG_LAT, lng },
				],
				distance_m: 1_000,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentIds.push(seg.data.id);
		const course = await admin.from('park_courses').insert({
			park_id: parkIds[c.park],
			global_segment_id: seg.data.id,
			slug: c.slug,
			course_shape: 'point_to_point',
			geometry_source: 'osm',
			checkpoints: [],
			laps: null,
		});
		if (course.error) throw course.error;
	}
	// One time on course one, the seeded runner's (a man): on the board for
	// every runner and for men, and on no board for women.
	const effort = await admin.from('global_segment_efforts').insert({
		global_segment_id: segmentIds[0],
		run_id: RUNNER_PUBLIC_RUN_ID,
		user_id: USER_A.id,
		time_seconds: 300,
		started_at: new Date().toISOString(),
		matched_by: 'gate',
	});
	if (effort.error) throw effort.error;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkIds.length) await admin.from('parks').delete().in('id', parkIds);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

/**
 * Follows a link to `href` from inside the page, as an in-app link does, and
 * proves it was a client-side navigation: a full load would reset the marker
 * and could not show the bug.
 */
async function followInApp(page: Page, href: string) {
	await page.evaluate((to) => {
		(window as unknown as { __inPlace: boolean }).__inPlace = true;
		const a = document.createElement('a');
		a.href = to;
		a.textContent = 'in place';
		a.dataset.testid = 'e2e-in-place-link';
		document.querySelector('.page')!.appendChild(a);
	}, href);
	await page.getByTestId('e2e-in-place-link').click();
	await expect(page).toHaveURL(new RegExp(`${href.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}$`));
	expect(await page.evaluate(() => (window as unknown as { __inPlace?: boolean }).__inPlace)).toBe(true);
}

test.describe('park pages navigated in place', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the course page shows the course a same-route link opened', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARKS[0].slug}/one`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[0].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-board').locator('li')).toHaveCount(1, { timeout: 15_000 });

		await followInApp(page, `/parks/us-va/${PARKS[1].slug}/three`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[2].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-course-back')).toContainText(PARKS[1].name);
		// Course three has no time: the board invites one rather than keeping
		// course one's row.
		await expect(page.getByTestId('park-board-invite')).toBeVisible();
		await expect(page.getByTestId('park-board')).toHaveCount(0);
	});

	test('the park page shows the park a same-route link opened', async ({ page }) => {
		await page.goto(`/parks/us-va/${PARKS[0].slug}`);
		await expect(page.getByRole('heading', { level: 1, name: PARKS[0].name })).toBeVisible({ timeout: 15_000 });

		await followInApp(page, `/parks/us-va/${PARKS[1].slug}`);
		await expect(page.getByRole('heading', { level: 1, name: PARKS[1].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.locator(`[data-course-slug="three"]`)).toHaveCount(1);
		await expect(page.locator(`[data-course-slug="one"]`)).toHaveCount(0);
	});

	test('a board answer that comes back after a later filter is dropped', async ({ page, mockRoute }) => {
		// Hold the first fastest-board read (every runner) until the women's
		// board has shown, so the earlier answer lands last.
		let releaseFirst!: () => void;
		const firstHeld = new Promise<void>((resolve) => (releaseFirst = resolve));
		let firstLanded!: () => void;
		const landed = new Promise<void>((resolve) => (firstLanded = resolve));
		let reads = 0;
		await mockRoute(page, /\/rest\/v1\/rpc\/global_segment_leaderboard\?/, async (route) => {
			reads += 1;
			if (reads === 1) {
				const response = await route.fetch();
				await firstHeld;
				await route.fulfill({ response });
				firstLanded();
				return;
			}
			await route.continue();
		});

		await page.goto(`/parks/us-va/${PARKS[0].slug}/one`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[0].name })).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-board-filters')).toBeVisible({ timeout: 15_000 });
		await page.getByTestId('park-board-filters').locator('select').first().selectOption({ label: 'Women' });
		await expect(page.getByTestId('park-board-empty')).toBeVisible({ timeout: 15_000 });

		releaseFirst();
		await landed;
		// The held answer (one row, every runner) has landed; the board still
		// reads as the women's board.
		await page.waitForTimeout(250);
		await expect(page.getByTestId('park-board-empty')).toBeVisible();
		await expect(page.getByTestId('park-board')).toHaveCount(0);
	});

	test('the canonical names the share page in lower case, whatever case the address has', async ({ page }) => {
		await page.goto(`/parks/US-VA/${PARKS[0].slug}/one`);
		await expect(page.getByRole('heading', { level: 1, name: COURSES[0].name })).toBeVisible({ timeout: 15_000 });
		// The dev server's hydration can leave the server's tag beside the
		// client's; the last is the one the page keeps current.
		await expect(page.locator('link[rel="canonical"]').last()).toHaveAttribute(
			'href',
			new RegExp(`/share/course/us-va/${PARKS[0].slug}/one$`),
		);
	});
});

