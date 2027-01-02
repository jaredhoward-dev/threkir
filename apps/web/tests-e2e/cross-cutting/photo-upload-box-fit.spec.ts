import type { Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { BLANK_TILE, FALLBACK_TILE_ORIGINS } from '../fixtures/map-tiles';
import { RUNNER_PUBLIC_ROUTE_ID, RUNNER_PUBLIC_RUN_ID } from '../fixtures/seeded-data';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The box that holds a chosen photo, its caption and its two buttons before the
 * upload. Nothing in it may pass the box's edge, and no label may pass its
 * button's.
 */

const PNG = Buffer.from(
	'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
	'base64'
);

const SURFACES = [
	['run', `/runs/${RUNNER_PUBLIC_RUN_ID}`, '[data-testid="run-actions-trigger"]'],
	['route', `/routes/${RUNNER_PUBLIC_ROUTE_ID}`, '.conditions-header .btn'],
	['club', '/clubs/richmond-run-club?tab=photos', '[data-testid="club-invite-card"]']
] as const;

function pastTheBox(page: Page): Promise<string[]> {
	return page.locator('.pending').evaluate((box) => {
		const style = getComputedStyle(box);
		const edge = box.getBoundingClientRect();
		const left = edge.left + parseFloat(style.paddingLeft) - 1;
		const right = edge.right - parseFloat(style.paddingRight) + 1;
		const found: string[] = [];
		if (edge.right > document.documentElement.getBoundingClientRect().right + 1) found.push('the box itself');
		for (const el of Array.from(box.querySelectorAll<HTMLElement>('*'))) {
			const r = el.getBoundingClientRect();
			const name = `${el.tagName.toLowerCase()}.${el.classList[0] ?? ''}`;
			if (r.left < left || r.right > right) {
				found.push(`${name} ${r.left.toFixed(0)}-${r.right.toFixed(0)} in ${left.toFixed(0)}-${right.toFixed(0)}`);
			}
			if (el.tagName === 'BUTTON' && el.scrollWidth > el.clientWidth + 1) found.push(`${name} cuts its label`);
		}
		return found;
	});
}

test.use({ storageState: USER_A.storageStatePath });

for (const [name, route, shows] of SURFACES) {
	for (const locale of ['en', 'de'] as const) {
		test(`a chosen ${name} photo stays inside its box on a phone, ${locale}`, async ({ page, context }) => {
			await acceptCookieConsent(context);
			await setStorageOnLoad(context, { local: { locale } });
			await page.route(
				(url) => FALLBACK_TILE_ORIGINS.has(url.origin),
				(r) => r.fulfill({ status: 200, contentType: 'image/png', body: BLANK_TILE })
			);
			for (const px of [16, 32]) {
				await page.setViewportSize({ width: 390, height: 844 });
				await openAtTextSize(page, route, px, shows);
				const section = page.locator('section, div').filter({ has: page.locator('input[type="file"]') }).last();
				await section
					.locator('input[type="file"]')
					.setInputFiles({ name: 'photo.png', mimeType: 'image/png', buffer: PNG });
				const box = page.locator('.pending');
				await expect(box.getByRole('button')).toHaveCount(2);
				for (const width of [390, 360, 320]) {
					await page.setViewportSize({ width, height: 844 });
					expect.soft(await pastTheBox(page), `${width} px, ${px / 0.16} % text`).toEqual([]);
				}
			}
		});
	}
}
