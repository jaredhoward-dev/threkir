import { readFileSync } from 'node:fs';

import { readRows } from '../fixtures/db-read';
import { getAdminClient, resetRateLimit } from '../fixtures/local-supabase';
import { deleteRoute } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';
import type { Page } from '@playwright/test';

/**
 * /routes — a GPX file's `<wpt>` points become course markers. The pure
 * mapping is held to fixtures/route_marker_import_cases.json in the unit suite
 * over a stand-in for the DOM; this reads the same files through the browser's
 * own parser and checks what is stored.
 */

interface Marker {
	kind: string;
	label: string;
	lat: number;
	lng: number;
	meta: Record<string, unknown>;
}

const { cases } = JSON.parse(
	readFileSync(new URL('../../../../fixtures/route_marker_import_cases.json', import.meta.url), 'utf8'),
) as { cases: { key: string; gpx: string; routes: Marker[][] }[] };

function caseFor(key: string) {
	const found = cases.find((c) => c.key === key);
	if (!found) throw new Error(`no fixture case ${key}`);
	return found;
}

async function chooseFile(page: Page, gpx: string): Promise<void> {
	await page.goto('/routes');
	await page.getByRole('button', { name: /Import/ }).first().click();
	await page.locator('input[type="file"]').setInputFiles({
		name: 'course.gpx',
		mimeType: 'application/gpx+xml',
		buffer: Buffer.from(gpx, 'utf-8'),
	});
}

async function saveOne(page: Page): Promise<string> {
	await page.getByRole('button', { name: /^Save Route$/ }).click();
	await page.waitForURL(/\/routes\/[0-9a-f-]+$/, { timeout: 15_000 });
	return page.url().match(/\/routes\/([0-9a-f-]+)$/)![1];
}

async function stored(routeId: string): Promise<Marker[]> {
	const rows = await readRows(
		'route_markers by route_id',
		getAdminClient()
			.from('route_markers')
			.select('kind, label, lat, lng, meta')
			.eq('route_id', routeId)
			.order('position_m'),
	);
	return rows as unknown as Marker[];
}

test.describe('/routes — importing course markers', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let routeId: string | null = null;

	test.beforeEach(async () => {
		await resetRateLimit(USER_A.id, 'create_route');
	});

	test.afterEach(async () => {
		if (routeId) await deleteRoute(routeId);
		routeId = null;
		await resetRateLimit(USER_A.id, 'create_route');
	});

	for (const key of ['foreign_symbols', 'prefixed']) {
		test(`the file's points are saved as markers on the route (${key})`, async ({ page }) => {
			const { gpx, routes } = caseFor(key);
			await chooseFile(page, gpx);
			await expect(page.getByTestId('import-markers')).toBeChecked();
			routeId = await saveOne(page);
			await expect(page.locator('.markers-list .marker-row')).toHaveCount(routes[0].length);
			expect(await stored(routeId)).toEqual(routes[0]);
		});
	}

	test('a point with no name takes its kind’s', async ({ page }) => {
		await chooseFile(page, caseFor('no_name').gpx);
		routeId = await saveOne(page);
		expect((await stored(routeId)).map((mk) => mk.label)).toEqual([
			'Gate by the barn',
			'Campground',
			'Custom',
		]);
	});

	test('unticked, the route comes in without them', async ({ page }) => {
		await chooseFile(page, caseFor('foreign_symbols').gpx);
		await page.getByTestId('import-markers').uncheck();
		routeId = await saveOne(page);
		await expect(page.locator('.markers-empty')).toBeVisible();
		expect(await stored(routeId)).toEqual([]);
	});

	test('a file of points alone is a line, and offers no markers', async ({ page }) => {
		await chooseFile(page, caseFor('only_waypoints').gpx);
		await expect(page.locator('.preview input[type="text"]').first()).toBeVisible();
		await expect(page.getByTestId('import-markers')).toHaveCount(0);
	});

	test('a marker write that fails keeps the route and says so', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/route_markers*', (route) =>
			route.request().method() === 'POST'
				? route.fulfill({
						status: 503,
						contentType: 'application/json',
						body: JSON.stringify({ message: 'unavailable' }),
					})
				: route.continue(),
		);
		await chooseFile(page, caseFor('foreign_symbols').gpx);
		routeId = await saveOne(page);
		await expect(page.getByText('its course markers were not')).toBeVisible();
	});
});
