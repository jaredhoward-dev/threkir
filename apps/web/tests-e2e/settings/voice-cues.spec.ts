import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { VOICE_CUE_IDS } from '../../src/lib/settings/voice_cues';
import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * /settings/recording — the per-cue voice-cue toggles (issue #607).
 *
 * The cue map is SPARSE: an id absent from `voice_cue_types` is ON. So the
 * two things worth pinning end-to-end are (a) a fresh account renders every
 * cue checked without any stored map, and (b) turning one off survives a
 * reload — i.e. the merge write actually reached the universal bag and the
 * load path read it back — while leaving the other cues alone.
 */

const MASTER_TOGGLE = 'Spoken split announcements (mobile + watch)';

async function setMaster(page: Page, on: boolean) {
	const master = page.getByLabel(MASTER_TOGGLE);
	await expect(master).toBeVisible({ timeout: 10_000 });
	if ((await master.isChecked()) !== on) {
		await master.setChecked(on);
		await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
	}
}

test.describe('/settings/recording voice cues', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('per-cue toggles default on, and turning one off round-trips', async ({ page }) => {
		await page.goto('/settings/recording');
		await setMaster(page, true);

		const cueList = page.getByTestId('voice-cue-types');
		await expect(cueList).toBeVisible();
		// One row per cue id in the shared wire contract — read from the
		// contract itself, so adding a cue can't leave a runner with a toggle
		// the page never renders.
		await expect(cueList.locator('input[type="checkbox"]')).toHaveCount(
			VOICE_CUE_IDS.length,
		);

		const offRoute = page.getByTestId('voice-cue-off_route');
		const splits = page.getByTestId('voice-cue-splits');
		await expect(offRoute).toBeChecked();
		await expect(splits).toBeChecked();

		await offRoute.uncheck();
		await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });

		try {
			await page.reload();
			await expect(page.getByTestId('voice-cue-off_route')).not.toBeChecked({ timeout: 10_000 });
			// Turning one cue off must not disturb the rest of the sparse map.
			await expect(page.getByTestId('voice-cue-splits')).toBeChecked();
			await expect(page.getByTestId('voice-cue-cutoff_catch_up')).toBeChecked();
		} finally {
			await page.goto('/settings/recording');
			await setMaster(page, true);
			await page.getByTestId('voice-cue-off_route').check();
			await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
			await setMaster(page, false);
		}
	});

	test('the split pace mode round-trips and follows the Splits cue', async ({ page }) => {
		await page.goto('/settings/recording');
		await setMaster(page, true);

		const mode = page.getByTestId('split-pace-mode');
		await expect(mode).toHaveValue('split');
		await expect(mode).toBeEnabled();

		try {
			await mode.selectOption('average');
			await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
			await page.reload();
			await expect(page.getByTestId('split-pace-mode')).toHaveValue('average', { timeout: 10_000 });

			// The mode only changes what the split cue says, so it has nothing
			// to act on once that cue is off.
			await page.getByTestId('voice-cue-splits').uncheck();
			await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
			await expect(page.getByTestId('split-pace-mode')).toBeDisabled();
		} finally {
			await page.goto('/settings/recording');
			await setMaster(page, true);
			await page.getByTestId('voice-cue-splits').check();
			await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
			await page.getByTestId('split-pace-mode').selectOption('split');
			await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 8_000 });
			await setMaster(page, false);
		}
	});

	test('the cue list is hidden until spoken cues are switched on', async ({ page }) => {
		await page.goto('/settings/recording');
		await setMaster(page, false);
		await expect(page.getByTestId('voice-cue-types')).toBeHidden();

		await setMaster(page, true);
		await expect(page.getByTestId('voice-cue-types')).toBeVisible();

		await setMaster(page, false);
	});

	test('a split interval outside its range is stored as the nearest one it takes, and only when typed', async ({ page }) => {
		const admin = getAdminClient();
		const stored = async () => {
			const row = await readRow(
				'the saved settings',
				admin.from('user_settings').select('prefs').eq('user_id', USER_A.id).single(),
			);
			return (row.prefs as Record<string, unknown>).voice_feedback_interval_km;
		};
		await page.goto('/settings/recording');
		await setMaster(page, true);
		const field = page.getByLabel(/^Split interval/);
		for (const [typed, kept] of [['-5', '0.5'], ['40', '10'], ['2', '2'], ['', '2']]) {
			await field.fill(typed);
			const saved = page.waitForResponse((r) => r.url().includes('/rpc/merge_my_settings'));
			await field.blur();
			expect((await saved).ok()).toBe(true);
			await expect(field).toHaveValue(kept);
			expect(await stored()).toBe(Number(kept));
		}

		const { prefs } = await readRow(
			'the settings to plant into',
			admin.from('user_settings').select('prefs').eq('user_id', USER_A.id).single(),
		);
		const planted = await admin
			.from('user_settings')
			.update({ prefs: { ...(prefs as Record<string, unknown>), voice_feedback_interval_km: 0.3 } as never })
			.eq('user_id', USER_A.id);
		expect(planted.error).toBeNull();
		await page.reload();
		await expect(field).toHaveValue('0.3', { timeout: 15_000 });
		let writes = 0;
		page.on('request', (r) => {
			if (r.url().includes('/rpc/merge_my_settings')) writes++;
		});
		await field.focus();
		await field.press('Tab');
		await setMaster(page, false);
		expect(writes).toBe(1);
		expect(await stored()).toBe(0.3);
		await setMaster(page, true);
		await field.fill('1');
		await field.blur();
		await expect.poll(stored).toBe(1);
		await setMaster(page, false);
	});
});
