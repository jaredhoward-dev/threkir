import type { Locator, Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRows } from '../fixtures/db-read';
import { setStorageOnLoad } from '../fixtures/helpers';
import { setUserSetting } from '../fixtures/simulate';

/**
 * /settings/devices — per-device prefs registry. Each browser mints a
 * `device_id` into localStorage on first read; the matching
 * `user_device_settings` row is auto-provisioned by `loadSettings` on
 * first access (i.e. the first time the user opens any settings tab).
 * /settings/display's onMount calls loadSettings → upsert, so the
 * row exists by the time the test lands on /settings/devices.
 *
 * Planted fixture rows are torn down in afterEach so successive tests
 * don't observe stale state from prior runs.
 */

const PLANTED_DEVICE_PREFIX = 'e2e-fixture-device-';

function rowByLabel(page: Page, label: string): Locator {
	return page.locator(`.device[data-device-label="${label}"]`);
}

test.describe('/settings/devices', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.afterEach(async () => {
		const admin = getAdminClient();
		await admin
			.from('user_device_settings')
			.delete()
			.eq('user_id', USER_A.id)
			.like('device_id', `${PLANTED_DEVICE_PREFIX}%`);
	});

	test('current browser shows up with a "This device" badge', async ({ page }) => {
		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');

		const rows = page.locator('.device');
		await expect(rows.first()).toBeVisible({ timeout: 10_000 });

		await expect(page.locator('.current-badge', { hasText: 'This device' })).toBeVisible();

		const currentRow = page.locator('.device.current');
		await expect(currentRow).toHaveCount(1);
		await expect(currentRow.locator('button[title^="Reset this device"]')).toBeVisible();
	});

	test('a failed read is an error with Retry, never "no devices"', async ({ page, mockRoute }) => {
		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});
		let failing = true;
		await mockRoute(page, '**/rest/v1/user_device_settings*', (route) =>
			failing && route.request().method() === 'GET'
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"simulated"}' })
				: route.fallback(),
		);

		await page.goto('/settings/devices');
		const error = page.getByTestId('devices-load-error');
		await expect(error).toContainText('Something went wrong. Try again.', { timeout: 15_000 });
		await expect(page.getByText('No devices registered yet')).toHaveCount(0);

		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(error.getByRole('button', { name: 'Retry' })).toBeFocused();

		failing = false;
		await error.getByRole('button', { name: 'Retry' }).click();
		await expect(page.locator('.device.current')).toBeVisible({ timeout: 10_000 });
		await expect(error).toHaveCount(0);
	});

	test('current device label is editable inline + persists across reload', async ({ page }) => {
		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');
		const currentRow = page.locator('.device.current');
		await expect(currentRow).toBeVisible({ timeout: 10_000 });

		const labelInput = currentRow.locator('.device-label-input');
		await expect(labelInput).toBeVisible();
		const initial = await labelInput.inputValue();
		const renamed = `e2e-device-label ${Date.now()}`;

		await labelInput.fill(renamed);
		await labelInput.press('Enter');
		await expect(labelInput).not.toBeFocused();
		await expect(labelInput).toHaveValue(renamed);

		await page.reload();
		await expect(page.locator('.device.current .device-label-input')).toHaveValue(renamed, {
			timeout: 10_000,
		});

		await page.locator('.device.current .device-label-input').fill(initial);
		await page.locator('.device.current .device-label-input').blur();
	});

	test('push notification toggle appears on the current device + reflects browser permission state', async ({
		page,
	}) => {
		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');
		const currentRow = page.locator('.device.current');
		await expect(currentRow).toBeVisible({ timeout: 10_000 });

		const pushRow = currentRow.locator('[data-testid="device-push-row"]');
		await expect(pushRow).toBeVisible();

		// Either the unsupported hint OR an Enable button — both are
		// valid states for a headless browser. The hint covers the
		// PUBLIC_VAPID_PUBLIC_KEY-missing case (likely in CI / dev);
		// the Enable button covers the case where a key is configured.
		const hint = pushRow.locator('.push-hint');
		const enableBtn = pushRow.locator('button', { hasText: /Enable push/ });
		const disableBtn = pushRow.locator('button', { hasText: /Disable push/ });
		const visibleCount =
			(await hint.count()) + (await enableBtn.count()) + (await disableBtn.count());
		expect(visibleCount).toBeGreaterThan(0);
	});

	test('non-current device row surfaces a "Push on" indicator when subscribed', async ({
		page,
	}) => {
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}push-on-${Date.now()}`;

		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Pixel 8 (e2e)',
			prefs: {
				map_style: 'satellite',
				push_subscription: {
					endpoint: 'https://fcm.example/test-endpoint',
					keys: { p256dh: 'x'.repeat(20), auth: 'y'.repeat(20) },
					registered_at: new Date().toISOString(),
				},
			},
		});

		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Pixel 8 (e2e)');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });
		await expect(plantedRow.locator('.push-state', { hasText: 'Push on' })).toBeVisible();

		// The subscription is a sending credential, not a setting: neither counted nor listed.
		await expect(plantedRow.locator('.override-link')).toContainText('1 pref override');
		await plantedRow.locator('.override-link').click();
		await expect(plantedRow.locator('.override-clear')).toHaveCount(1);
		await expect(plantedRow.locator('.overrides')).not.toContainText('push');
	});

	test('per-device override planted server-side shows up on the row', async ({ page }) => {
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}override-${Date.now()}`;

		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Override fixture',
			prefs: {
				map_style: 'satellite',
				voice_feedback_interval_km: 0.5,
				voice_cue_types: { splits: false, off_route: true, guided_run: false },
				safety_nudge_dismissed_at: '2026-12-01T20:00:00Z',
				not_in_this_build: 'x',
			},
		});

		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Override fixture');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });
		await expect(plantedRow.locator('.override-link')).toContainText('3 pref override');

		await plantedRow.locator('.override-link').click();
		const override = (name: string) => plantedRow.locator('.overrides li', { hasText: name });
		await expect(override('Map style').locator('.override-value')).toHaveText('Satellite');
		await expect(override('Voice feedback interval').locator('.override-value')).toHaveText('0.5 km');
		await expect(override('Spoken cues').locator('.override-value')).toHaveText('2 off');
		await expect(plantedRow.locator('.override-clear')).toHaveCount(3);
		await expect(plantedRow.locator('.overrides')).not.toContainText('_');

		await plantedRow.locator('button.override-add-btn').click();
		const dialog = page.getByRole('dialog', { name: 'Add override' });
		await expect(dialog).toContainText('This value applies only to Override fixture.');
		await expect(dialog).not.toContainText('_');
	});

	test('a pace format a device already holds is named, and none is offered', async ({ page }) => {
		const { error } = await getAdminClient().from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: `${PLANTED_DEVICE_PREFIX}pace-${Date.now()}`,
			platform: 'android',
			label: 'Pace fixture',
			prefs: { units_pace_format: 'kph' },
		});
		if (error) throw error;
		await page.goto('/settings/devices');
		const row = rowByLabel(page, 'Pace fixture');
		await expect(row).toBeVisible({ timeout: 10_000 });
		await row.locator('.override-link').click();
		await expect(row.locator('.overrides li', { hasText: 'Pace format' }).locator('.override-value')).toHaveText('km/h');

		await row.locator('button.override-add-btn').click();
		const setting = page.getByRole('dialog', { name: 'Add override' }).getByLabel('Setting');
		await expect(setting.locator('option', { hasText: 'Map style' })).toHaveCount(1);
		await expect(setting.locator('option', { hasText: 'Pace format' })).toHaveCount(0);
	});

	for (const [unit, locale, shown, max, tooFar, typed, stored] of [
		['km', 'de', '0,5 km', '10', '10.5', '0.25', 0.25],
		['mi', 'en', '0.31 mi', '6.2', '6.3', '1', 1.609344],
	] as const) {
		test(`the voice interval is shown and typed in ${unit}, stored in km`, async ({ page }) => {
			const admin = getAdminClient();
			const deviceId = `${PLANTED_DEVICE_PREFIX}interval-${unit}-${Date.now()}`;
			const { error } = await admin.from('user_device_settings').insert({
				user_id: USER_A.id,
				device_id: deviceId,
				platform: 'android',
				label: 'Interval fixture',
				prefs: { voice_feedback_interval_km: 0.5 },
			});
			if (error) throw error;
			const setUnit = async (preferred_unit: 'km' | 'mi') => {
				await setUserSetting(USER_A.id, 'preferred_unit', preferred_unit);
				const res = await admin.from('user_profiles').update({ preferred_unit }).eq('id', USER_A.id);
				if (res.error) throw res.error;
			};
			await setUnit(unit);
			try {
				await setStorageOnLoad(page, { local: { locale } });
				await page.goto('/settings/devices');
				const row = rowByLabel(page, 'Interval fixture');
				await expect(row).toBeVisible({ timeout: 10_000 });
				await row.locator('.override-link').click();
				await expect(row.locator('.override-value')).toHaveText(shown);

				await row.locator('button.override-add-btn').click();
				const dialog = page.getByRole('dialog');
				await dialog.locator('select').first().selectOption('voice_feedback_interval_km');
				const field = dialog.locator('input[type="number"]');
				await expect(dialog.locator('.unit')).toHaveText(unit);
				await expect(field).toHaveAttribute('max', max);
				const save = dialog.locator('.btn-primary');
				for (const refused of ['', '0', '-1', tooFar]) {
					await field.fill(refused);
					await save.click();
					await expect(dialog, `"${refused}" was taken`).toBeVisible();
					expect(await field.evaluate((el: HTMLInputElement) => el.validity.valid)).toBe(false);
				}
				await field.fill(typed);
				await save.click();
				await expect(dialog).toBeHidden();
				const [saved] = await readRows(
					'interval after save',
					admin.from('user_device_settings').select('prefs').eq('user_id', USER_A.id).eq('device_id', deviceId),
				);
				expect((saved.prefs as { voice_feedback_interval_km: number }).voice_feedback_interval_km).toBeCloseTo(stored, 9);
			} finally {
				await setUnit('km');
			}
		});
	}

	test('clearing an override keeps a pref the device wrote after the page loaded', async ({ page }) => {
		// The Clear used to write back this page's snapshot of the bag minus
		// the key, which undid anything the device itself had written since
		// the page loaded (issue #1212). It now sends a delta.
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}clear-delta-${Date.now()}`;
		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Clear-delta fixture',
			prefs: { map_style: 'satellite', voice_feedback_enabled: false },
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Clear-delta fixture');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });
		await plantedRow.locator('.override-link').click();

		const { error } = await admin
			.from('user_device_settings')
			.update({ prefs: { map_style: 'satellite', voice_feedback_enabled: false, keep_screen_on: true } })
			.eq('user_id', USER_A.id)
			.eq('device_id', plantedDeviceId);
		if (error) throw error;

		await plantedRow
			.locator('.overrides li', { hasText: 'Map style' })
			.locator('button.override-clear')
			.click();
		await expect(plantedRow.locator('.overrides li', { hasText: 'Map style' })).toHaveCount(0);

		const [row] = await readRows(
			'planted device prefs after clear',
			admin
				.from('user_device_settings')
				.select('prefs')
				.eq('user_id', USER_A.id)
				.eq('device_id', plantedDeviceId),
		);
		expect((row as { prefs: Record<string, unknown> }).prefs).toEqual({
			voice_feedback_enabled: false,
			keep_screen_on: true,
		});
	});

	test('a failed clear-override surfaces an error toast instead of silently no-op', async ({
		page
	}) => {
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}clear-fail-${Date.now()}`;

		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Clear-fail fixture',
			prefs: { map_style: 'satellite' }
		});

		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Clear-fail fixture');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });
		await plantedRow.locator('.override-link').click();

		// Only intercept AFTER the page has provisioned its own row, so the
		// failure is scoped to the Clear write.
		await page.route('**/rest/v1/rpc/merge_my_device_settings*', async (route) => {
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated failure' })
			});
		});

		await plantedRow.locator('button.override-clear').first().click();

		await expect(page.locator('.toast-error')).toBeVisible({ timeout: 5_000 });
		// The override is still shown — the clear didn't silently succeed.
		await expect(plantedRow.locator('.overrides li', { hasText: 'Map style' })).toBeVisible();
	});

	test('a failed add-override Save surfaces an error toast + keeps the dialog open', async ({
		page
	}) => {
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}add-fail-${Date.now()}`;

		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Add-fail fixture',
			prefs: { map_style: 'satellite' }
		});

		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Add-fail fixture');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });
		await plantedRow.locator('.override-link').click();
		await plantedRow.locator('button.override-add-btn').click();

		const dialog = page.locator('.modal', { hasText: 'override' });
		await expect(dialog).toBeVisible({ timeout: 5_000 });

		await page.route('**/rest/v1/rpc/merge_my_device_settings*', async (route) => {
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated failure' })
			});
		});

		await dialog.getByRole('button', { name: 'Save' }).click();

		await expect(page.locator('.toast-error')).toBeVisible({ timeout: 5_000 });
		// Dialog stays open so the user can retry — the Save didn't silently no-op.
		await expect(dialog).toBeVisible();
	});

	test('delete device confirmation removes the row', async ({ page }) => {
		const admin = getAdminClient();
		const plantedDeviceId = `${PLANTED_DEVICE_PREFIX}delete-${Date.now()}`;

		await admin.from('user_device_settings').insert({
			user_id: USER_A.id,
			device_id: plantedDeviceId,
			platform: 'android',
			label: 'Deletable fixture',
			prefs: {},
		});

		await page.goto('/settings/display');
		await expect(page.getByRole('heading', { name: 'Units & Display' })).toBeVisible({
			timeout: 10_000,
		});

		await page.goto('/settings/devices');
		const plantedRow = rowByLabel(page, 'Deletable fixture');
		await expect(plantedRow).toBeVisible({ timeout: 10_000 });

		// By ROLE + NAME, not by class: the button is icon-only, so its
		// accessible name used to compute from the ligature text and every
		// row's destructive control announced as "close". Naming the device
		// is what makes the right row reachable without sight.
		await expect(plantedRow.locator('button.remove-btn')).toHaveCount(1);
		await plantedRow
			.getByRole('button', { name: 'Remove Deletable fixture' })
			.click();

		const dialog = page.getByRole('dialog', { name: /Remove device/ });
		await expect(dialog).toBeVisible();
		await dialog.getByRole('button', { name: 'Remove' }).click();

		await expect(plantedRow).toHaveCount(0, { timeout: 10_000 });

		const data = await readRows(
			'user_device_settings by user_id+device_id',
			admin
				.from('user_device_settings')
				.select('device_id')
				.eq('user_id', USER_A.id)
				.eq('device_id', plantedDeviceId)
		);
		expect(data).toEqual([]);
	});
});
