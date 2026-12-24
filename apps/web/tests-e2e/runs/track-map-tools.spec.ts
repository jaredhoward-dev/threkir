import { expect, test } from '../fixtures/test';

import { deleteRun, insertRun } from '../fixtures/simulate';
import { expectTrackToolsUnderMap } from '../fixtures/track-tools';
import { USER_A } from '../fixtures/users';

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
