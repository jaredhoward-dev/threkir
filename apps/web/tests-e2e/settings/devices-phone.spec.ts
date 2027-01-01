import type { Locator, Page } from '@playwright/test';

import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * /settings/devices on a phone: a device's override button, at the widths and browser text sizes where the row has least room.
 */

const DEVICE_ID = 'e2e-fixture-device-phone';
const WIDTHS = [320, 390, 412];
const TEXT_SIZES = [16, 24, 32];
const LOCALES = ['en', 'de'];

/** The places a finger can land on a control: its middle and near each corner. */
function missedTaps(control: Locator): Promise<string[]> {
	return control.evaluate((el) => {
		el.scrollIntoView({ block: 'center' });
		const r = el.getBoundingClientRect();
		const spots = {
			middle: [r.left + r.width / 2, r.top + r.height / 2],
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

async function openRow(page: Page, width: number, text: number): Promise<Locator> {
	await page.setViewportSize({ width, height: 800 });
	await openAtTextSize(page, '/settings/devices', text);
	const row = page.locator('.device[data-device-label="Phone fixture"]');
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
				label: 'Phone fixture',
				prefs: {
					map_style: 'satellite',
					voice_feedback_interval_km: 0.5,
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
		}
	}
});
