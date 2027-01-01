import type { Locator, Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { expectNoSidewaysScroll } from '../fixtures/reflow';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * /settings/devices on a phone: a device's name, its override button and the
 * list it opens, at the widths and browser text sizes where the row has least room.
 */

const DEVICE_ID = 'e2e-fixture-device-phone';
const DEVICE_NAME = 'Phone fixture in the hall';
const WIDTHS = [320, 360, 390, 412];
const TEXT_SIZES = [16, 24, 32];
const LOCALES = ['en', 'de'];

/** A pill has no corners to land on. */
const ROUNDED_OFF = /^(top|bottom) /;

/** The places a finger can land on a control: its middle, its ends and near each corner. */
function missedTaps(control: Locator): Promise<string[]> {
	return control.evaluate((el) => {
		el.scrollIntoView({ block: 'center' });
		const r = el.getBoundingClientRect();
		const spots = {
			middle: [r.left + r.width / 2, r.top + r.height / 2],
			'left end': [r.left + 4, r.top + r.height / 2],
			'right end': [r.right - 4, r.top + r.height / 2],
			'top left': [r.left + 4, r.top + 4],
			'top right': [r.right - 4, r.top + 4],
			'bottom left': [r.left + 4, r.bottom - 4],
			'bottom right': [r.right - 4, r.bottom - 4]
		};
		return Object.entries(spots)
			.filter(([, [x, y]]) => !el.contains(document.elementFromPoint(x, y)))
			.map(([spot]) => spot);
	});
}

/** Boxes and text in the list drawn past its edges, or over one another in a row. */
function outOfPlace(list: Locator): Promise<string[]> {
	return list.evaluate((ul) => {
		const edge = ul.getBoundingClientRect();
		const bad: string[] = [];
		for (const el of ul.querySelectorAll('*')) {
			const range = document.createRange();
			range.selectNodeContents(el);
			for (const r of [el.getBoundingClientRect(), range.getBoundingClientRect()]) {
				if (r.left < edge.left - 1 || r.right > edge.right + 1) {
					bad.push(`${el.className || el.tagName} from ${r.left} to ${r.right} of ${edge.left} to ${edge.right}`);
				}
			}
		}
		for (const li of ul.querySelectorAll('li')) {
			const boxes = [...li.children].map((c) => c.getBoundingClientRect());
			boxes.forEach((a, i) =>
				boxes.slice(i + 1).forEach((b) => {
					const over =
						Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
						Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1;
					if (over) bad.push(`parts of "${li.textContent?.slice(0, 30)}" overlap`);
				})
			);
		}
		return bad;
	});
}

/** Setting names squeezed into a column a few letters wide; one long word may break once. */
function brokenLabels(list: Locator): Promise<string[]> {
	return list.locator('.override-key').evaluateAll((labels) =>
		labels
			.filter((el) => {
				const text = document.createRange();
				text.selectNodeContents(el);
				const lines = new Set([...text.getClientRects()].map((r) => Math.round(r.top))).size;
				return lines > el.textContent!.trim().split(/\s+/).length + 1;
			})
			.map((el) => el.textContent!.trim())
	);
}

/** Text a control or badge holds but does not show. */
function hiddenText(el: Locator): Promise<string[]> {
	return el.evaluate((node) => {
		const text = document.createRange();
		text.selectNodeContents(node);
		const box = node.getBoundingClientRect();
		const drawn = text.getBoundingClientRect();
		const cut: string[] = [];
		if (node.scrollWidth > node.clientWidth + 1 || drawn.right > box.right + 1) cut.push('sideways');
		if (node.scrollHeight > node.clientHeight + 1) cut.push('below');
		return cut;
	});
}

async function openRow(page: Page, width: number, text: number): Promise<Locator> {
	await page.setViewportSize({ width, height: 800 });
	await openAtTextSize(page, '/settings/devices', text);
	const row = page.locator(`.device[data-device-label="${DEVICE_NAME}"]`);
	await expect(row).toBeVisible({ timeout: 15_000 });
	return row;
}

test.describe('/settings/devices on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath, hasTouch: true });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
		const { error } = await getAdminClient()
			.from('user_device_settings')
			.upsert({
				user_id: USER_A.id,
				device_id: DEVICE_ID,
				platform: 'android',
				label: DEVICE_NAME,
				prefs: {
					map_style: 'satellite',
					voice_feedback_interval_km: 0.5,
					dim_screen_while_recording: true,
					not_in_this_build: { address: `https://example.test/${'dummy'.repeat(40)}` }
				}
			});
		expect(error).toBeNull();
	});

	test.afterEach(async () => {
		await getAdminClient()
			.from('user_device_settings')
			.delete()
			.eq('user_id', USER_A.id)
			.eq('device_id', DEVICE_ID);
	});

	for (const locale of LOCALES) {
		for (const text of TEXT_SIZES) {
			test(`the override button is whole and opens by touch, ${locale} at ${text} px text`, async ({ page }) => {
				await setStorageOnLoad(page, { local: { locale } });
				for (const width of WIDTHS) {
					const row = await openRow(page, width, text);
					const button = row.locator('.override-link');
					const at = `${locale}, ${width} px, ${text} px text`;
					expect(await missedTaps(button), `${at}: button covered or cut`).toEqual([]);
					expect((await button.boundingBox())!.height, `${at}: button height`).toBeGreaterThanOrEqual(44);
					await button.tap();
					await expect(row.locator('.overrides')).toBeVisible();
				}
			});

			test(`a device's name and the "This device" badge are whole, ${locale} at ${text} px text`, async ({ page }) => {
				await setStorageOnLoad(page, { local: { locale } });
				for (const width of WIDTHS) {
					const row = await openRow(page, width, text);
					const at = `${locale}, ${width} px, ${text} px text`;
					for (const [what, el] of [
						['badge', page.locator('.device.current .current-badge')],
						['name', row.locator('.device-label-input')],
						['own name', page.locator('.device.current .device-label-input')]
					] as const) {
						const missed = (await missedTaps(el)).filter((spot) => what !== 'badge' || !ROUNDED_OFF.test(spot));
						expect(missed, `${at}: ${what} covered or cut`).toEqual([]);
						expect(await hiddenText(el), `${at}: ${what} not all shown`).toEqual([]);
					}
				}
			});

			test(`the open override list stays in its card, ${locale} at ${text} px text`, async ({ page }) => {
				await setStorageOnLoad(page, { local: { locale } });
				for (const width of WIDTHS) {
					const row = await openRow(page, width, text);
					const at = `${locale}, ${width} px, ${text} px text`;
					await row.locator('.override-link').press('Enter');
					const list = row.locator('.overrides');
					await expect(list.locator('.override-clear')).toHaveCount(3);
					expect(await outOfPlace(list), at).toEqual([]);
					for (const clear of await list.locator('.override-clear').all()) {
						expect(await missedTaps(clear), `${at}: Clear covered or cut`).toEqual([]);
					}
					await expectNoSidewaysScroll(page, at);
					expect(await brokenLabels(list), `${at}: name broken into letters`).toEqual([]);
				}
			});
		}
	}
});
