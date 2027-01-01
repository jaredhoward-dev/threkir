import { expect, test } from '../fixtures/test';

import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { expectNoSidewaysScroll } from '../fixtures/reflow';

/**
 * /runs/[id]: the owner's row of icon actions stays inside a narrow phone.
 *
 * `.action-btns` was a one-line flex row that refused to shrink. A public run
 * with audience sharing on holds eight 48 px targets and a divider, about
 * 411 px, against 288 px of panel at a 320 px viewport, so Delete and its
 * neighbours sat past the right edge. The row now drops under the title and
 * wraps. A public run is planted because it shows every action at once.
 */

for (const width of [320, 360]) {
	test.describe(`/runs/[id] actions row at ${width}px`, () => {
		test.use({ storageState: USER_A.storageStatePath, viewport: { width, height: 720 } });

		let runId = '';

		test.beforeEach(async () => {
			runId = await insertRun({
				user_id: USER_A.id,
				distance_m: 9_000,
				duration_s: 2_700,
				is_public: true,
			});
		});

		test.afterEach(async () => {
			if (runId) await deleteRun(runId);
			runId = '';
		});

		test('every action is inside the viewport and the page does not scroll sideways', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			const toolbar = page.getByRole('toolbar', { name: 'Run actions' });
			await expect(toolbar).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('run-audience-btn')).toBeVisible({ timeout: 15_000 });

			const buttons = toolbar.getByRole('button');
			expect(await buttons.count()).toBe(8);

			const boxes = await buttons.evaluateAll((els) =>
				els.map((el) => {
					const r = el.getBoundingClientRect();
					return {
						name: el.getAttribute('aria-label') ?? '',
						left: r.left,
						right: r.right,
						width: r.width,
						height: r.height,
					};
				}),
			);
			for (const box of boxes) {
				expect(box.left, `${box.name} starts left of the viewport`).toBeGreaterThanOrEqual(0);
				expect(box.right, `${box.name} ends past the ${width}px viewport`).toBeLessThanOrEqual(width);
				expect(box.width, `${box.name} is narrower than a 44px target`).toBeGreaterThanOrEqual(44);
				expect(box.height, `${box.name} is shorter than a 44px target`).toBeGreaterThanOrEqual(44);
			}

			const toolbarBox = await toolbar.boundingBox();
			const titleBox = await page.locator('.detail-header h1').boundingBox();
			expect(toolbarBox).not.toBeNull();
			expect(titleBox).not.toBeNull();
			expect(toolbarBox!.x + toolbarBox!.width).toBeLessThanOrEqual(width);
			// Eight targets cannot share a line with the title at this width.
			expect(toolbarBox!.y).toBeGreaterThanOrEqual(titleBox!.y + titleBox!.height);
			expect(titleBox!.width).toBeGreaterThan(width / 2);

			await expectNoSidewaysScroll(page, `/runs/[id] at ${width}px`);
		});
	});
}
