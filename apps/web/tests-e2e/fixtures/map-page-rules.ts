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

/**
 * Nothing stands over the map but the way back and one heading row (rule 2):
 * every other line of text drawn above `map`'s top edge in its column. The
 * heading row's own buttons and links may wrap under a long name. `root` is the
 * page without the site's navigation; `allow` names a warning the page may put
 * there.
 */
export async function expectHeadingRowAboveMap(
	map: Locator,
	{ root = '#main-content', allow = [] }: { root?: string; allow?: string[] } = {},
): Promise<void> {
	await expect(map).toBeVisible();
	const above = () =>
		map.evaluate(
			(el, { root, allow }) => {
				const within = document.querySelector<HTMLElement>(root)!;
				const frame = el.getBoundingClientRect();
				const title = within.querySelector('h1');
				const row = title?.parentElement;
				const spared = ['.back-link', '.visually-hidden', '.sr-only', ...allow].join(',');
				return [...within.querySelectorAll<HTMLElement>('*')]
					.filter((n) => [...n.childNodes].some((c) => c.nodeType === Node.TEXT_NODE && c.textContent!.trim() !== ''))
					.filter((n) => n.checkVisibility({ visibilityProperty: true }) && !n.closest(spared) && !el.contains(n))
					.filter((n) => {
						const r = n.getBoundingClientRect();
						const inColumn = r.right > frame.left && r.left < frame.right;
						const control = n.closest('a[href], button, summary');
						const inHeadingRow = n === title || (!!row && !!control && row.contains(control));
						return inColumn && r.bottom <= frame.top + 1 && !inHeadingRow;
					})
					.map((n) => n.innerText.trim());
			},
			{ root, allow },
		);
	await expect.poll(above, { message: 'text between the heading row and the map' }).toEqual([]);
}
