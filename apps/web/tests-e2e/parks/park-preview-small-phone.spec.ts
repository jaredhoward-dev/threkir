import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { openAtTextSize } from '../fixtures/large-text';
import { USER_A } from '../fixtures/users';

/**
 * A small phone at large text: the park page's floating course card leaves
 * the map it describes in sight. The map keeps its two fifths of the screen
 * whatever the text size, a picked course brings it into the space above the
 * card (from a card, and from a shared `?course=` link), and the card's own
 * content is reached by scrolling inside it, its button in sight throughout.
 * On a phone on its side the card stands beside the map. On every screen the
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
			name: `Footbridge and Lake Shore Loop ${TAG}, 10 km (2 laps)`,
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

async function setTextScale(page: Page, percent: number) {
	await page.addStyleTag({ content: `html { font-size: ${percent}%; }` });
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
				await page.goto(PARK_PATH);
				const cards = page.getByTestId('park-course-card');
				await expect(cards).toHaveCount(1, { timeout: 15_000 });
				await expect(page.getByTestId('park-overview-map')).toBeVisible();
				await setTextScale(page, scale);

				await cards.first().locator('button.lc-tap').click();
				const preview = page.getByTestId('park-course-preview');
				await expect(preview).toBeVisible();
				await expectMapClearOfCard(page, what);

				const open = preview.getByTestId('park-course-preview-open');
				await open.scrollIntoViewIfNeeded();
				await expect(open).toBeInViewport({ ratio: 0.95 });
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

	const ROOMS = [
		{ width: 360, height: 640 },
		{ width: 390, height: 844 },
		{ width: 320, height: 568 },
		{ width: 640, height: 360 },
		{ width: 844, height: 390 },
	];

	for (const screen of ROOMS) {
		for (const px of [16, 24, 32]) {
			const what = `${screen.width}x${screen.height} at ${(px / 16) * 100}% browser text`;

			test(`${what}: the name, the button, the map and its whole stack are in sight with a course picked`, async ({
				page,
			}) => {
				await page.setViewportSize(screen);
				await openAtTextSize(page, `${PARK_PATH}?course=10k`, px);
				const preview = page.getByTestId('park-course-preview');
				await expect(preview).toBeVisible({ timeout: 15_000 });
				await expect(page.getByTestId('park-overview-map')).toBeVisible();
				// Moved, so Whole course joins the stack: its tallest.
				await page.getByTestId('park-overview-map-zoom-in').click();
				await expect(page.getByTestId('park-overview-map-whole')).toBeVisible();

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
							stack: ['whole', 'zoom-in', 'zoom-out', 'locate'].map((id) =>
								box(`[data-testid="park-overview-map-${id}"]`),
							),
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

				const { map, card, name, button, stack } = await measure();
				if (screen.width > screen.height) {
					expect(card.right, `${what}: the card stands beside the map`).toBeLessThanOrEqual(map.left + 1);
					expect(card.right - card.left).toBeLessThanOrEqual(screen.width / 2 + 1);
				}
				expect(name.top, `${what}: the card opens at its name`).toBeGreaterThanOrEqual(card.top);
				expect(name.top).toBeLessThan(card.top + 80);
				expect(button.top, `${what}: the button is in the card`).toBeGreaterThan(name.top);
				expect(button.bottom, `${what}: the button is on the screen`).toBeLessThanOrEqual(screen.height + 1);
				expect(button.bottom).toBeLessThanOrEqual(card.bottom + 1);
				for (const b of stack) {
					expect(b.top, `${what}: a map button is above the map`).toBeGreaterThanOrEqual(map.top - 1);
					expect(b.bottom).toBeLessThanOrEqual(map.bottom + 1);
					expect(b.left).toBeGreaterThanOrEqual(map.left - 1);
					expect(b.right).toBeLessThanOrEqual(map.right + 1);
					expect(overlap(b, card), `${what}: the card covers a map button`).toBe(0);
				}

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
