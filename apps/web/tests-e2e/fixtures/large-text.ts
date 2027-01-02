import { expect, type Locator, type Page } from '@playwright/test';

import { pageSettled } from './settled';

/**
 * Open a route with the browser's own text size set, once `shows` is drawn and
 * the page has settled (`pageSettled` says what to pass). The size is set where
 * a reader sets it, in the browser: a font size put on <html> scales the rems
 * but not the media query the shell answers with.
 */
export async function openAtTextSize(page: Page, route: string, px: number, shows: string | Locator) {
	const client = await page.context().newCDPSession(page);
	await client.send('Page.setFontSizes', { fontSizes: { standard: px } });
	await page.goto(route);
	await pageSettled(page, shows, `${route} at ${px} px text`);
	const root = await page.evaluate(() =>
		parseFloat(getComputedStyle(document.documentElement).fontSize)
	);
	expect(root, 'the browser text size did not take').toBe(px);
}

export interface WideItems {
	/** Drawn past the screen's edge, so reached only by scrolling the page. */
	wide: string[];
	/** Past the edge, but cut by an ancestor's `overflow: hidden`. */
	cut: string[];
}

/**
 * Everything drawn past the screen's edge: element boxes, and text that spills
 * out of a box that itself fits. What sits in its own sideways scroller is left
 * out, as WCAG 1.4.10 allows. Each line is a selector with its width and edges;
 * a selector that repeats is listed once, at its widest.
 *
 * The edge is the root's box, not `clientWidth`, which counts the 10px that
 * `scrollbar-gutter: stable` reserves.
 */
export function itemsWiderThanScreen(page: Page): Promise<WideItems> {
	return page.evaluate(() => {
		const root = document.documentElement.getBoundingClientRect();
		const past = (r: DOMRect) => r.right > root.right + 1 || r.left < root.left - 1;
		const name = (el: Element) => {
			const own = (e: Element) =>
				e.tagName.toLowerCase() +
				(e.id ? `#${e.id}` : '') +
				Array.from(e.classList)
					.filter((c) => !/^s(velte)?-/.test(c))
					.map((c) => `.${c}`)
					.join('');
			return el.parentElement ? `${own(el.parentElement)} > ${own(el)}` : own(el);
		};
		const fate = (el: Element, box: DOMRect, isText: boolean): 'wide' | 'cut' | 'scrolls' => {
			let position = isText ? 'static' : getComputedStyle(el).position;
			let clip = isText ? el : el.parentElement;
			for (; clip && clip !== document.body; clip = clip.parentElement) {
				if (position === 'fixed') return 'wide';
				const cs = getComputedStyle(clip);
				if (position === 'absolute' && cs.position === 'static') continue;
				position = cs.position;
				if (cs.overflowX === 'visible') continue;
				const edge = clip.getBoundingClientRect();
				if (box.right <= edge.right + 1 && box.left >= edge.left - 1) continue;
				if (past(edge)) continue;
				return cs.overflowX === 'auto' || cs.overflowX === 'scroll' ? 'scrolls' : 'cut';
			}
			return 'wide';
		};

		const found = { wide: new Map<string, DOMRect>(), cut: new Map<string, DOMRect>() };
		const note = (el: Element, box: DOMRect, label: string, isText: boolean) => {
			// 1px boxes are the visually hidden labels.
			if (box.width <= 1 || box.height <= 1 || !past(box)) return;
			const to = fate(el, box, isText);
			if (to === 'scrolls') return;
			const seen = found[to].get(label);
			if (!seen || box.width > seen.width) found[to].set(label, box);
		};
		for (const el of Array.from(document.body.querySelectorAll('*'))) {
			// A map draws its own tiles and controls inside a box of a set size.
			if (el.closest('.maplibregl-map, script, style, noscript')) continue;
			if (!el.checkVisibility({ visibilityProperty: true })) continue;
			note(el, el.getBoundingClientRect(), name(el), false);
			for (const child of Array.from(el.childNodes)) {
				if (child.nodeType !== Node.TEXT_NODE || !child.textContent?.trim()) continue;
				const range = document.createRange();
				range.selectNodeContents(child);
				const text = child.textContent.trim().slice(0, 40);
				note(el, range.getBoundingClientRect(), `${name(el)} "${text}"`, true);
			}
		}
		const lines = (m: Map<string, DOMRect>) =>
			Array.from(m)
				.sort(([, a], [, b]) => b.width - a.width)
				.map(
					([label, r]) =>
						`${label}  width ${r.width.toFixed(0)}, from ${r.left.toFixed(0)} to ${r.right.toFixed(0)} of ${root.width.toFixed(0)}`
				);
		return { wide: lines(found.wide), cut: lines(found.cut) };
	});
}

/**
 * Visible icons whose name is broken over lines or cut by a squeezed box, so
 * the page shows letters where the glyph goes.
 */
export function brokenIcons(page: Page): Promise<string[]> {
	return page.evaluate(() => {
		const bad = new Set<string>();
		for (const el of document.querySelectorAll<HTMLElement>('.material-symbols')) {
			const name = el.textContent?.trim() ?? '';
			if (name.length < 3 || !el.offsetParent || getComputedStyle(el).opacity === '0') continue;
			const range = document.createRange();
			range.selectNodeContents(el);
			if (range.getClientRects().length > 1 || el.scrollWidth > el.clientWidth + 3) {
				bad.add(`${name} in a ${el.clientWidth} px box`);
			}
		}
		return [...bad];
	});
}
