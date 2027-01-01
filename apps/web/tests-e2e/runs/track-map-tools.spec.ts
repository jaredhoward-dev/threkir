import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { setStorageOnLoad } from '../fixtures/helpers';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { expectTrackToolsUnderMap } from '../fixtures/track-tools';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * Issue #1631 rule 3 on a recorded track (decisions § 3252): Replay and Pace
 * colours used to float over the track as a labelled button and a chip.
 * They are a row under the map now, measured on the rendered page at a
 * desktop and a phone width.
 */
const STEPS = [0.0004, 0.0004, 0.0007, 0.0007, 0.0003, 0.0003, 0.0006, 0.0006, 0.0004, 0.0008, 0.0005, 0.0005];
let lat = 51.46;
const track = [{ lat, lng: -0.3, ele: 20, ts: new Date(Date.UTC(2026, 0, 1, 9, 0, 0)).toISOString() }].concat(
	STEPS.map((step, i) => {
		lat += step;
		return { lat, lng: -0.3, ele: 20, ts: new Date(Date.UTC(2026, 0, 1, 9, 0, (i + 1) * 20)).toISOString() };
	}),
);

const PAGES = [
	{ name: 'run detail on a wide screen', viewport: { width: 1280, height: 800 }, path: (id: string) => `/runs/${id}`, frame: '.map-panel' },
	{ name: 'run detail on a phone', viewport: { width: 390, height: 844 }, path: (id: string) => `/runs/${id}`, frame: '.map-panel' },
];

for (const entry of PAGES) {
	test.describe(`recorded track tools: ${entry.name}`, () => {
		test.use({ storageState: USER_A.storageStatePath, viewport: entry.viewport });

		let runId = '';

		test.beforeEach(async () => {
			runId = await insertRun({ user_id: USER_A.id, distance_m: 700, duration_s: 240, track });
		});

		test.afterEach(async () => {
			if (runId) await deleteRun(runId);
			runId = '';
		});

		test('Replay and Pace colours are a row under the map', async ({ page }) => {
			await page.goto(entry.path(runId));
			await expectTrackToolsUnderMap(page, entry.frame);
			const replay = page.locator(entry.frame).getByTestId('run-map-replay');
			await expect(replay).toBeVisible();
			await expect(replay).toHaveText(/Replay/);
		});
	});
}

/// The shared views wait behind their own Load map and read the track through
/// `clip-public-track`, answered here with the same points.
test.describe('recorded track tools: the shared views', () => {
	let runId = '';

	test.beforeEach(async ({ page, mockRoute }) => {
		await setStorageOnLoad(page, { consent: 'accepted' });
		runId = await insertRun({ user_id: USER_A.id, distance_m: 700, duration_s: 240, is_public: true, track });
		await mockRoute(page, '**/functions/v1/clip-public-track', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ points: track }) }),
		);
	});

	test.afterEach(async () => {
		if (runId) await deleteRun(runId);
		runId = '';
	});

	async function expectSharedTools(page: Page) {
		await page.locator('.map-container').getByRole('button', { name: 'Load map', exact: true }).click({ timeout: 15_000 });
		await expectTrackToolsUnderMap(page, '.map-container');
		await expect(page.getByTestId('run-map-replay')).toHaveCount(0);
		await expect(page.locator('.map-container').getByTestId('run-map-controls')).toHaveCount(0);
	}

	for (const viewport of [{ width: 390, height: 844 }, { width: 1280, height: 800 }]) {
		test.describe(`at ${viewport.width}px`, () => {
			test.use({ viewport });

			test.describe('logged out', () => {
				test.use({ storageState: { cookies: [], origins: [] } });

				test('/share/run/[id]: Pace colours is a row under the map, and the sign-up card is the one filled button', async ({ page }) => {
					await page.goto(`/share/run/${runId}`);
					await expectSharedTools(page);
					await expect(page.locator('.btn-primary:visible')).toHaveCount(1);
					await expect(page.getByTestId('share-run-signup')).toHaveClass(/btn-primary/);
				});
			});

			test.describe('signed in', () => {
				test.use({ storageState: USER_B.storageStatePath });

				test('/u/[id]: a run opened on a profile keeps Pace colours under its map', async ({ page }) => {
					await page.goto(`/u/${USER_A.id}`);
					const card = page.locator('.run-card').filter({ hasText: '700 m' }).first();
					await card.click({ timeout: 15_000 });
					const dialog = page.getByRole('dialog');
					await expect(dialog).toBeVisible();
					await expectSharedTools(page);
					const filled = dialog.locator('.btn-primary:visible');
					await expect(filled).toHaveCount(1);
					await expect(filled).toHaveAttribute('type', 'submit');
				});
			});
		});
	}
});
