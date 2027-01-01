import type { Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The Coach conversation at the browser's large text sizes on a phone (WCAG
 * 1.4.4). The heading, the chat's header, the composer and the usage line grow
 * with the text, and at 200 % on 320 × 640 they left the log 132 px. There the
 * page scrolls as one and only the composer stays.
 */
test.use({ storageState: USER_A.storageStatePath });

const LINES = 12;

/** Px of the screen the conversation is drawn on, and where the composer sits. */
function seen(page: Page) {
	return page.evaluate(() => {
		const log = document.querySelector('.scroll[role="log"]')!.getBoundingClientRect();
		const pane = document.querySelector('.coach-pane')!.getBoundingClientRect();
		const composer = document.querySelector('form.composer')!.getBoundingClientRect();
		const clipped = getComputedStyle(document.querySelector('.coach-pane')!).overflowY !== 'visible';
		const top = Math.max(log.top, 0, clipped ? pane.top : 0);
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

for (const locale of ['en', 'de'] as const) {
	for (const [width, height, px] of [
		[320, 640, 32],
		[390, 844, 32],
		[390, 844, 24],
	] as const) {
		test(`half the screen is conversation at ${px / 0.16} % text on ${width} px, in ${locale}`, async ({
			page,
			context,
			mockRoute,
		}) => {
			await acceptCookieConsent(context);
			await setStorageOnLoad(page, { local: { locale } });
			await page.setViewportSize({ width, height });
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
			await openAtTextSize(page, '/messages/coach', px);
			const composer = page.locator('form.composer textarea');
			await expect(composer).toBeVisible({ timeout: 15_000 });
			expect(
				await composer.evaluate((el) => el.scrollHeight - el.clientHeight),
				'the placeholder is cut'
			).toBeLessThanOrEqual(1);

			await ask(page);
			await expect(page.locator('.bubble').last().locator('p').last()).toBeInViewport({ ratio: 1 });
			const end = await seen(page);
			expect(end.log).toBeGreaterThanOrEqual(height / 2);
			expect(end.composerBottom).toBeLessThanOrEqual(height);

			// One scroll reaches the start of the answer, and the composer stays.
			const first = page.locator('.bubble').last().locator('p').first();
			await first.evaluate((el) => el.scrollIntoView({ block: 'center' }));
			await expect(first).toBeInViewport({ ratio: 1 });
			const start = await seen(page);
			expect(start.log).toBeGreaterThanOrEqual(height / 2);
			expect(start.composerBottom).toBe(height);
			expect(await page.evaluate(() => scrollY)).toBeGreaterThan(0);
		});
	}
}

test('at the ordinary text size the log scrolls by itself and the page does not', async ({ page, context }) => {
	await acceptCookieConsent(context);
	await page.setViewportSize({ width: 390, height: 844 });
	await openAtTextSize(page, '/messages/coach', 16);
	await expect(page.getByPlaceholder(/Ask about today/)).toBeVisible({ timeout: 15_000 });
	expect(
		await page.evaluate(() => [
			getComputedStyle(document.querySelector('.scroll[role="log"]')!).overflowY,
			document.documentElement.scrollHeight - innerHeight,
		])
	).toEqual(['auto', 0]);
});
