import { readFileSync } from 'node:fs';

import { readRow } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRoute, insertRouteMarker } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';
import { openRouteActions } from '../fixtures/route-actions';

/**
 * /routes/[id] — Reverse (decisions § 3015): the line, the climb, the markers
 * and their times turn together, the direction lives in the URL, and the saved
 * route is never touched.
 */

/** About 1.1 km due north, ending 80 m up. */
const LINE = [
	{ lat: 10, lng: 20, ele: 20 },
	{ lat: 10.005, lng: 20, ele: 60 },
	{ lat: 10.01, lng: 20, ele: 100 },
];

/**
 * Both units of each figure: `preferred_unit` is one setting shared by every
 * spec signed in as this user, and what is under test is which figure is shown.
 */
const CLIMB_SAVED = /^(110 m|361 ft)$/;
const CLIMB_REVERSED = /^(30 m|98 ft)$/;
const GATE_REVERSED = /^(89[01] m|97[345] yd)$/;

test.describe('/routes/[id] — Reverse', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let routeId: string;

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
		const { data, error } = await getAdminClient()
			.from('routes')
			.insert({
				user_id: USER_A.id,
				name: `Reverse ${Date.now()}`,
				waypoints: LINE,
				distance_m: 1_112,
				elevation_m: 110,
				is_public: false,
			})
			.select('id')
			.single();
		if (error || !data) throw new Error(`route insert failed: ${error?.message}`);
		routeId = data.id as string;
		await insertRouteMarker({
			route_id: routeId,
			user_id: USER_A.id,
			kind: 'cutoff',
			label: 'Gate',
			lat: 10.002,
			lng: 20,
			meta: { cutoff_elapsed_s: 5400 },
		});
		await insertRouteMarker({
			route_id: routeId,
			user_id: USER_A.id,
			kind: 'cutoff',
			label: 'Park shuts',
			lat: 10.008,
			lng: 20,
			meta: { cutoff_clock: '18:00' },
		});
	});

	test.afterEach(async () => {
		await deleteRoute(routeId);
	});

	test('turns the climb, the markers and the export, and leaves the saved route alone', async ({
		page,
	}) => {
		await page.goto(`/routes/${routeId}`);
		const direction = page.getByTestId('route-direction');
		const rows = page.locator('.markers-list .marker-row');
		await expect(direction).toContainText('Starts at the green pin');
		await expect(page.getByTestId('route-key-gain')).toHaveText(CLIMB_SAVED);
		await expect(rows.locator('.marker-label')).toHaveText(['Gate', 'Park shuts']);
		await expect(rows.nth(0)).toContainText('1:30:00');
		await expect(rows.nth(0).getByRole('button', { name: 'Edit' })).toBeVisible();

		await page.getByTestId('route-reverse').click();

		await expect(page).toHaveURL(/[?&]dir=reverse/);
		await expect(direction).toContainText('Shown in reverse');
		await expect(page.getByTestId('route-key-gain')).toHaveText(CLIMB_REVERSED);
		await expect(rows.locator('.marker-label')).toHaveText(['Park shuts', 'Gate']);
		await expect(rows.nth(0)).toContainText('18:00');
		await expect(rows.nth(1).locator('.marker-kind')).toHaveText('Cut-off');
		await expect(rows.nth(1).locator('.marker-dist')).toHaveText(GATE_REVERSED);
		await expect(rows.nth(1)).not.toContainText('1:30:00');
		await expect(rows.nth(0).getByRole('button', { name: 'Edit' })).toHaveCount(0);
		await expect(page.getByTestId('markers-reversed-note')).toContainText('are left out');

		const downloading = page.waitForEvent('download');
		await openRouteActions(page);
		await page.getByTestId('route-export-gpx').click();
		const gpx = readFileSync(await (await downloading).path(), 'utf8');
		expect([...gpx.matchAll(/<trkpt lat="([\d.]+)"/g)].map((m) => m[1])).toEqual([
			'10.01',
			'10.005',
			'10',
		]);

		const row = await readRow(
			'route by id',
			getAdminClient().from('routes').select('waypoints, elevation_m').eq('id', routeId).single(),
		);
		expect((row.waypoints as { lat: number }[]).map((p) => p.lat)).toEqual([10, 10.005, 10.01]);
		expect(Number(row.elevation_m)).toBe(110);

		await page.getByTestId('route-reverse').click();
		await expect(page).not.toHaveURL(/dir=reverse/);
		await expect(rows.locator('.marker-label')).toHaveText(['Gate', 'Park shuts']);
		await expect(rows.nth(0)).toContainText('1:30:00');
	});

	test('a reload and the crew sheet keep the direction, and the sheet saves no targets in it', async ({
		page,
	}) => {
		await page.goto(`/routes/${routeId}?dir=reverse`);
		await expect(page.getByTestId('route-direction')).toContainText('Shown in reverse');
		await page.locator('a.roadbook-link').click();
		await expect(page).toHaveURL(/\/roadbook\?dir=reverse/);
		await expect(page.getByTestId('roadbook-times-left-out')).toBeVisible();
		await expect(page.getByRole('link', { name: /\(reversed\)/ })).toHaveAttribute(
			'href',
			`/routes/${routeId}?dir=reverse`,
		);
		await expect(page.getByRole('button', { name: 'Save as marker targets' })).toHaveCount(0);
	});

	test('Add markers on a reversed sheet opens the saved direction', async ({ page }) => {
		const { error } = await getAdminClient().from('route_markers').delete().eq('route_id', routeId);
		expect(error).toBeNull();
		await page.goto(`/routes/${routeId}?dir=reverse`);
		await page.locator('a.roadbook-link').click();
		await expect(page).toHaveURL(/\/roadbook\?dir=reverse/);
		await page.locator(`p.empty a[href="/routes/${routeId}"]`).click();
		await expect(page).toHaveURL(new RegExp(`/routes/${routeId}$`));
		await expect(page.getByTestId('route-direction')).not.toContainText('Shown in reverse');
	});
});
