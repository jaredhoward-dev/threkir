import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { openAtTextSize } from '../fixtures/large-text';
import { expectStackOnVisibleMap } from '../fixtures/map-stack';
import { USER_A } from '../fixtures/users';

/**
 * A small phone at large text: the park page's floating course card leaves
 * the map it describes in sight. The map keeps its two fifths of the screen
 * whatever the text size, a picked course brings it into the space above the
 * card (from a card, and from a shared `?course=` link), and the card's own
 * content is reached by scrolling inside it, its button in sight throughout.
 * The card stands beside the rail, and on a phone on its side between the rail
 * and the map, covering neither, and turning the phone brings the map back into view. On every screen the
 * map's button stack stays inside the map and clear of the card.
 *
 * Planted (service role) in one park under a unique slug at (36.1, -80.7),
 * which no seed row or other spec uses, and removed afterwards. The
 * getting-there note is the catalogue's median length, long enough that the
 * card reaches its height limit on these screens at every text size.
 */

const M_PER_DEG_LAT = 111_320;
const LAT = 36.1;
const LNG = -80.7;
const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-small-phone-park-${TAG}`;
const PARK_NAME = `E2E Small Phone State Park ${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;
const SEGMENT_NAME = 'Footbridge and Lake Shore Loop from the Ranger Station, 10 km (2 laps)';
const START_NOTE =
	'Park in the lot at the end of the lake road, past the ranger station. Walk east on the gravel path about 400 m to the trail sign, turn right and follow the blue blazes to the start line by the footbridge. Gates open at 8 a.m.';

const SCREENS = [
	{ width: 320, height: 568 },
	{ width: 360, height: 640 },
];
const TEXT_SCALES = [100, 125, 150, 200];

let parkId: string | null = null;
let segmentId: string | null = null;

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: PARK_NAME,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	const seg = await admin
		.from('global_segments')
		.insert({
			name: SEGMENT_NAME,
			waypoints: [
				{ lat: LAT, lng: LNG },
				{ lat: LAT + 800 / M_PER_DEG_LAT, lng: LNG },
				{ lat: LAT + 800 / M_PER_DEG_LAT, lng: LNG + 0.005 },
				{ lat: LAT, lng: LNG },
			],
			distance_m: 10_000,
			elevation_m: 120,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (seg.error) throw seg.error;
	segmentId = seg.data.id;
	const course = await admin.from('park_courses').insert({
		park_id: parkId,
		global_segment_id: segmentId,
		slug: '10k',
		course_shape: 'loop',
		geometry_source: 'osm',
		checkpoints: [],
		laps: 2,
		route_guide: {
			version: 1,
			lang: 'en',
			getting_there: START_NOTE,
			steps: [
				{ kind: 'start', at_m: 0, name: 'Lake Trail' },
				{ kind: 'finish', at_m: 10_000 },
			],
		},
	});
	if (course.error) throw course.error;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId);
});

function boxes(page: Page) {
	return page.evaluate(() => {
		const map = document.querySelector('.map-frame')?.getBoundingClientRect();
		const card = document.querySelector('[data-testid="park-course-preview"]')?.getBoundingClientRect();
		return {
			mapTop: map?.top ?? NaN,
			mapBottom: map?.bottom ?? NaN,
			mapHeight: map?.height ?? NaN,
			cardTop: card?.top ?? NaN,
			cardBottom: card?.bottom ?? NaN,
			screen: window.innerHeight,
		};
	});
}

/** The whole map sits between the top of the screen and the top of the card. */
async function expectMapClearOfCard(page: Page, what: string) {
	await expect
		.poll(
			async () => {
				const b = await boxes(page);
				return b.mapTop >= -1 && b.mapBottom <= b.cardTop + 1;
			},
			{ message: `${what}: the card covers the map`, timeout: 10_000 },
		)
		.toBe(true);
	const b = await boxes(page);
	expect(b.mapHeight, `${what}: the map keeps a third of the screen`).toBeGreaterThanOrEqual(b.screen / 3);
	expect(b.cardBottom, `${what}: the card ends at the foot of the screen`).toBeLessThanOrEqual(b.screen + 1);
}

const STACK = { map: '.map-frame', idPrefix: 'park-overview-map' };

/** The card's button keeps the same room on both sides. */
async function expectButtonEvenlyInset(page: Page, what: string) {
	const card = (await page.getByTestId('park-course-preview').boundingBox())!;
	const button = (await page.getByTestId('park-course-preview-directions').boundingBox())!;
	const start = button.x - card.x;
	const end = card.x + card.width - (button.x + button.width);
	expect(Math.abs(start - end), `${what}: the button sits ${start} px in at its start, ${end} at its end`).toBeLessThanOrEqual(1);
}

