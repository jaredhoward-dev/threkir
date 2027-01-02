import type { Locator, Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { brokenIcons, cutFieldValues, itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { STATIC_ROUTES } from '../fixtures/reflow';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';
import { pickRunAction } from '../fixtures/run-actions.ts';

/**
 * Dialogs and opened menus at large text (WCAG 1.4.4, 1.4.10). The route sweep
 * in large-text-reflow.spec.ts measures pages with nothing open. The page
 * behind is that sweep's business, so only what opening the surface adds counts
 * here.
 */
const SCREENS = [
	{ width: 320, height: 640, px: 32 },
	{ width: 390, height: 844, px: 24 },
	{ width: 640, height: 360, px: 32 }
];

/** A menu hangs from wherever its trigger is, so it can miss the screen at any text size. */
const MENU_SCREENS = [...SCREENS, { width: 390, height: 844, px: 16 }];

interface Surface {
	name: string;
	route: string;
	/** What the route draws once its own read has landed. */
	shows: string;
	open: (page: Page) => Promise<void>;
	/** The button the dialog is there for. */
	main: RegExp;
}

const DIALOGS: Surface[] = [
	{
		name: 'log a gym workout',
		route: '/gym',
		shows: STATIC_ROUTES['/gym'],
		open: (page) => page.getByTestId('gym-log').click(),
		main: /^Save workout$/
	},
	{
		name: 'new training plan',
		route: '/plans',
		shows: STATIC_ROUTES['/plans'],
		open: (page) => page.getByTestId('plans-new').click(),
		main: /^Create plan$/
	},
	{
		name: 'add a run',
		route: '/runs',
		shows: STATIC_ROUTES['/runs'],
		open: (page) => page.getByTestId('runs-add').click(),
		main: /^(Save|Add) run$/
	},
	{
		name: 'pick run dates',
		route: '/runs',
		shows: STATIC_ROUTES['/runs'],
		open: async (page) => {
			await page.getByTestId('runs-date-range').selectOption('custom');
		},
		main: /^Apply$/
	},
	{
		name: 'confirm making a run private',
		route: `/runs/${RUNNER_PUBLIC_RUN_ID}`,
		shows: '[data-testid="run-actions-trigger"]',
		open: (page) => pickRunAction(page, 'run-make-private'),
		main: /^Make private$/
	},
	{
		name: 'new session plan',
		route: '/sessions',
		shows: STATIC_ROUTES['/sessions'],
		open: (page) => page.locator('#main-content').getByRole('button', { name: /new session/i }).first().click(),
		main: /^Save/
	},
	{
		name: 'confirm deleting a club',
		route: '/clubs/richmond-run-club',
		shows: '[data-testid="club-invite-card"]',
		open: (page) => page.getByRole('button', { name: 'Delete club' }).click(),
		main: /^Delete$/
	},
	{
		name: 'confirm deleting the account, with its typed word',
		route: '/settings/account',
		shows: '.identity-list',
		open: (page) => page.getByRole('button', { name: 'Delete Account' }).click(),
		main: /delete/i
	},
	{
		name: 'add shoes',
		route: '/settings/gear',
		shows: '#gear-rotation-name',
		open: (page) => page.getByRole('button', { name: /(New|Add) shoes$/ }).first().click(),
		main: /^(Save|Add|Create)/
	}
];

const MENUS: Omit<Surface, 'main'>[] = [
	{
		name: 'log',
		route: '/history',
		shows: STATIC_ROUTES['/history'],
		open: (page) => page.locator('#main-content .action-menu-trigger').first().click()
	},
	{
		name: 'club actions',
		route: '/clubs/richmond-run-club',
		shows: '[data-testid="club-invite-card"]',
		open: (page) => page.getByTestId('club-actions-trigger').click()
	},
	{
		name: 'gym workout actions',
		route: '/gym/a2000001-0000-0000-0000-000000000003',
		shows: '[data-testid="gym-actions-trigger"]',
		open: (page) => page.getByTestId('gym-actions-trigger').click()
	},
	{
		name: 'plan row actions',
		route: '/plans',
		shows: STATIC_ROUTES['/plans'],
		open: (page) => page.locator('#main-content .action-menu-trigger').first().click()
	}
];

/**
 * Text and controls in `box` that stick out of it sideways, words broken over
 * lines, and what a box inside it cuts. A dialog's own body does not count as
 * a sideways scroller.
 */
function cutInside(box: Locator): Promise<string[]> {
	return box.evaluate((root) => {
		const edge = root.getBoundingClientRect();
		const found = new Set<string>();
		const label = (el: Element) => `${el.tagName.toLowerCase()}.${[...el.classList].join('.')}`;
		const check = (el: Element, r: DOMRect, what: string, isText: boolean) => {
			if (r.width <= 1 || r.height <= 1) return;
			for (let clip = isText ? el : el.parentElement; clip && clip !== root; clip = clip.parentElement) {
				const cs = getComputedStyle(clip);
				const c = clip.getBoundingClientRect();
				if (c.width <= 1 || c.height <= 1) return;
				const sideways = r.right > c.right + 1 || r.left < c.left - 1;
				if (sideways && /auto|scroll/.test(cs.overflowX) && !clip.matches('.modal-body')) return;
				const tall = r.bottom > c.bottom + 1 || r.top < c.top - 1;
				if (isText && /auto|scroll/.test(cs.overflowY)) {
					if (sideways) found.add(`${what} wider than ${label(clip)}`);
					break;
				}
				if (!isText) continue;
				const hides = cs.overflowX !== 'visible' || cs.overflowY !== 'visible';
				if (hides ? sideways || tall : sideways && clip.matches('button, a')) {
					found.add(`${what} cut by ${label(clip)}`);
				}
			}
			if (r.right > edge.right + 1 || r.left < edge.left - 1) {
				found.add(`${what} from ${r.left.toFixed(0)} to ${r.right.toFixed(0)}, box ${edge.left.toFixed(0)} to ${edge.right.toFixed(0)}`);
			}
		};
		for (const el of root.querySelectorAll('*')) {
			if (el.closest('.material-symbols, option') || !el.checkVisibility({ visibilityProperty: true })) continue;
			check(el, el.getBoundingClientRect(), label(el), false);
			for (const node of el.childNodes) {
				if (node.nodeType !== Node.TEXT_NODE || !node.textContent?.trim()) continue;
				const range = document.createRange();
				range.selectNodeContents(node);
				check(el, range.getBoundingClientRect(), `"${node.textContent.trim().slice(0, 40)}"`, true);
				if (getComputedStyle(el).hyphens === 'auto') continue;
				for (const word of node.textContent.matchAll(/\p{L}{2,}/gu)) {
					range.setStart(node, word.index);
					range.setEnd(node, word.index + word[0].length);
					const lines = new Set([...range.getClientRects()].map((r) => Math.round(r.top)));
					if (lines.size > 1) found.add(`"${word[0]}" is broken over ${lines.size} lines`);
				}
			}
		}
		for (const el of root.querySelectorAll('*:not(.modal-body, textarea)')) {
			if (!/auto|scroll/.test(getComputedStyle(el).overflowY)) continue;
			if (el.clientHeight < Math.min(el.scrollHeight - 1, innerHeight / 4)) {
				found.add(`${label(el)} shows ${el.clientHeight} of ${el.scrollHeight} px`);
			}
		}
		const body = root.querySelector('.modal-body');
		if (body && body.scrollWidth > body.clientWidth + 1) {
			found.add(`the body scrolls sideways, ${body.scrollWidth} in ${body.clientWidth}`);
		}
		return [...found];
	});
}

/** Scrolls as a finger can, then says what still keeps the item from being seen whole. */
function keptFrom(item: Locator): Promise<string> {
	return item.evaluate((el) => {
		el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
		for (let up = el.parentElement; up && up !== document.body; up = up.parentElement) {
			const cs = getComputedStyle(up);
			if (cs.overflowY === 'hidden' && up.scrollTop > 1) return `only by moving ${up.className}`;
		}
		const r = el.getBoundingClientRect();
		const { innerWidth: w, innerHeight: h } = window;
		if (r.top < -1 || r.bottom > h + 1 || r.left < -1 || r.right > w + 1) {
			return `off the screen: ${r.left.toFixed(0)},${r.top.toFixed(0)} to ${r.right.toFixed(0)},${r.bottom.toFixed(0)}`;
		}
		const middle = { x: (r.left + r.right) / 2, y: (r.top + r.bottom) / 2 };
		for (const [x, y] of [
			[middle.x, r.top + 3],
			[middle.x, r.bottom - 3],
			[r.left + 3, middle.y],
			[r.right - 3, middle.y]
		]) {
			const hit = document.elementFromPoint(x, y);
			if (!hit || !(el.contains(hit) || hit.contains(el))) return `covered by ${hit?.className}`;
		}
		return '';
	});
}

async function openSurface(page: Page, surface: Omit<Surface, 'main'>, px: number) {
	await openAtTextSize(page, surface.route, px, surface.shows);
	const before = { ...(await itemsWiderThanScreen(page)), icons: await brokenIcons(page) };
	await surface.open(page);
	return async () => {
		const after = await itemsWiderThanScreen(page);
		const selector = (line: string) => line.split('  width ')[0];
		const known = new Set(before.wide.map(selector));
		expect.soft(after.wide.filter((l) => !known.has(selector(l))), 'wider than the screen').toEqual([]);
		const icons = (await brokenIcons(page)).filter((i) => !before.icons.includes(i));
		expect.soft(icons, 'icons cut or broken').toEqual([]);
	};
}

test.use({ storageState: USER_A.storageStatePath });

test.beforeEach(async ({ context }) => {
	await acceptCookieConsent(context);
});

for (const { width, height, px } of SCREENS) {
	test.describe(`${px / 0.16} % text on ${width} x ${height}`, () => {
		test.use({ viewport: { width, height } });

		for (const surface of DIALOGS) {
			test(`dialog: ${surface.name}`, async ({ page }) => {
				const fitsScreen = await openSurface(page, surface, px);
				const dialog = page.getByRole('dialog');
				await expect(dialog).toBeVisible();
				await fitsScreen();

				const room = await dialog.evaluate((el) => {
					const r = el.getBoundingClientRect();
					const body = el.querySelector('.modal-body')!;
					const pinned = [...body.querySelectorAll('*')].filter((e) => {
						const cs = getComputedStyle(e);
						return cs.position === 'sticky' && cs.bottom !== 'auto';
					});
					const bars = pinned.reduce((sum, e) => sum + e.getBoundingClientRect().height, 0);
					return {
						inside: r.left >= 0 && r.top >= 0 && r.right <= innerWidth && r.bottom <= innerHeight,
						side: innerWidth - r.width,
						body: body.clientHeight - bars,
						wanted: Math.min(body.scrollHeight, innerHeight * 0.4)
					};
				});
				expect.soft(room.inside, 'the dialog is inside the screen').toBe(true);
				expect.soft(room.side, 'the space beside the dialog does not grow with the text').toBeLessThanOrEqual(42);
				expect.soft(room.body, 'room left for the content').toBeGreaterThanOrEqual(room.wanted);

				expect.soft(await cutInside(dialog), 'cut or too wide').toEqual([]);
				expect.soft(await cutFieldValues(page), 'field values cut').toEqual([]);
				expect.soft(await keptFrom(dialog.getByRole('heading', { level: 2 }).first()), 'title').toBe('');
				expect.soft(await keptFrom(dialog.getByRole('button', { name: surface.main }).last()), 'main button').toBe('');
				expect.soft(await keptFrom(dialog.locator('.modal-close')), 'close button').toBe('');

				const stops = await dialog
					.locator('a[href], button:enabled, input:enabled, select:enabled, textarea:enabled')
					.count();
				for (let i = 0; i < Math.min(stops, 60) + 2; i++) {
					await page.keyboard.press('Tab');
					expect(await page.evaluate(() => !!document.activeElement?.closest('[role="dialog"]'))).toBe(true);
				}
				await page.keyboard.press('Shift+Tab');
				expect(await page.evaluate(() => !!document.activeElement?.closest('[role="dialog"]'))).toBe(true);
				await page.keyboard.press('Escape');
				await expect(dialog).toHaveCount(0);
			});
		}
	});
}

// A phase name is longer than its share of the row on a phone at ordinary text.
for (const { locale, width, px } of [
	{ locale: 'en', width: 320, px: 16 },
	{ locale: 'en', width: 360, px: 16 },
	{ locale: 'de', width: 390, px: 16 },
	{ locale: 'de', width: 390, px: 24 }
]) {
	test.describe(`a new plan's weeks [${locale}] at ${px / 0.16} % on ${width} px`, () => {
		test.use({ viewport: { width, height: 844 } });

		test('no word lies over another', async ({ page }) => {
			await setStorageOnLoad(page, { local: { locale } });
			await openAtTextSize(page, '/plans', px, STATIC_ROUTES['/plans']);
			await page.getByTestId('plans-new').click();
			const rows = page.getByRole('dialog').locator('.week-row');
			await expect(rows.first()).toBeVisible();
			const met = await rows.evaluateAll((all) =>
				all.flatMap((row) => {
					const walk = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
					const words: { text: string; r: DOMRect }[] = [];
					while (walk.nextNode()) {
						const text = walk.currentNode.textContent?.trim();
						if (!text) continue;
						const range = document.createRange();
						range.selectNodeContents(walk.currentNode);
						words.push({ text, r: range.getBoundingClientRect() });
					}
					return words.flatMap((a, i) =>
						words
							.slice(i + 1)
							.filter(
								(b) =>
									a.r.left < b.r.right - 1 &&
									b.r.left < a.r.right - 1 &&
									a.r.top < b.r.bottom - 1 &&
									b.r.top < a.r.bottom - 1
							)
							.map((b) => `"${a.text}" over "${b.text}"`)
					);
				})
			);
			expect(met).toEqual([]);
		});
	});
}

for (const { width, height, px } of MENU_SCREENS) {
	test.describe(`${px / 0.16} % text on ${width} x ${height}`, () => {
		test.use({ viewport: { width, height } });

		if (width < 640) {
			test('the routes view menu', async ({ page }) => {
				const fitsScreen = await openSurface(
					page,
					{
						name: 'routes view',
						route: '/routes',
						shows: STATIC_ROUTES['/routes'],
						open: (p) => p.getByTestId('routes-view-menu-button').click()
					},
					px
				);
				const list = page.locator('#routes-view-menu-list');
				await expect(list).toBeVisible();
				await fitsScreen();
				expect.soft(await cutInside(list), 'cut or too wide').toEqual([]);
				for (const link of await list.getByRole('link').all()) {
					expect.soft(await keptFrom(link)).toBe('');
				}
			});
		}

		for (const surface of MENUS) {
			test(`menu: ${surface.name}`, async ({ page }) => {
				const fitsScreen = await openSurface(page, surface, px);
				const menu = page.getByRole('menu');
				await expect(menu).toBeVisible();
				await fitsScreen();
				expect.soft(await cutInside(menu), 'cut or too wide').toEqual([]);

				const items = menu.getByRole('menuitem');
				const count = await items.count();
				expect(count).toBeGreaterThan(0);
				for (let i = 0; i < count; i++) {
					await expect(items.nth(i)).toBeFocused();
					expect.soft(await keptFrom(items.nth(i)), `item ${i + 1}`).toBe('');
					await page.keyboard.press('ArrowDown');
				}
				await expect(items.first()).toBeFocused();
				await page.keyboard.press('Escape');
				await expect(menu).toHaveCount(0);
			});
		}
	});
}

/** Panels that hang from a button: each has a screen it left before it was kept on the page. */
const HANGING: { name: string; route: string; shows: string; trigger: string; panel: string }[] = [
	{
		name: 'the routes view menu',
		route: '/routes',
		shows: STATIC_ROUTES['/routes'],
		trigger: '[data-testid="routes-view-menu-button"]',
		panel: '#routes-view-menu-list'
	},
	{
		name: 'the park courses tip',
		route: '/parks?view=list',
		shows: '[data-testid="parks-region"]',
		trigger: '[data-testid="parks-how-it-works"]',
		panel: '[data-testid="parks-how-it-works-panel"]'
	},
	{
		name: 'the Strava import tip',
		route: '/settings/integrations',
		shows: '[data-testid="info-strava-bulk"]',
		trigger: '[data-testid="info-strava-bulk"]',
		panel: '[data-testid="info-strava-bulk-panel"]'
	},
	{
		name: 'the list of help guides',
		route: '/clubs/richmond-run-club',
		shows: '[data-testid="club-invite-card"]',
		trigger: 'details.help-link-menu > summary',
		panel: 'details.help-link-menu > ul'
	}
];

for (const { name, route, shows, trigger, panel } of HANGING) {
	test(`${name} stays on the page, beside the side menu`, async ({ page }) => {
		for (const { width, height, px } of [
			{ width: 320, height: 640, px: 16 },
			{ width: 320, height: 640, px: 32 },
			{ width: 360, height: 800, px: 20 },
			{ width: 412, height: 900, px: 24 },
			{ width: 640, height: 360, px: 24 }
		]) {
			await page.setViewportSize({ width, height });
			await openAtTextSize(page, route, px, shows);
			for (const dir of ['ltr', 'rtl']) {
				const at = `${width} px, ${px / 0.16} %, ${dir}`;
				await page.evaluate((d) => (document.documentElement.dir = d), dir);
				await page.locator(trigger).click();
				const hung = page.locator(panel);
				await expect(hung).toBeVisible();
				const outside = () =>
					hung.evaluate((el) => {
						const box = el.getBoundingClientRect();
						const main = el.closest('#main-content')!.getBoundingClientRect();
						return box.left < main.left || box.right > main.right
							? `${box.left.toFixed(0)} to ${box.right.toFixed(0)}, page ${main.left.toFixed(0)} to ${main.right.toFixed(0)}`
							: '';
					});
				await expect.soft.poll(outside, { message: at, timeout: 1_000 }).toBe('');
				expect.soft(await cutInside(hung), at).toEqual([]);
				await page.locator(trigger).click();
				await expect(hung).toBeHidden();
			}
		}
	});
}

for (const { width, px } of [
	{ width: 320, px: 16 },
	{ width: 360, px: 20 }
]) {
	test.describe(`a session movement at ${px / 0.16} % on ${width} px`, () => {
		test.use({ viewport: { width, height: 844 } });

		test('its last row of buttons is whole', async ({ page }) => {
			await openAtTextSize(page, '/sessions', px, STATIC_ROUTES['/sessions']);
			await page.locator('#main-content').getByRole('button', { name: /new session/i }).first().click();
			const dialog = page.getByRole('dialog');
			const remove = dialog.getByRole('button', { name: 'Remove movement' });
			expect.soft(await keptFrom(remove)).toBe('');
			expect.soft(await cutInside(dialog), 'cut or too wide').toEqual([]);
		});
	});
}
