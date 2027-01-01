import type { Locator } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import { USER_A, USER_C_PRO } from '../fixtures/users';

/**
 * The line under the Coach composer (plan badge, messages left, and the saved
 * or cache note) at 200 % text on a 320 px phone (WCAG 1.4.4). The chat cuts
 * what runs past its edge, so a word that does not fit is lost, not scrolled to.
 */
test.use({ viewport: { width: 320, height: 640 } });

const READINGS = [
	{ locale: 'de', dir: 'ltr' },
	{ locale: 'ja', dir: 'ltr' },
	{ locale: 'de', dir: 'rtl' },
] as const;

/** Words drawn outside the line's own box, and parts drawn over each other. */
function faults(bar: Locator) {
	return bar.evaluate((el) => {
		const box = el.getBoundingClientRect();
		const out: string[] = [];
		const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
		const drawn: { text: string; rects: DOMRect[] }[] = [];
		while (walker.nextNode()) {
			const node = walker.currentNode;
			const text = node.textContent?.trim() ?? '';
			if (!text) continue;
			const range = document.createRange();
			range.selectNodeContents(node);
			const rects = [...range.getClientRects()];
			for (const r of rects) {
				if (r.left < box.left - 0.5 || r.right > box.right + 0.5) {
					out.push(`"${text}" ${r.left.toFixed(0)}..${r.right.toFixed(0)} outside ${box.left.toFixed(0)}..${box.right.toFixed(0)}`);
				}
			}
			for (const other of drawn) {
				const over = other.rects.some((a) =>
					rects.some(
						(b) =>
							Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
							Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > a.height / 2
					)
				);
				if (over) out.push(`"${text}" over "${other.text}"`);
			}
			drawn.push({ text, rects });
		}
		return out;
	});
}

for (const { tier, user } of [
	{ tier: 'free', user: USER_A },
	{ tier: 'pro', user: USER_C_PRO },
]) {
	test.describe(`/coach usage line at 200 % text, ${tier}`, () => {
		test.use({ storageState: user.storageStatePath });

		for (const { locale, dir } of READINGS) {
			test(`${locale} ${dir} keeps every word inside the chat`, async ({ page, context, mockRoute }) => {
				await acceptCookieConsent(context);
				await setStorageOnLoad(page, { local: { locale } });
				let cache: Record<string, number> | undefined;
				await mockRoute(page, '**/api/coach', (route) =>
					route.fulfill({
						status: 200,
						contentType: 'text/event-stream',
						body: [
							`event: meta\ndata: ${JSON.stringify({ tier })}\n\n`,
							`event: token\ndata: ${JSON.stringify({ text: 'ok' })}\n\n`,
							`event: done\ndata: ${JSON.stringify({ assistant_message_id: null, cache })}\n\n`,
						].join(''),
					})
				);

				await openAtTextSize(page, '/coach', 32);
				await page.evaluate((d) => document.documentElement.setAttribute('dir', d), dir);

				const bar = page.locator('.usage-bar');
				await expect(bar.locator(`.tier-${tier}`)).toBeVisible({ timeout: 15_000 });
				await expect(bar.locator('.usage-count')).toContainText(/\d/);
				expect(await faults(bar), 'before a message').toEqual([]);

				const send = async () => {
					await page.locator('form.composer textarea').fill('e2e');
					await page.locator('form.composer button[type="submit"]').click();
				};
				await send();
				await expect(bar.locator('.save-icon')).toBeVisible();
				expect(await faults(bar), 'with the saved note').toEqual([]);

				if (tier === 'free') return;
				cache = {
					cache_read_input_tokens: 12_345,
					cache_creation_input_tokens: 2_345,
					input_tokens: 345,
					output_tokens: 678,
				};
				await send();
				await expect(bar.locator('.cache-note')).toContainText('12');
				await expect(bar.locator('.save-icon')).toHaveCount(0);
				expect(await faults(bar), 'with the cache note').toEqual([]);
			});
		}
	});
}
