import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';
import { openExploreAt, waitForExploreSettled } from '../fixtures/heatmap';

/**
 * Explore's map with the heatmap's layers on (issue #1558; this was
 * `/routes/heatmap`'s interaction spec) — the interactive surface beyond the
 * bare "mounts" pin in routes/heatmap.spec.ts:
 *
 *   - The map container, Explore's own zoom buttons and the sheet mount.
 *   - The sheet's count surfaces once the view read returns (the load →
 *     view → read path actually fires).
 *   - Zooming the map triggers a fresh view read, and the sheet returns to
 *     its count once it lands.
 *
 * Heat is density-shaded pixels, not DOM elements, so nothing here clicks
 * a cell; pin clicks live in heatmap-pins.spec.ts.
 */

const POPULAR = '/explore?show=routes%2Craces%2Cheat&clubs=1';
const RICHMOND: [number, number] = [-77.45, 37.53];

test.describe('Explore (heatmap layers) — interaction', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('map, zoom controls and sheet mount; the count surfaces once the read lands', async ({ page }) => {
		await openExploreAt(page, POPULAR, RICHMOND, 12);

		await expect(page.getByTestId('explore-map')).toHaveClass(/maplibregl-map/);
		const controls = page.getByTestId('explore-controls');
		await expect(controls.getByTestId('explore-zoom-in')).toBeVisible();
		await expect(controls.getByTestId('explore-zoom-out')).toBeVisible();
		await expect(page.getByTestId('explore-sheet')).toBeVisible();
		await expect(page.getByTestId('explore-count')).toHaveText(/\d+\+? in view/, { timeout: 15_000 });
	});

	test('zooming fires a fresh view read and the sheet settles back to its count', async ({ page }) => {
		await openExploreAt(page, POPULAR, RICHMOND, 12);

		const reread = page.waitForRequest((r) => r.url().includes('/rest/v1/rpc/discoverable_routes_in_bbox'), {
			timeout: 10_000,
		});
		await page.getByTestId('explore-zoom-in').click();
		await reread;
		await waitForExploreSettled(page);
		await expect(page.getByTestId('explore-sheet')).not.toHaveAttribute('data-state', 'error');
		await expect(page.getByTestId('explore-count')).toHaveText(/\d+\+? in view/);
	});
});
