import { expect, type Page } from '@playwright/test';

const PARTS = ['whole', 'zoom-in', 'zoom-out', 'locate'] as const;

/**
 * Every button of a map's stack (`MapControlStack`'s `idPrefix`) on show is
 * wholly on the map a reader can see: inside the box `map` matches, and with
 * nothing (a rail, a sheet, a search card, the screen's edge, another button)
 * over any corner, and none lies over a box `clearOf` matches (a search card or
 * a sheet it is drawn above). Zoom is always on show. `scrolls` first brings the stack
 * into view, for a page that is taller than the screen.
 */
export async function expectStackOnVisibleMap(page: Page, stack: { map: string; idPrefix: string; clearOf?: string[]; scrolls?: boolean }, what: string) {
	if (stack.scrolls) await page.getByTestId(`${stack.idPrefix}-controls`).evaluate((el) => el.scrollIntoView({ block: 'nearest' }));
	const faults = () =>
		page.evaluate(
			({ parts, map: selector, idPrefix, clearOf }) => {
				const map = document.querySelector(selector)!.getBoundingClientRect();
				const out: string[] = [];
				const others = clearOf.map((name) => ({ name, box: document.querySelector(name)!.getBoundingClientRect() }));
				for (const id of parts) {
					const el = document.querySelector(`[data-testid="${idPrefix}-${id}"]`);
					const r = el?.getBoundingClientRect();
					if (!el || !r || !el.checkVisibility({ visibilityProperty: true })) {
						if (id.startsWith('zoom')) out.push(`${id} is not shown`);
						continue;
					}
					if (r.left < map.left - 1 || r.right > map.right + 1 || r.top < map.top - 1 || r.bottom > map.bottom + 1)
						out.push(`${id} leaves the map: ${r.left},${r.top} to ${r.right},${r.bottom}`);
					for (const { name, box } of others)
						if (r.left < box.right - 1 && r.right > box.left + 1 && r.top < box.bottom - 1 && r.bottom > box.top + 1)
							out.push(`${id} lies over ${name}`);
					// In from the box's corners by more than a round button's curve.
					const dx = r.width * 0.2;
					const dy = r.height * 0.2;
					for (const x of [r.left + dx, r.right - dx])
						for (const y of [r.top + dy, r.bottom - dy])
							if (!el.contains(document.elementFromPoint(x, y))) out.push(`${id} is covered at ${x},${y}`);
				}
				return out;
			},
			{ parts: PARTS, map: stack.map, idPrefix: stack.idPrefix, clearOf: stack.clearOf ?? [] },
		);
	await expect.poll(faults, { message: `${what}: a map button is off the visible map` }).toEqual([]);
}
