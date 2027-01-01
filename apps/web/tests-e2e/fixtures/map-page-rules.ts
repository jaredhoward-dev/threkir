import { expect, type Locator, type Page } from '@playwright/test';

/**
 * The filled buttons a page shows at one time (issue #1631 rule 6), a dialog
 * over it left out: a dialog fills its own one.
 */
export async function filledOnPage(page: Page): Promise<string[]> {
	return page.evaluate(() =>
		[...document.querySelectorAll<HTMLElement>('main .btn-primary')]
			.filter((el) => el.checkVisibility({ visibilityProperty: true }) && !el.closest('[role="dialog"]'))
			.map((el) => el.innerText.trim().replace(/\s+/g, ' ')),
	);
}

/** Exactly these buttons are filled, each matched in the order drawn. */
export async function expectFilled(page: Page, names: RegExp[], what: string): Promise<void> {
	await expect
		.poll(async () => {
			const filled = await filledOnPage(page);
			return filled.length === names.length && filled.every((text, i) => names[i].test(text)) ? 'as expected' : filled;
		}, { message: `${what}: the filled buttons` })
		.toBe('as expected');
}

/**
 * Only the round stack floats on the map (rule 3): every other control whose
 * middle is drawn over `stack`'s map, but the map's credit and the pins on
 * it. `allow` names what else the page may hold there (a place search).
 */
export async function expectOnlyStackOverMap(stack: Locator, { allow = [] }: { allow?: string[] } = {}): Promise<void> {
	await expect(stack).toBeVisible();
	const over = await stack.evaluate((el, allowed) => {
		const host = ((el as HTMLElement).offsetParent as HTMLElement).offsetParent as HTMLElement;
		host.scrollIntoView({ block: 'center' });
		const map = host.getBoundingClientRect();
		const spared = ['.maplibregl-ctrl-attrib', '.maplibregl-marker', '.maplibregl-canvas-container', ...allowed].join(',');
		return [...document.querySelectorAll<HTMLElement>('button, a[href], [role="button"], input, select')]
			.filter((c) => !el.contains(c) && !c.closest(spared))
			.filter((c) => {
				const r = c.getBoundingClientRect();
				const [x, y] = [r.left + r.width / 2, r.top + r.height / 2];
				if (r.width === 0 || x <= map.left || x >= map.right || y <= map.top || y >= map.bottom) return false;
				const top = document.elementFromPoint(x, y);
				return !!top && c.contains(top);
			})
			.map((c) => c.dataset.testid ?? c.innerText.trim());
	}, allow);
	expect(over, 'controls over the map beside the round stack').toEqual([]);
}
