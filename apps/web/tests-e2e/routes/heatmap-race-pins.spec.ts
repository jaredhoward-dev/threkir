import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { openExploreAt, settleOnFeature } from '../fixtures/heatmap';

/**
 * Upcoming verified races on Explore's Races layer (issue #1190 § 4,
 * `upcoming_races_in_bbox`, migration 20271125002408; the popular-routes
 * heatmap that first drew them opens Explore since issue #1558).
 *
 *   1. The layer is on in the popular-routes preset and counts the verified
 *      race; an unverified fan copy beside it never pins.
 *   2. Clicking the pin opens its card, whose Race page link opens
 *      /races/<id>.
 *   3. The Races switch in Filters hides the layer.
 *   4. The Official lens narrows the races to official organisers', so a
 *      provider-verified race drops out.
 *
 * The fixtures sit in central Finland, clear of every seeded route, club and
 * race.
 */

const TARGET: [number, number] = [25.0, 62.0];
const VERIFIED_ID = crypto.randomUUID();
const FAN_ID = crypto.randomUUID();

function isoDaysFromNow(days: number): string {
	return new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10);
}

test.describe.serial('Heatmap upcoming race pins (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeAll(async () => {
		const admin = getAdminClient();
		const { error } = await admin.from('race_listings').insert([
			{
				id: VERIFIED_ID,
				provider: 'runsignup',
				provider_race_id: `e2e-race-pin-${VERIFIED_ID}`,
				name: 'Lakeland Pin Half',
				race_date: isoDaysFromNow(40),
				distance_m: 21097,
				location_label: 'Lakeland',
				location_point: `SRID=4326;POINT(${TARGET[0]} ${TARGET[1]})`,
				is_verified: true,
			},
			{
				id: FAN_ID,
				provider: 'manual',
				name: 'Lakeland Pin Half (fan copy)',
				race_date: isoDaysFromNow(40),
				distance_m: 21097,
				location_label: 'Lakeland',
				location_point: `SRID=4326;POINT(${TARGET[0] + 0.05} ${TARGET[1]})`,
				is_verified: false,
			},
		]);
		expect(error, `fixture insert: ${error?.message ?? ''}`).toBeNull();
	});

	test.afterAll(async () => {
		await getAdminClient().from('race_listings').delete().in('id', [VERIFIED_ID, FAN_ID]);
	});

	const RACES = '/explore?show=races';

	test('the verified race pins and counts; the fan copy does not', async ({ page }) => {
		await page.goto('/routes/heatmap');
		await expect(page).toHaveURL(/\/explore\?show=routes%2Craces%2Cheat&clubs=1$/);
		await expect(page.getByTestId('explore-summary')).toContainText('Races', { timeout: 15_000 });

		await openExploreAt(page, RACES, TARGET, 11);
		await settleOnFeature(page, TARGET, 11, 'explore-races-pin', { single: true });
		const ids = await page.evaluate(() => {
			const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
			return (m?.querySourceFeatures('explore-races') ?? []).map((f: { properties?: { id?: string } }) => f.properties?.id);
		});
		expect(ids).toContain(VERIFIED_ID);
		expect(ids).not.toContain(FAN_ID);
		await expect(page.getByTestId(`explore-row-races-${FAN_ID}`)).toHaveCount(0);
		await expect(page.getByTestId('explore-count')).toHaveText('1 in view');
	});

	test('clicking the race pin opens its card, which links to the race', async ({ page }) => {
		await openExploreAt(page, RACES, TARGET, 11);
		const screen = await settleOnFeature(page, TARGET, 11, 'explore-races-pin', { single: true });
		await page.mouse.click(screen.x, screen.y);

		await expect(page.getByTestId('explore-card-title')).toHaveText('Lakeland Pin Half', { timeout: 5_000 });
		await expect(page.getByTestId('explore-card')).toContainText('Lakeland');
		const link = page.getByTestId('explore-card-open');
		await expect(link).toHaveAttribute('href', `/races/${VERIFIED_ID}`);
		await link.click();
		await page.waitForURL(new RegExp(`/races/${VERIFIED_ID}$`), { timeout: 10_000 });
	});

	test('the Races switch hides the layer; the Official lens drops a non-official race', async ({ page }) => {
		await openExploreAt(page, '/explore?show=routes%2Craces', TARGET, 11);
		const visibility = () =>
			page.evaluate(() => {
				const m = (window as unknown as { __exploreMap?: any }).__exploreMap;
				return m?.getLayoutProperty('explore-races-pin', 'visibility') ?? 'visible';
			});
		await expect(page.getByTestId(`explore-row-races-${VERIFIED_ID}`)).toHaveCount(1, { timeout: 15_000 });
		await page.getByTestId('explore-filters-toggle').click();
		const toggle = page.getByTestId('explore-layer-races');
		await toggle.uncheck();
		await expect.poll(visibility).toBe('none');
		await toggle.check();
		await expect.poll(visibility).toBe('visible');

		await page.getByTestId('explore-filter-lens').selectOption('official');
		await expect(page).toHaveURL(/route_lens=official/);
		await page.getByTestId('explore-filters-done').click();
		await expect(page.getByTestId(`explore-row-races-${VERIFIED_ID}`)).toHaveCount(0, { timeout: 15_000 });
	});
});
