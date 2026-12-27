import { expect, test } from '../fixtures/test';

import { insertRun, deleteRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { MAP_HEAT_OPACITY, mapHeatRamp } from '../../src/lib/routes/basemap_contrast';

// A short GPS track around Richmond, VA — enough distinct points to form
// heat cells AND a polyline. The seed runs carry track_url values whose
// gzipped blobs aren't staged in local Storage (downloads fail and are
// swallowed as L4 best-effort), so the personal heatmap has no data to plot
// unless a test stages a real track. This gives the legend + line layer
// something to render.
const HEATMAP_TRACK = Array.from({ length: 12 }, (_, i) => ({
	lat: 37.5407 + i * 0.0008,
	lng: -77.436 + i * 0.0006,
	ts: new Date(Date.UTC(2026, 0, 1, 8, i)).toISOString()
}));

const WHERE_YOU_RAN = '/explore?show=heat&heat=mine';

type MiniMap = {
	getLayer(id: string): unknown;
	getLayoutProperty(layer: string, prop: string): unknown;
	getPaintProperty(layer: string, prop: string): unknown;
	getSource(id: string): { serialize?(): { data?: { features?: unknown[] } } } | undefined;
};

/**
 * "Where you've run" is Explore's Heat layer drawn from the runner's own
 * tracks (issue #1558); `/runs/heatmap` opens it.
 */
test.describe("Where you've run — signed out", () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('/runs/heatmap opens Explore, which offers no personal heat to a visitor', async ({ page }) => {
		await page.goto('/runs/heatmap');
		await expect(page).toHaveURL(/\/explore\?show=heat&heat=mine$/);
		await expect(page.getByTestId('explore-summary')).toHaveText('Heat', { timeout: 10_000 });
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-clubs')).toBeVisible();
		await expect(page.getByTestId('explore-filter-heat')).toHaveCount(0);
		await expect(page.getByTestId('explore-note')).toHaveCount(0);
	});
});

test.describe("Where you've run — signed-in seed user", () => {
	test.use({ storageState: USER_A.storageStatePath });

	let heatRunId: string | null = null;

	test.beforeEach(async () => {
		// Stage one run with a real (uploaded) track so the heat resolves to
		// data — the seed runs' track blobs aren't present in local Storage.
		heatRunId = await insertRun({
			user_id: USER_A.id,
			duration_s: 1800,
			distance_m: 5000,
			track: HEATMAP_TRACK
		});
	});

	test.afterEach(async () => {
		if (heatRunId) await deleteRun(heatRunId);
		heatRunId = null;
	});

	test('/runs/heatmap opens Explore on your own heat, and the sheet says how many runs it drew', async ({ page }) => {
		await page.goto('/runs/heatmap');
		await expect(page).toHaveURL(/\/explore\?show=heat&heat=mine$/);
		await page.getByTestId('explore-filters-toggle').click();
		await expect(page.getByTestId('explore-filter-heat')).toHaveValue('mine', { timeout: 10_000 });
		await page.getByTestId('explore-filters-done').click();
		// The tracks download, then the note names the runs drawn.
		await expect(page.getByTestId('explore-note')).toContainText(/mapped runs?/, { timeout: 20_000 });
	});

	test('crossfades from a heat cloud (zoomed out) to track lines (zoomed in)', async ({ page }) => {
		await page.goto(WHERE_YOU_RAN);
		await expect(page.getByTestId('explore-note')).toContainText(/mapped runs?/, { timeout: 20_000 });
		await page.waitForFunction(() => {
			const map = (window as { __exploreMap?: MiniMap }).__exploreMap;
			return !!map?.getLayer('explore-mine-heat') && map.getLayoutProperty('explore-mine-heat', 'visibility') === 'visible';
		});
		const state = await page.evaluate(() => {
			const map = (window as { __exploreMap?: MiniMap }).__exploreMap;
			if (!map) return null;
			const data = map.getSource('explore-mine-lines')?.serialize?.().data;
			return {
				lineVisible: map.getLayoutProperty('explore-mine-lines', 'visibility'),
				heatOpacity: map.getPaintProperty('explore-mine-heat', 'heatmap-opacity'),
				heatColor: map.getPaintProperty('explore-mine-heat', 'heatmap-color'),
				lineOpacity: map.getPaintProperty('explore-mine-lines', 'line-opacity'),
				lineFeatureCount: Array.isArray(data?.features) ? data!.features!.length : 0
			};
		});
		expect(state).not.toBeNull();
		expect(state!.lineVisible).toBe('visible');
		// The line layer is fed the runner's own tracks.
		expect(state!.lineFeatureCount).toBeGreaterThan(0);
		// Both opacities are zoom-interpolated (the crossfade), resting at the
		// opacity their contrast was graded at.
		expect((state!.heatOpacity as unknown[])[0]).toBe('interpolate');
		expect((state!.lineOpacity as unknown[])[0]).toBe('interpolate');
		expect((state!.heatOpacity as unknown[]).slice(3)).toEqual([13, MAP_HEAT_OPACITY, 15.5, 0]);
		expect((state!.lineOpacity as unknown[]).slice(3)).toEqual([13, 0, 15.5, MAP_HEAT_OPACITY]);
		const stops = (state!.heatColor as unknown[]).slice(5).filter((_, i) => i % 2 === 1);
		expect([[...mapHeatRamp(false)], [...mapHeatRamp(true)]]).toContainEqual(stops);
	});

	test('the Heatmap link on the runs page opens it', async ({ page }) => {
		await page.goto('/runs');
		await page.getByRole('link', { name: 'Heatmap' }).click();
		await expect(page).toHaveURL(/\/explore\?show=heat&heat=mine$/);
	});
});

