import { expect, type Page } from '@playwright/test';

import { cutFieldValues, itemsWiderThanScreen, openAtTextSize } from './large-text';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from './map-tiles';
import { pageSettled } from './settled';
import { test } from './test';

/**
 * Shared contract for the WCAG 1.4.10 reflow specs. Extracted so the static
 * sweep (cross-cutting/reflow-narrow-viewport.spec.ts) and the seeded-dynamic
 * sweep (cross-cutting/reflow-seeded-routes.spec.ts) cannot drift into two
 * different definitions of "conforms".
 *
 * The assertion is the derivation, never a pixel (§ 500): a page conforms when
 * `documentElement.scrollWidth` is no wider than the root's own box. Content
 * that genuinely cannot reflow — a data table, a segmented control, a course
 * editor's set grid — is allowed to scroll *inside its own* `overflow-x: auto`
 * box, which is exactly what that comparison tolerates and a hard px bound
 * would not.
 *
 * The 300 px row is headroom, not a stricter reading of the criterion. A page
 * whose narrowest fit is 318 px passes at 320 on one renderer and fails on
 * another: CI's Linux font stack measured these routes 12-20 px wider than a
 * macOS run, which is how `/routes` (318 px narrowest fit locally) passed
 * locally and failed CI at 330 (§ 535's amendment). Asserting one viewport
 * below the requirement converts that invisible 2 px into a visible 20 px, and
 * it is the same derivation — no absolute width is asserted anywhere.
 */
export const VIEWPORTS = [
	{ width: 300, height: 720 },
	{ width: 320, height: 720 },
	{ width: 360, height: 720 }
];

/**
 * The signed-in routes that render from the seed, swept at ordinary text and at
 * 200 %. /dashboard is the route the audit named (its cards now split across
 * Today and Progress, so both are swept); the rest are the other shapes the
 * same sweep found: a card grid, a filter toolbar, a timeline, a settings
 * shell, and the two split/grid editors.
 *
 * Each route names what it draws once its own read has landed (`pageSettled`).
 * The last four read nothing their layout waits for, so theirs is the form or
 * the list itself. `/settings` goes on to `/settings/account`.
 */
export const STATIC_ROUTES = {
	'/dashboard': '[data-testid="dash-today-hero"]',
	'/dashboard/progress': '[data-testid="dash-total-runs"]',
	'/runs': ':is([data-testid="runs-list-view"], [data-testid="runs-grid-view"]) a',
	'/routes': '[data-testid="routes-count"]',
	'/segments': '[data-testid="segment-catalogue-count"]',
	'/explore': '[data-testid="explore-count"]:text-matches("[1-9]")',
	'/history': '[data-testid="timeline-day-group"]',
	'/gym': '.workout-list:not([aria-hidden])',
	'/nutrition': '[data-testid="macro-rings"]',
	'/nutrition/fuel': '[data-testid="fuel-carbs-source"]:not(:has-text("Loading"))',
	'/plans': '[data-testid="plans-summary"], .starter-list',
	'/challenges':
		'section:has(#challenges-mine-heading):has(ul.list, .empty-state) ~ section :is(ul.list, .empty-state)',
	'/coaching': '#coaching-athletes-heading',
	'/sessions': '.plan-list, [data-testid="sessions-empty"]',
	'/settings': '.identity-list',
	'/settings/licenses': '.lic-list',
	'/plans/new': '[data-testid="season-entry"]',
	'/plans/season': '[data-testid="season-add-race"]',
	'/gym/routines/new': '[data-testid="routine-title"]'
} as const;

/**
 * The cookie card, which a signed-out visitor who has not chosen gets once the
 * page runs in the browser. It proves that on a page sent as finished HTML,
 * where every other element is there before.
 */
export const COOKIE_CARD = '[role="dialog"][aria-labelledby="cookie-title"]';

/** Enough descendants that a spinner or a redirect stub cannot satisfy it. */
export const MIN_MAIN_NODES = 10;

/**
 * Launch options for `test.use` at the top of a spec. macOS draws its
 * scrollbars over the page, so a run there has no reserved gutter and misses
 * what CI's Linux browser measures; this gives both the same page width.
 */
export const RESERVED_GUTTER = { args: ['--disable-features=OverlayScrollbar'] };

/**
 * Assert the page as it stands does not scroll sideways, naming what is too
 * wide when it does.
 *
 * The limit is the root's box, never `clientWidth`: with overlay scrollbars off
 * and hidden, as headless Chromium runs on Linux, `clientWidth` counts the 10px
 * that `scrollbar-gutter: stable` reserves and `scrollWidth` does not.
 */
