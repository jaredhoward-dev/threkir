import { expect, type Page } from '@playwright/test';

/// A recorded track's labelled controls (Replay, Pace colours and its key)
/// are a row under the map, never over it (issue #1631 rule 3, decisions
/// § 3252): the row starts where the map ends, ends inside `frame` (the
/// block the page gives the map), and nothing else RunMap draws overlaps the
/// map's own box.
export async function expectTrackToolsUnderMap(page: Page, frame: string) {
	const wrapper = page.locator(frame).locator('.run-map-wrapper');
	const tools = wrapper.getByTestId('run-map-tools');
	await expect(wrapper.locator('.run-map .maplibregl-canvas')).toBeVisible({ timeout: 15_000 });
	await expect(tools).toBeVisible({ timeout: 15_000 });

	const measure = () =>
		wrapper.evaluate((el, frameSelector) => {
			const map = el.querySelector('.run-map')!.getBoundingClientRect();
			const row = el.querySelector('[data-testid="run-map-tools"]')!.getBoundingClientRect();
			const host = el.closest(frameSelector)!.getBoundingClientRect();
			const overMap = Array.from(el.children).filter((child) => {
				if (child.classList.contains('run-map')) return false;
				const box = child.getBoundingClientRect();
				return box.height > 0 && box.top < map.bottom - 1 && box.bottom > map.top + 1 && box.left < map.right && box.right > map.left;
			}).length;
			return {
				rowUnderMap: row.top - map.bottom,
				rowInsideFrame: host.bottom - row.bottom,
				mapHeight: map.height,
				overMap,
			};
		}, frame);

	await expect.poll(async () => (await measure()).rowUnderMap, { message: 'the tools row starts where the map ends' }).toBeGreaterThanOrEqual(-1);
	const at = await measure();
	expect(at.rowInsideFrame, 'the tools row ends inside the block the page gives the map').toBeGreaterThanOrEqual(-1);
	expect(at.mapHeight, 'the map keeps the room above the row').toBeGreaterThan(120);
	expect(at.overMap, "nothing of RunMap's own stands over the map").toBe(0);

	const pace = tools.getByTestId('run-map-pace');
	await expect(pace).toBeVisible();
	await pace.click();
	await expect(pace).toHaveAttribute('aria-pressed', 'true');
	await expect(tools.locator('.pace-legend')).toBeVisible();
	const open = await measure();
	expect(open.rowUnderMap, 'the pace key opens in the row, not over the map').toBeGreaterThanOrEqual(-1);
	expect(open.rowInsideFrame, 'the row with its key still ends inside the frame').toBeGreaterThanOrEqual(-1);
	expect(open.overMap).toBe(0);
}