test.describe("Where you've run — load failure", () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a failed runs read says so with Try again, NOT the empty state', async ({ page }) => {
		// A failed read must not tell an active runner they've never run
		// anywhere: the note is the error with a retry, not "No mapped runs".
		let failNext = true;
		await page.route('**/rest/v1/runs**', async (route) => {
			if (route.request().method() === 'GET' && failNext) {
				failNext = false;
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated failure' })
				});
				return;
			}
			await route.fallback();
		});

		await page.goto(WHERE_YOU_RAN);
		const note = page.getByTestId('explore-note');
		await expect(note).toContainText("Couldn't load your heatmap", { timeout: 20_000 });
		await expect(note).not.toContainText('No mapped runs yet');

		await page.getByTestId('explore-note-action').click();
		await expect(note).not.toContainText("Couldn't load your heatmap", { timeout: 20_000 });
		await expect(note).toContainText(/mapped runs?|No mapped runs yet/);
		await expect(page.getByTestId('explore-peek')).toBeFocused();
	});
});

test.describe("Where you've run — signed in, consent NOT accepted", () => {
	// The persisted USER_A storageState bakes accepted consent; clear it
	// before each navigation so we exercise the not-yet-consented path.
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await setStorageOnLoad(context, { local: { cookie_consent: null } });
	});

	test('gates the MapTiler map behind a Load map tap, and reads no tracks before it', async ({ page }) => {
		const trackReads: string[] = [];
		page.on('request', (r) => {
			if (r.url().includes('/storage/v1/object/') && r.url().includes('/runs/')) trackReads.push(r.url());
		});
		await page.goto(WHERE_YOU_RAN);
		// The consent card shows; the map must NOT initialise (MapTiler would
		// log the IP per tile fetch before consent).
		const card = page.getByTestId('explore-map-consent');
		await expect(card).toBeVisible({ timeout: 10_000 });
		expect(await page.evaluate(() => (window as { __exploreMap?: unknown }).__exploreMap ?? null)).toBeNull();
		expect(trackReads).toEqual([]);

		// Tapping Load map is the affirmative act — the map initialises.
		await card.getByRole('button', { name: 'Load map' }).click();
		await expect(card).toHaveCount(0);
		await expect(page.getByTestId('explore-map')).toBeVisible();
		await expect(page.getByTestId('explore-note')).toContainText(/mapped runs?|No mapped runs yet/, { timeout: 20_000 });
	});
});
