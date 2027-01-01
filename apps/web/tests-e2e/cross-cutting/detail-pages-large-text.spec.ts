import type { Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { RUNNER_PUBLIC_ROUTE_ID } from '../fixtures/seeded-data';
import { deleteEvent, deleteRun, insertEvent, insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The parts of a route and a run page that are boxes in a row, at large text
 * on a phone: the stat tiles, the section headings with a button beside them,
 * the splits and the map's whole-view button.
 */

const SEED_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

const TRACK = Array.from({ length: 40 }, (_, i) => ({
	lat: 51.46 + i * 0.0008,
	lng: -0.3,
	ele: 20 + 10 * Math.sin(i / 6),
	ts: new Date(Date.UTC(2026, 4, 2, 9, 0, i * 27)).toISOString(),
}));

function faults(page: Page): Promise<string[]> {
	return page.evaluate(() => {
		const out: string[] = [];
		const range = document.createRange();
		for (const el of document.querySelectorAll<HTMLElement>('.key-stat-value, .key-stat-label')) {
			const tile = el.closest('.key-stat')!.getBoundingClientRect();
			for (const node of el.childNodes) {
				if (node.nodeType !== Node.TEXT_NODE) continue;
				for (const word of node.textContent!.matchAll(/[^\s-]+/g)) {
					range.setStart(node, word.index);
					range.setEnd(node, word.index + word[0].length);
					const lines = new Set([...range.getClientRects()].map((r) => Math.round(r.top)));
					if (lines.size > 1) out.push(`"${word[0]}" is broken over lines`);
					if (range.getBoundingClientRect().right > tile.right) out.push(`"${word[0]}" leaves its tile`);
				}
			}
		}
		for (const button of document.querySelectorAll<HTMLElement>('.hd > .btn, .conditions-header > .btn')) {
			const row = button.parentElement!.getBoundingClientRect();
			if (button.getBoundingClientRect().right > row.right + 1) out.push(`"${button.innerText}" leaves its heading row`);
		}
		const heads = [...document.querySelectorAll('.splits-table th')].map((th) => {
			range.selectNodeContents(th);
			return { text: th.textContent!.trim(), box: range.getBoundingClientRect() };
		});
		heads.slice(1).forEach((head, i) => {
			if (head.box.left - heads[i].box.right < 4) out.push(`"${heads[i].text}" touches "${head.text}"`);
		});
		const icon = document.querySelector('.map-icon-control .material-symbols');
		if (!icon) out.push('no whole-view button');
		else {
			range.selectNodeContents(icon);
			const [glyph, box] = [range.getBoundingClientRect(), icon.closest('button')!.getBoundingClientRect()];
			if (glyph.left < box.left || glyph.right > box.right) out.push('the whole-view icon leaves its button');
		}
		return out;
	});
}

test.describe('a route and a run at large text on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	let runId = '';

	test.beforeEach(async ({ page, context }) => {
		await acceptCookieConsent(context);
		await page.route(
			(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
			(r) => r.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE })
		);
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: '2026-05-02T09:00:00Z',
			duration_s: 1_060,
			distance_m: 3_400,
			track: TRACK,
		});
	});

	test.afterEach(async () => {
		await deleteRun(runId);
	});

	for (const locale of ['en', 'de'] as const) {
		for (const px of [24, 32]) {
			test(`words, buttons and the map icon are whole at ${px / 0.16} % text, ${locale}`, async ({ page }) => {
				await setStorageOnLoad(page, { local: { locale } });
				await openAtTextSize(page, `/routes/${RUNNER_PUBLIC_ROUTE_ID}`, px);
				await expect(page.locator('.conditions-header .btn')).toBeVisible({ timeout: 15_000 });
				await expect(page.locator('.map-icon-control')).toBeAttached({ timeout: 15_000 });
				expect.soft(await faults(page), 'the route page').toEqual([]);

				await openAtTextSize(page, `/runs/${runId}`, px);
				await expect(page.locator('.splits-table th').first()).toBeVisible({ timeout: 15_000 });
				await expect(page.locator('.map-icon-control')).toBeAttached({ timeout: 15_000 });
				expect.soft(await faults(page), 'the run page').toEqual([]);
			});
		}
	}

	test("where a run came from is named in the reader's language", async ({ page }) => {
		await setStorageOnLoad(page, { local: { locale: 'de' } });
		await page.goto(`/runs/${runId}`);
		await expect(page.locator('#main-content')).toContainText('Aufgezeichnet', { timeout: 15_000 });
		await expect(page.locator('#main-content')).not.toContainText('Recorded');
	});

	test("an event's action button stays inside its card", async ({ page }) => {
		await setStorageOnLoad(page, { local: { locale: 'de' } });
		const eventId = await insertEvent({ club_id: SEED_CLUB_ID, author_id: USER_A.id, title: 'River half' });
		try {
			await openAtTextSize(page, `/clubs/richmond-run-club/events/${eventId}`, 32);
			const actions = page.getByTestId('event-actions-trigger');
			await expect(actions).toBeVisible({ timeout: 15_000 });
			const card = (await page.locator('.hero').boundingBox())!;
			const button = (await actions.boundingBox())!;
			expect(button.x).toBeGreaterThanOrEqual(card.x);
			expect(button.x + button.width).toBeLessThanOrEqual(card.x + card.width);

			await actions.click();
			const menu = (await page.getByTestId('event-actions').locator('.action-menu-panel').boundingBox())!;
			expect(menu.x).toBeGreaterThanOrEqual(0);
			expect(menu.x + menu.width).toBeLessThanOrEqual(390);
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('the event form shows the whole date at the usual text size', async ({ page }) => {
		const eventId = await insertEvent({ club_id: SEED_CLUB_ID, author_id: USER_A.id, title: 'River half' });
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await page.getByTestId('event-actions-trigger').click();
			await page.getByTestId('edit-event').click();
			const date = page.locator('.editor-form input[type="date"]').first();
			await expect(date).toBeVisible({ timeout: 15_000 });
			expect((await date.boundingBox())!.width).toBeGreaterThanOrEqual(140);
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('a pair of shoes keeps its name clear of its buttons', async ({ page }) => {
		const admin = getAdminClient();
		const gear = await admin
			.from('gear')
			.insert({ owner_id: USER_A.id, kind: 'shoe', name: 'Pegasus 40', brand: 'Nike', model: 'Pegasus 40' })
			.select('id')
			.single();
		if (gear.error) throw gear.error;
		try {
			await openAtTextSize(page, '/settings/gear', 32);
			const row = page.locator('.gear-row', { hasText: 'Pegasus 40' }).first();
			await expect(row).toBeVisible({ timeout: 15_000 });
			const [main, actions, card] = await Promise.all(
				[row.locator('.gear-main'), row.locator('.gear-actions'), row].map((l) => l.boundingBox())
			);
			const apart = actions!.y >= main!.y + main!.height || actions!.x >= main!.x + main!.width;
			expect(apart).toBe(true);
			expect(main!.width).toBeGreaterThanOrEqual(0.7 * card!.width);
			expect(actions!.x + actions!.width).toBeLessThanOrEqual(card!.x + card!.width);
		} finally {
			await admin.from('gear').delete().eq('id', gear.data.id);
		}
	});

	test("the dashboard's nutrition heading stays clear of what is left to eat", async ({ page }) => {
		await openAtTextSize(page, '/dashboard', 32);
		const left = page.getByTestId('dash-nutrition-budget');
		await expect(left).toBeVisible({ timeout: 15_000 });
		const chip = (await left.boundingBox())!;
		const words = await page.locator('.nutrition-rings-ident .today-label').evaluate((el) => {
			const range = document.createRange();
			range.selectNodeContents(el);
			const box = range.getBoundingClientRect();
			return { right: box.right, bottom: box.bottom };
		});
		expect(chip.x >= words.right || chip.y >= words.bottom).toBe(true);
	});

	test("a park's name keeps its words whole beside the page's action", async ({ page }) => {
		const slug = `e2e-large-text-${Date.now()}`;
		const admin = getAdminClient();
		const park = await admin.from('parks').insert({
			slug,
			name: 'Laurel Ridge State Park',
			kind: 'park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-large-text',
		});
		if (park.error) throw park.error;
		try {
			await openAtTextSize(page, `/parks/us-va/${slug}`, 32);
			await expect(page.getByTestId('park-website')).toBeVisible({ timeout: 15_000 });
			const broken = await page.locator('h1').evaluate((h1) => {
				const range = document.createRange();
				const text = h1.firstChild!;
				return [...text.textContent!.matchAll(/\S+/g)]
					.filter((word) => {
						range.setStart(text, word.index);
						range.setEnd(text, word.index + word[0].length);
						return range.getClientRects().length > 1;
					})
					.map((word) => word[0]);
			});
			expect(broken).toEqual([]);
		} finally {
			await admin.from('parks').delete().eq('slug', slug);
		}
	});
});