test.describe('park course preview on a small phone at large text', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const screen of SCREENS) {
		for (const scale of TEXT_SCALES) {
			const what = `${screen.width}x${screen.height} at ${scale}% text`;

			test(`${what}: a picked course's map stays clear of the card, and the card's actions are reached`, async ({
				page,
			}) => {
				await page.setViewportSize(screen);
				await openAtTextSize(page, PARK_PATH, (16 * scale) / 100);
				const cards = page.getByTestId('park-course-card');
				await expect(cards).toHaveCount(1, { timeout: 15_000 });
				await expect(page.getByTestId('park-overview-map')).toBeVisible();

				await cards.first().locator('button.lc-tap').click();
				const preview = page.getByTestId('park-course-preview');
				await expect(preview).toBeVisible();
				await expectMapClearOfCard(page, what);
				expect(
					await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth),
					`${what}: the page is no wider than the screen`,
				).toBeLessThanOrEqual(0);
				await page.getByTestId('park-overview-map-zoom-in').click();
				await expect(page.getByTestId('park-overview-map-whole')).toBeAttached();
				await expectStackOnVisibleMap(page, STACK, what);
				await expectButtonEvenlyInset(page, what);

				const open = preview.getByTestId('park-course-preview-open');
				// At large text the name can be taller than the card's scroll area, so
				// its first and last lines are each brought into sight.
				for (const edge of ['start', 'end'] as const) {
					const inSight = await open.evaluate((el, block) => {
						el.scrollIntoView({ block });
						const lines = el.getClientRects();
						const line = block === 'start' ? lines[0] : lines[lines.length - 1];
						const y = block === 'start' ? line.top + 8 : line.bottom - 8;
						return el.contains(document.elementFromPoint(line.left + 8, y));
					}, edge);
					expect(inSight, `${what}: the ${edge} of the course's name is reached`).toBe(true);
				}
				const directions = preview.getByTestId('park-course-preview-directions');
				await directions.scrollIntoViewIfNeeded();
				await expect(directions).toBeInViewport({ ratio: 0.95 });
				const close = preview.getByTestId('park-course-preview-close');
				await close.scrollIntoViewIfNeeded();
				await expect(close).toBeInViewport({ ratio: 0.95 });
				await expectMapClearOfCard(page, `${what}, after scrolling the card`);
			});
		}

		test(`${screen.width}x${screen.height}: a course card that takes focus under the floating card scrolls clear of it`, async ({
			page,
		}) => {
			await page.setViewportSize(screen);
			await page.goto(PARK_PATH);
			const cards = page.getByTestId('park-course-card');
			await expect(cards).toHaveCount(1, { timeout: 15_000 });
			const scrollPadding = () =>
				page.evaluate(() => getComputedStyle(document.documentElement).scrollPaddingBottom);
			expect(['auto', '0px']).toContain(await scrollPadding());

			const tap = cards.first().locator('button.lc-tap');
			await tap.click();
			const preview = page.getByTestId('park-course-preview');
			await expect(preview).toBeVisible();
			await expectMapClearOfCard(page, `${screen.width}x${screen.height}`);
			await expect
				.poll(async () => {
					const height = await preview.evaluate((el) => (el as HTMLElement).offsetHeight);
					return (await scrollPadding()) === `${height}px`;
				})
				.toBe(true);

			await tap.focus();
			await expect
				.poll(
					async () => {
						const card = await tap.boundingBox();
						const over = await preview.boundingBox();
						return card !== null && over !== null && card.y + card.height > 0 && card.y + card.height <= over.y + 1;
					},
					{ message: 'the focused course card is under the floating card' },
				)
				.toBe(true);

			await preview.getByTestId('park-course-preview-close').click();
			await expect(preview).toBeHidden();
			await expect.poll(scrollPadding).toBe('0px');
		});

		test(`${screen.width}x${screen.height}: a shared link to a picked course opens with the map clear of the card`, async ({
			page,
		}) => {
			await page.setViewportSize(screen);
			await page.goto(`${PARK_PATH}?course=10k`);
			await expect(page.getByTestId('park-course-preview')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('park-overview-map')).toBeVisible();
			await expectMapClearOfCard(page, `${screen.width}x${screen.height} from a link`);
		});
	}

	for (const { width, height, px } of [
		{ width: 640, height: 360, px: 16 },
		{ width: 320, height: 568, px: 16 },
		{ width: 360, height: 640, px: 16 },
		{ width: 360, height: 640, px: 20 },
		{ width: 390, height: 844, px: 16 },
		{ width: 390, height: 844, px: 20 },
	]) {
		const what = `${width}x${height} at ${(px / 16) * 100}% browser text`;

		test(`${what}: with a course picked, Tab never lands on something the card covers`, async ({ page }) => {
			await page.setViewportSize({ width, height });
			await openAtTextSize(page, `${PARK_PATH}?course=10k`, px);
			const preview = page.getByTestId('park-course-preview');
			await expect(preview).toBeVisible({ timeout: 15_000 });

			await page.evaluate(() => (document.activeElement as HTMLElement | null)?.blur());
			const railStops = new Set<string>();
			const hidden: string[] = [];
			let reachedCard = false;
			for (let i = 0; i < 80 && !reachedCard; i++) {
				await page.keyboard.press('Tab');
				const stop = await page.evaluate(async () => {
					await new Promise((done) => requestAnimationFrame(done));
					const el = document.activeElement as HTMLElement;
					const r = el.getBoundingClientRect();
					const card = document.querySelector('[data-testid="park-course-preview"]')!;
					const rail = !!el.closest('.sidebar');
					const top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
					return {
						name: el.getAttribute('aria-label') ?? el.textContent!.trim().slice(0, 40),
						rail,
						card: card.contains(el),
						covered: !card.contains(el) && card.contains(top),
						outOfSight: rail && !el.contains(top),
					};
				});
				if (stop.rail) railStops.add(stop.name);
				// Turned, the rail is taller than the screen on every page (followups).
				if (stop.covered || (stop.outOfSight && height > width)) hidden.push(stop.name);
				reachedCard = stop.card;
			}
			const links = await page.locator('.app-shell .sidebar').locator('a:visible, button:visible').count();
			expect(railStops.size, 'every link of the rail was reached').toBe(links);
			expect(links).toBeGreaterThan(3);
			expect(reachedCard, 'the walk reached the card').toBe(true);
			expect(hidden, 'focus went under the card').toEqual([]);

			const rail = (await page.locator('.app-shell .sidebar').boundingBox())!;
			const card = (await preview.boundingBox())!;
			expect(card.x, 'the card stands beside the rail').toBeGreaterThanOrEqual(rail.x + rail.width - 1);
		});
	}

	test('turning the phone with a course picked brings its map back into view, and a small resize does not scroll', async ({
		page,
	}) => {
		const mapInSight = () =>
			page.evaluate(() => {
				const map = document.querySelector('.map-frame')!.getBoundingClientRect();
				const card = document.querySelector('[data-testid="park-course-preview"]')!.getBoundingClientRect();
				const foot = card.right <= map.left + 1 ? window.innerHeight : card.top;
				return map.top >= -1 && map.bottom <= foot + 1;
			});
		await page.setViewportSize({ width: 390, height: 844 });
		await page.goto(`${PARK_PATH}?course=10k`);
		await expect(page.getByTestId('park-course-preview')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-overview-map')).toBeVisible();
		await expect.poll(mapInSight).toBe(true);
		for (const [width, height] of [
			[844, 390],
			[390, 844],
		]) {
			// Read down to the list, so the map is out of sight as the phone turns.
			await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
			await expect.poll(mapInSight).toBe(false);
			await page.setViewportSize({ width, height });
			await expect.poll(mapInSight, { message: `the map is in view at ${width}x${height}` }).toBe(true);
		}

		await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
		await expect.poll(mapInSight).toBe(false);
		await page.setViewportSize({ width: 390, height: 780 });
		// Longer than a smooth scroll takes to leave its place.
		await page.waitForTimeout(700);
		expect(await mapInSight(), 'an address bar opening does not move the page').toBe(false);
	});

	test('the heading taking another line as the page scrolls to the map still leaves the whole map in sight', async ({
		page,
	}) => {
		await page.emulateMedia({ reducedMotion: 'no-preference' });
		await page.addInitScript(() => {
			const scroll = Element.prototype.scrollIntoView;
			let grown = false;
			Element.prototype.scrollIntoView = function (options) {
				scroll.call(this, options);
				if (grown || !this.classList.contains('map-frame')) return;
				grown = true;
				requestAnimationFrame(() => {
					document.querySelector('h1')!.style.paddingBlockEnd = '48px';
					document.documentElement.dataset.grown = '';
				});
			};
		});
		await page.setViewportSize({ width: 360, height: 640 });
		await page.goto(`${PARK_PATH}?course=10k`);
		await expect(page.locator('html[data-grown]')).toBeAttached({ timeout: 15_000 });
		await expect
			.poll(() =>
				page.evaluate(() => {
					const map = document.querySelector('.map-frame')!.getBoundingClientRect();
					const card = document.querySelector('[data-testid="park-course-preview"]')!.getBoundingClientRect();
					return map.top >= -1 && map.bottom <= card.top + 1;
				}),
			)
			.toBe(true);
	});

	const ROOMS = [
		{ width: 360, height: 640 },
		{ width: 390, height: 844 },
		{ width: 320, height: 568 },
		{ width: 640, height: 360 },
		{ width: 844, height: 390 },
		{ width: 667, height: 375 },
		{ width: 568, height: 320 },
	];

	for (const screen of ROOMS) {
		for (const px of [16, 24, 32]) {
			const what = `${screen.width}x${screen.height} at ${(px / 16) * 100}% browser text`;

			test(`${what}: the name, the button, the map and its whole stack are in sight with a course picked`, async ({
				page,
			}) => {
				// The page glides to the map; a machine set to reduce motion would jump.
				await page.emulateMedia({ reducedMotion: 'no-preference' });
				await page.setViewportSize(screen);
				await openAtTextSize(page, `${PARK_PATH}?course=10k`, px);
				const preview = page.getByTestId('park-course-preview');
				await expect(preview).toBeVisible({ timeout: 15_000 });
				await expect(page.getByTestId('park-overview-map')).toBeVisible();
				// Moved, so Whole course joins the stack: its tallest. On the smallest
				// phone turned at large text, the lines the map credit takes in the
				// device's own font decide whether it has room; locate always does.
				await page.getByTestId('park-overview-map-zoom-in').click();
				const tight = screen.width === 568 && px > 16;
				await expect(page.getByTestId(`park-overview-map-${tight ? 'locate' : 'whole'}`)).toBeVisible();

				const measure = () =>
					page.evaluate(() => {
						const box = (selector: string) => {
							const r = document.querySelector(selector)!.getBoundingClientRect();
							return { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
						};
						return {
							map: box('.map-frame'),
							card: box('[data-testid="park-course-preview"]'),
							name: box('#park-preview-title'),
							button: box('[data-testid="park-course-preview-directions"]'),
						};
					});
				const overlap = (a: { left: number; top: number; right: number; bottom: number }, b: typeof a) =>
					Math.max(0, Math.min(a.right, b.right) - Math.max(a.left, b.left)) *
					Math.max(0, Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top));
				// The page scrolls the map into the room the card leaves, so wait for it to land.
				await expect
					.poll(
						async () => {
							const b = await measure();
							return b.map.top >= -1 && b.map.bottom <= screen.height + 1 && overlap(b.map, b.card) <= screen.width;
						},
						{ message: `${what}: the whole map is on the screen, clear of the card`, timeout: 10_000 },
					)
					.toBe(true);

				const { map, card, name, button } = await measure();
				if (screen.width > screen.height) {
					expect(card.right, `${what}: the card stands beside the map`).toBeLessThanOrEqual(map.left + 1);
					expect(card.right - card.left).toBeLessThanOrEqual(screen.width / 2 + 1);
					const rail = (await page.locator('.app-shell .sidebar').boundingBox())!;
					expect(card.left, `${what}: the card stands beside the rail`).toBeGreaterThanOrEqual(rail.x + rail.width - 1);
				}
				expect(name.top, `${what}: the card opens at its name`).toBeGreaterThanOrEqual(card.top);
				expect(name.top).toBeLessThan(card.top + 80);
				expect(button.top, `${what}: the button is in the card`).toBeGreaterThan(name.top);
				expect(button.bottom, `${what}: the button is on the screen`).toBeLessThanOrEqual(screen.height + 1);
				expect(button.bottom).toBeLessThanOrEqual(card.bottom + 1);
				await expect(page.getByTestId('park-overview-map-locate')).toBeVisible();
				await expectStackOnVisibleMap(page, STACK, what);
				await expectButtonEvenlyInset(page, what);

				// The last words of the card scroll into sight over the button.
				const last = preview.getByTestId('park-course-preview-start');
				await last.evaluate((el) => el.scrollIntoView({ block: 'end' }));
				const end = (await last.boundingBox())!;
				const after = await measure();
				expect(end.y + end.height, `${what}: the note ends above the button`).toBeLessThanOrEqual(after.button.top + 1);
				expect(after.button.bottom).toBeLessThanOrEqual(screen.height + 1);
			});
		}
	}
});