export async function expectNoSidewaysScroll(page: Page, what: string) {
	const { scrollWidth, width } = await page.evaluate(() => ({
		scrollWidth: document.documentElement.scrollWidth,
		width: document.documentElement.offsetWidth
	}));
	const wide = scrollWidth > width ? (await itemsWiderThanScreen(page)).wide : [];
	expect(
		scrollWidth,
		`${what} scrolls sideways: ${scrollWidth}px of page on ${width}px\n${wide.join('\n')}`
	).toBeLessThanOrEqual(width);
}

/**
 * Tile imagery sits inside a fixed-size map box and cannot change the
 * document's width, so no run waits on or reports a third-party tile server.
 */
async function blankTiles(page: Page) {
	await page.route(
		(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
		(route) => route.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE })
	);
}

/**
 * Open a route at a browser text size on the current viewport and assert that
 * nothing is wider than the screen and no number, date or time is cut. What an
 * `overflow: hidden` box cuts off is attached as `cut-off` without failing: a
 * card's picture is cut on purpose, a word is not, and only a person can tell.
 */
export async function expectFits(page: Page, route: string, shows: string, px = 32) {
	await blankTiles(page);
	await openAtTextSize(page, route, px, shows);
	const main = page.locator('#main-content');
	await expect(main.locator('a, button, h1, h2').first()).toBeVisible({ timeout: 15_000 });
	expect(await main.locator('*').count()).toBeGreaterThanOrEqual(MIN_MAIN_NODES);

	const at = `${route} at ${px / 0.16} % text on ${page.viewportSize()?.width} px`;
	const { wide, cut } = await itemsWiderThanScreen(page);
	if (cut.length > 0) {
		await test.info().attach('cut-off', { body: cut.join('\n'), contentType: 'text/plain' });
	}
	expect(wide, `${at}:\n${wide.join('\n')}`).toEqual([]);
	await expectNoSidewaysScroll(page, route);
	expect(await cutFieldValues(page), `${at}: field values cut`).toEqual([]);
}

/** `expectFits` on the two screens the 200 % sweep uses, for a page a test has seeded. */
export async function expectFitsLargeText(page: Page, route: string, shows: string) {
	for (const { width, height, px } of [
		{ width: 320, height: 640, px: 32 },
		{ width: 390, height: 844, px: 24 }
	]) {
		await page.setViewportSize({ width, height });
		await expectFits(page, route, shows, px);
	}
}

/**
 * Measure one route at every viewport and assert it reflows.
 *
 * `populated` is the § 534 half that a node floor alone does not give. Every
 * route here is behind an auth gate or a data fetch, and a page that rendered a
 * spinner, a redirect stub, or an empty state trivially fits any viewport —
 * which is exactly how four route families came to be recorded as "measured"
 * when nothing had rendered. So it is required: pass a locator that only
 * resolves on the LOADED, POPULATED page. The assertion is a MINIMUM count,
 * never an exact one: an exact count is a seed-shape assertion that fails on any renderer or fixture
 * change, which round 15 shipped and CI rejected.
 */
export async function expectReflows(
	page: Page,
	route: string,
	populated: { locator: string; min?: number }
) {
	await blankTiles(page);
	for (const viewport of VIEWPORTS) {
		await page.setViewportSize(viewport);
		await page.goto(route);
		// Several of these routes paint an auth-gate stub first and fill in
		// once their fetch lands; measuring the stub would measure nothing.
		await pageSettled(page, populated.locator, `${route} at ${viewport.width}px`);
		await expect(
			page.locator('#main-content').locator('a, button, h1, h2').first()
		).toBeVisible({ timeout: 15_000 });

		expect(
			await page.locator(populated.locator).count(),
			`${route} at ${viewport.width}px matched too few ${populated.locator}`
		).toBeGreaterThanOrEqual(populated.min ?? 1);

		const mainNodes = await page.evaluate(
			() => (document.querySelector('#main-content') ?? document.body).querySelectorAll('*').length
		);
		expect(
			mainNodes,
			`${route} at ${viewport.width}px rendered ${mainNodes} nodes — too few to be measuring the real page`
		).toBeGreaterThanOrEqual(MIN_MAIN_NODES);

		await expectNoSidewaysScroll(page, `${route} at ${viewport.width}px`);
	}
}
