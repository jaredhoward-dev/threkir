import { expect, test } from '../fixtures/test';

import { expectNoSidewaysScroll } from '../fixtures/reflow';
import { openRunActions } from '../fixtures/run-actions';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * /runs/[id]: the owner's actions are rows of one labelled menu in the
 * heading (issue #1631 rule 5), and the menu stays inside a narrow phone. A
 * public run with audience sharing on holds all eight.
 */

const TITLE = 'A long Sunday run along the river with Alexandra and the others';

for (const width of [320, 390]) {
	test.describe(`/runs/[id] actions menu at ${width}px`, () => {
		test.use({ storageState: USER_A.storageStatePath, viewport: { width, height: 844 } });

		let runId = '';

		test.beforeEach(async () => {
			runId = await insertRun({ user_id: USER_A.id, distance_m: 9_000, duration_s: 2_700, is_public: true, metadata: { title: TITLE } });
		});

		test.afterEach(async () => {
			if (runId) await deleteRun(runId);
			runId = '';
		});

		test('the heading has one actions button, and every row is inside the screen with Delete last', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			const menu = await openRunActions(page);
			await expect(menu.getByTestId('run-audience-btn')).toBeVisible({ timeout: 15_000 });
			const rows = menu.getByRole('menuitem');
			await expect(rows).toHaveCount(8);
			await expect(rows.last()).toHaveAccessibleName('Delete run');

			for (const box of await rows.evaluateAll((els) =>
				els.map((el) => {
					const r = el.getBoundingClientRect();
					return { name: el.textContent ?? '', left: r.left, right: r.right, height: r.height };
				}),
			)) {
				expect(box.left, `${box.name} starts left of the screen`).toBeGreaterThanOrEqual(0);
				expect(box.right, `${box.name} ends past the ${width}px screen`).toBeLessThanOrEqual(width);
				expect(box.height, `${box.name} is shorter than a 44px target`).toBeGreaterThanOrEqual(44);
			}
			await expectNoSidewaysScroll(page, `/runs/[id] at ${width}px with its menu open`);

			await page.keyboard.press('Escape');
			await expect(menu).toBeHidden();
			await expect(page.getByTestId('run-actions-trigger')).toBeFocused();
			await expect(page.locator('.detail-header-top').getByTestId('run-share-btn')).toHaveCount(0);
		});

		test('a long title wraps and keeps more than half the width, with the actions below it', async ({ page }) => {
			await page.goto(`/runs/${runId}`);
			const title = page.locator('.detail-header h1');
			await expect(title).toHaveText(TITLE);
			const lineHeight = await title.evaluate((el) => parseFloat(getComputedStyle(el).lineHeight));
			const titleBox = (await title.boundingBox())!;
			const actions = (await page.getByTestId('run-actions-trigger').boundingBox())!;
			expect(titleBox.height, 'the title wraps').toBeGreaterThan(lineHeight * 1.5);
			expect(titleBox.width).toBeGreaterThan(width / 2);
			expect(actions.x + actions.width).toBeLessThanOrEqual(width);
			expect(actions.y, 'the actions sit below the title').toBeGreaterThanOrEqual(titleBox.y + titleBox.height);
			await expectNoSidewaysScroll(page, `/runs/[id] at ${width}px with a long title`);
		});
	});
}
