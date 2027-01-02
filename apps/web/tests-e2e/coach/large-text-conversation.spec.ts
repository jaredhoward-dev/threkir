import type { Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import type { MockRoute } from '../fixtures/mock-route';
import { USER_A } from '../fixtures/users';

/**
 * How much of the screen the Coach conversation gets, on a phone and in a short
 * window, up to the browser's 200 % text (WCAG 1.4.4). The heading, the chat's
 * header, the composer and the guided runs left it about 100 px of an upright phone
 * and 32 px of a 1024 × 600 window. There the page scrolls as one and the
 * composer stays; the chat list opens above the chat, not beside it, and does so
 * wherever the chat column is too narrow for both.
 */
test.use({ storageState: USER_A.storageStatePath });

const LINES = 24;

/** The conversation once it has been read: its opening suggestions, or its messages. */
const CONVERSATION = '.primer, .bubble';

/** Px of the screen the conversation is drawn on, and where the composer sits. */
function seen(page: Page) {
	return page.evaluate(() => {
		const log = document.querySelector('.scroll[role="log"]')!.getBoundingClientRect();
		const pane = document.querySelector('.coach-pane')!.getBoundingClientRect();
		const composer = document.querySelector('form.composer')!.getBoundingClientRect();
		const clipped = getComputedStyle(document.querySelector('.coach-pane')!).overflowY !== 'visible';
		const header = document.querySelector('.chat > header')!.getBoundingClientRect();
		const top = Math.max(log.top, 0, header.bottom, clipped ? pane.top : 0);
		return {
			log: Math.round(Math.min(log.bottom, composer.top, innerHeight) - top),
			composerBottom: Math.round(composer.bottom),
			height: innerHeight,
		};
	});
}

async function ask(page: Page) {
	await page.locator('form.composer textarea').fill('e2e large text');
	await page.locator('form.composer button[type="submit"]').click();
	await expect(page.locator('.bubble', { hasText: `Line ${LINES} of` })).toBeVisible({ timeout: 10_000 });
}

async function answerInLines(page: Page, mockRoute: MockRoute) {
	await mockRoute(page, '**/api/coach', (route) =>
		route.fulfill({
			status: 200,
			contentType: 'text/event-stream',
			body: [
				`event: meta\ndata: ${JSON.stringify({ tier: 'free' })}\n\n`,
				...Array.from(
					{ length: LINES },
					(_, i) => `event: token\ndata: ${JSON.stringify({ text: `Line ${i + 1} of the answer.\n\n` })}\n\n`
				),
				`event: done\ndata: ${JSON.stringify({ assistant_message_id: null })}\n\n`,
			].join(''),
		})
	);
}

async function expectConversation(page: Page, width: number, height: number, px: number, share: number) {
	const at = `${width} × ${height} at ${px} px text`;
	await page.setViewportSize({ width, height });
	await openAtTextSize(page, '/messages/coach', px, CONVERSATION);
	const composer = page.locator('form.composer textarea');
	await expect(composer).toBeVisible({ timeout: 15_000 });
	expect(
		await composer.evaluate((el) => el.scrollHeight - el.clientHeight),
		`${at}: the placeholder is cut`
	).toBeLessThanOrEqual(1);

	await ask(page);
	const last = page.locator('.bubble').last().locator('p').last();
	await expect
		.poll(
			async () => {
				const line = (await last.boundingBox())!;
				const bottom = line.y + line.height;
				return bottom > 0 && bottom <= (await page.locator('form.composer').boundingBox())!.y;
			},
			{ message: `${at}: the answer's last line ends above the composer` }
		)
		.toBe(true);
	const end = await seen(page);
	expect(end.log, `${at}: conversation shown at its end`).toBeGreaterThanOrEqual(height * share);
	expect(end.composerBottom, at).toBeLessThanOrEqual(height);

	// One scroll reaches the start of the answer, and the composer stays.
	const first = page.locator('.bubble').last().locator('p').first();
	await first.evaluate((el) => el.scrollIntoView({ block: 'center' }));
	await expect(first).toBeInViewport({ ratio: 1 });
	const start = await seen(page);
	expect(start.log, `${at}: conversation shown at its start`).toBeGreaterThanOrEqual(height * share);
	expect(start.composerBottom, at).toBe(height);
	expect(await page.evaluate(() => document.documentElement.scrollHeight), at).toBeGreaterThan(height);
}

/** The list opens in view without costing the composer its place or its width. */
async function expectListLeavesComposer(page: Page, width: number, height: number, px: number) {
	const at = `${width} × ${height} at ${px} px text, list open`;
	const toggle = page.locator('.sidebar-toggle');
	await toggle.click();
	await expect(toggle).toHaveAttribute('aria-expanded', 'true');
	await expect(page.locator('.thread-row').first(), at).toBeInViewport();
	const field = (await page.locator('form.composer textarea').boundingBox())!;
	expect(field.width, `${at}: composer width`).toBeGreaterThanOrEqual(7 * px);
	expect((await seen(page)).composerBottom, at).toBeLessThanOrEqual(height);

	const last = page.locator('.bubble').last().locator('p').last();
	await last.evaluate((el) => el.scrollIntoView({ block: 'end' }));
	expect((await seen(page)).log, `${at}: conversation`).toBeGreaterThanOrEqual(height / 3);
}

const TEXT = [16, 24, 32];
const SCREENS = {
	'an upright phone': { sizes: [[320, 640], [360, 640], [360, 800], [390, 844], [430, 932]], share: 1 / 2 },
	'a phone on its side': { sizes: [[568, 320], [640, 320], [640, 360], [740, 360], [844, 390]], share: 1 / 2 },
	'a short window': { sizes: [[1024, 600], [1280, 600], [1366, 600]], share: 1 / 3 },
} as const;

for (const locale of ['en', 'de'] as const) {
	for (const [screen, { sizes, share }] of Object.entries(SCREENS)) {
		for (const px of TEXT) {
			test(`${screen} shows the conversation at ${px / 0.16} % text, in ${locale}`, async ({
				page,
				context,
				mockRoute,
			}) => {
				test.slow();
				await acceptCookieConsent(context);
				await setStorageOnLoad(page, { local: { locale } });
				await answerInLines(page, mockRoute);
				for (const [width, height] of sizes) {
					await expectConversation(page, width, height, px, share);
					await expectListLeavesComposer(page, width, height, px);
				}
			});
		}
	}

	test(`the chat list opens above a narrow chat column, in ${locale}`, async ({ page, context, mockRoute }) => {
		await acceptCookieConsent(context);
		await setStorageOnLoad(page, { local: { locale } });
		await answerInLines(page, mockRoute);
		for (const [width, height] of [
			[900, 800],
			[1024, 650],
			[1024, 768],
			[1180, 820],
		]) {
			await expectConversation(page, width, height, 16, 1 / 2);
			await expectListLeavesComposer(page, width, height, 16);
			await page.locator('.thread-row').first().click();
			await expect(page.locator('.sidebar-toggle')).toHaveAttribute('aria-expanded', 'false');
		}
	});

	test(`1366 × 768 shows the conversation at 150 % text, in ${locale}`, async ({ page, context, mockRoute }) => {
		await acceptCookieConsent(context);
		await setStorageOnLoad(page, { local: { locale } });
		await answerInLines(page, mockRoute);
		await expectConversation(page, 1366, 768, 24, 1 / 3);
		await expectListLeavesComposer(page, 1366, 768, 24);
	});
}

test('a laptop window gives the conversation the guided cards\' height', async ({ page, context, mockRoute }) => {
	await acceptCookieConsent(context);
	await answerInLines(page, mockRoute);
	for (const locale of ['en', 'de']) {
		await setStorageOnLoad(page, { local: { locale } });
		for (const [width, height] of [
			[1280, 650],
			[1280, 720],
		]) {
			await page.setViewportSize({ width, height });
			await openAtTextSize(page, '/messages/coach', 16, CONVERSATION);
			await ask(page);
			const at = `${width} × ${height} in ${locale}`;
			expect((await seen(page)).log, at).toBeGreaterThanOrEqual(height * 0.4);
			await expect(page.locator('#guided-heading'), at).toBeInViewport({ ratio: 1 });
			await expect(page.locator('.guided-all'), at).toBeInViewport({ ratio: 1 });
		}
	}
	await page.setViewportSize({ width: 1366, height: 768 });
	await expect(page.locator('.guided-card').first()).toBeInViewport({ ratio: 1 });
});

test('a chat chosen on a phone closes a long list and shows the chat', async ({ page, context, mockRoute }) => {
	await acceptCookieConsent(context);
	const chats = Array.from({ length: 30 }, (_, i) => new Date(Date.UTC(2026, 3, i + 1, 12)).toISOString());
	await mockRoute(page, '**/rest/v1/coach_messages?*', (route) => {
		const archived = new URL(route.request().url()).searchParams.get('archived_at') ?? '';
		if (route.request().method() !== 'GET') return route.fallback();
		if (archived.startsWith('eq.')) {
			const body = Array.from({ length: 20 }, (_, i) => ({
				id: `old-${i}`,
				role: i % 2 ? 'assistant' : 'user',
				content: `Old line ${i + 1}.`,
				reaction: null,
			}));
			return route.fulfill({ json: body });
		}
		if (archived === 'is.null') return route.fulfill({ json: [] });
		return route.fulfill({
			json: chats.map((archived_at, i) => ({ archived_at, role: 'user', content: `Chat ${i + 1}` })),
		});
	});
	await page.setViewportSize({ width: 390, height: 844 });
	await openAtTextSize(page, '/messages/coach', 16, CONVERSATION);
	const toggle = page.locator('.sidebar-toggle');
	await expect(toggle.locator('.sidebar-toggle-count')).toHaveText('31', { timeout: 15_000 });
	await toggle.click();
	await expect(page.locator('form.composer')).toBeInViewport({ ratio: 0.9 });
	await expect(page.locator('.primer')).toBeInViewport();

	await page.locator('.archive-row').nth(3).click();
	await expect(toggle).toHaveAttribute('aria-expanded', 'false');
	await expect(toggle).toBeFocused();
	await expect(toggle).toBeInViewport({ ratio: 0.9 });
	await expect(page.locator('.bubble', { hasText: 'Old line 20.' })).toBeInViewport({ ratio: 1 });
});

test('in a larger window the log scrolls by itself and the page does not', async ({ page, context }) => {
	await acceptCookieConsent(context);
	for (const [width, height] of [
		[1280, 640],
		[1280, 720],
		[1366, 768],
	]) {
		await page.setViewportSize({ width, height });
		await openAtTextSize(page, '/messages/coach', 16, CONVERSATION);
		await expect(page.locator('form.composer textarea')).toBeVisible({ timeout: 15_000 });
		expect(
			await page.evaluate(() => [
				getComputedStyle(document.querySelector('.scroll[role="log"]')!).overflowY,
				document.documentElement.scrollHeight - innerHeight,
			]),
			`${width} × ${height}`
		).toEqual(['auto', 0]);
	}
});
