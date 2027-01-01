import type { Page } from '@playwright/test';

import { browserDate } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { expectStackSeat } from '../fixtures/map-seat';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { deleteRaceListing, deleteRoute, deleteRun, insertRaceListing, insertRoute, insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The 3D preview's control stack on the pages beside /routes/[id] that open
 * the dialog (issue #1631 rules 3 and 7): the shared route, a run and a race.
 * Two cores make `flyoverMode` answer flat, so the seat is measured without
 * WebGL2 terrain; the stack and its map are the same in every mode.
 */

const COURSE = [
	{ lat: 39.72, lng: -105.0, elevation_m: 1600 },
	{ lat: 39.73, lng: -105.0, elevation_m: 1630 },
	{ lat: 39.74, lng: -105.0, elevation_m: 1660 },
	{ lat: 39.75, lng: -105.0, elevation_m: 1650 },
];

const TRACK = COURSE.map((p, i) => ({
	lat: p.lat,
	lng: p.lng,
	ele: p.elevation_m,
	ts: new Date(Date.UTC(2026, 0, 1, 9, i * 5, 0)).toISOString(),
}));

const SIZES = [
	{ width: 390, height: 844 },
	{ width: 1280, height: 800 },
];

async function expectPreviewSeat(page: Page, { asksFirst = false } = {}) {
	await page.getByTestId('course-preview-open').click({ timeout: 15_000 });
	const dialog = page.getByTestId('course-preview-3d');
	await expect(dialog).toBeVisible();
	if (asksFirst) await dialog.getByTestId('course-preview-load').click();
	const stack = dialog.getByTestId('course-preview-controls');
	await expect(stack).toBeVisible({ timeout: 15_000 });
	await expect(dialog.locator('.maplibregl-ctrl-zoom-in, .maplibregl-ctrl-compass')).toHaveCount(0);
	const whole = stack.getByTestId('course-preview-whole');
	for (const size of SIZES) {
		await page.setViewportSize(size);
		await expectStackSeat(stack);
		await stack.getByTestId('course-preview-zoom-in').click();
		await expect(whole).toBeVisible();
		await expectStackSeat(stack);
		await whole.click();
		await expect(whole).toBeHidden();
	}
}

test.beforeEach(async ({ page, mockRoute }) => {
	await page.setViewportSize(SIZES[0]);
	await page.addInitScript(() => {
		Object.defineProperty(Navigator.prototype, 'hardwareConcurrency', { get: () => 2 });
	});
	await mockRoute(
		page,
		(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
		(route) => route.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE }),
	);
});

const plantRoute = (name: string) =>
	insertRoute({ user_id: USER_A.id, name: `${name} ${Date.now()}`, waypoints: COURSE, distance_m: 3_336, is_public: true });

test.describe('/share/route/[id], logged out', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test("the 3D preview's stack takes its seat", async ({ page }) => {
		const routeId = await plantRoute('Preview seat share');
		try {
			await page.goto(`/share/route/${routeId}`);
			await expectPreviewSeat(page, { asksFirst: true });
		} finally {
			await deleteRoute(routeId);
		}
	});
});

test.describe('signed in', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test("/runs/[id]: the 3D replay's stack takes its seat", async ({ page }) => {
		const runId = await insertRun({ user_id: USER_A.id, distance_m: 3_336, duration_s: 900, track: TRACK });
		try {
			await page.goto(`/runs/${runId}`);
			await expectPreviewSeat(page);
		} finally {
			await deleteRun(runId);
		}
	});

	test("/races/[id]: the course preview's stack takes its seat, and the page under it has no map", async ({ page }) => {
		const routeId = await plantRoute('Preview seat race');
		const raceId = await insertRaceListing({
			provider: 'runsignup',
			name: `E2E Preview Seat ${Date.now()}`,
			race_date: browserDate(50),
			distance_m: 3_336,
		});
		try {
			const { error } = await getAdminClient()
				.from('race_listings')
				.update({ route_id: routeId, course_source: 'official', course_checked_at: new Date().toISOString() })
				.eq('id', raceId);
			if (error) throw error;
			await page.goto(`/races/${raceId}`);
			await expect(page.getByTestId('course-preview-open')).toBeVisible({ timeout: 15_000 });
			await expect(page.locator('.maplibregl-map')).toHaveCount(0);
			await expectPreviewSeat(page);
		} finally {
			await deleteRaceListing(raceId);
			await deleteRoute(routeId);
		}
	});
});
