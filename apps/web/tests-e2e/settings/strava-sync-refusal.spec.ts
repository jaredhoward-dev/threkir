import { expect, test } from '../fixtures/test';
import type { MockRoute } from '../fixtures/mock-route';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_B } from '../fixtures/users';

/**
 * /settings/integrations — what a runner reads when `strava-import` refuses.
 *
 * `integrations-connected.spec.ts` plants the connected card and presses
 * Sync, but only over the success path. The refusal path had no spec, and
 * it is the third site of the same defect the paid-registration and
 * Connect-onboarding lanes carried: `supabase.functions.invoke` reports
 * every non-2xx as a `FunctionsHttpError` whose `message` is the fixed
 * "Edge Function returned a non-2xx status code", with the function's own
 * `{ error: '<code>' }` envelope on `context`. Both toasts here interpolate
 * `err.message` into a template that was written to carry a reason
 * ("Strava sync failed: {error}"), so a build with no Strava keys, a
 * connection whose refresh token has been revoked, and a genuine outage
 * all filled that slot with the same internal sentence.
 *
 * The function is stubbed at the network layer: the codes it can return are
 * pinned by its own Deno tests, and what is under test is the client's
 * reading of them.
 *
 * USER_B for the same reason `integrations-connected.spec.ts` uses them —
 * USER_A carries seeded integration rows other specs depend on.
 */
test.describe('/settings/integrations — Strava sync refusals', () => {
	test.use({ storageState: USER_B.storageStatePath });

	const admin = getAdminClient();

	test.beforeEach(async () => {
		const { error } = await admin
			.from('integrations')
			.upsert(
				{ user_id: USER_B.id, provider: 'strava', last_sync_at: '2026-05-10T08:00:00Z' },
				{ onConflict: 'user_id,provider' },
			);
		if (error) throw error;
	});

	test.afterEach(async () => {
		await admin.from('integrations').delete().eq('user_id', USER_B.id);
	});

	async function syncWith(
		mockRoute: MockRoute,
		page: import('@playwright/test').Page,
		status: number,
		body: unknown,
	): Promise<void> {
		await mockRoute(page, '**/functions/v1/strava-import', async (route) => {
			await route.fulfill({
				status,
				contentType: 'application/json',
				body: JSON.stringify(body),
			});
		});
		await page.goto('/settings/integrations');
		const card = page.locator('.integration-card', { hasText: 'Strava' });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await card.getByRole('button', { name: /Sync/i }).click();
	}

	test('a build with no Strava keys names that, not the invoke internals', async ({ page, mockRoute }) => {
		await syncWith(mockRoute, page, 503, { error: 'strava_not_configured' });

		const toast = page.locator('.toast').first();
		await expect(toast).toBeVisible({ timeout: 10_000 });
		await expect(toast).toContainText("Strava isn't set up on this server yet");
		await expect(page.locator('.toast')).not.toContainText('strava_not_configured');
		await expect(page.locator('.toast')).not.toContainText(/non-2xx|Edge Function/);
	});

	test('a revoked connection tells the runner to connect Strava again, not its code', async ({
		page,
		mockRoute
	}) => {
		// `refresh_failed` (401) is what the function returns when Strava
		// rejects the stored refresh token. Retrying cannot help, so the toast
		// names the repair rather than "Something went wrong"; the code is
		// logged, never shown.
		await syncWith(mockRoute, page, 401, { error: 'refresh_failed', reconnect_required: true });

		const toast = page.locator('.toast').first();
		await expect(toast).toBeVisible({ timeout: 10_000 });
		await expect(toast).toContainText('Strava sync failed');
		await expect(toast).toContainText('Disconnect Strava, then connect it again');
		await expect(page.locator('.toast')).not.toContainText('refresh_failed');
		await expect(page.locator('.toast')).not.toContainText(/non-2xx|Edge Function/);
	});

	test('a refusal with an unreadable body still avoids the invoke internals in the slot', async ({
		page,
		mockRoute
	}) => {
		// Fail-closed on the unwrap: no envelope to read must not put the
		// internal sentence back in front of the runner.
		await syncWith(mockRoute, page, 500, 'not json at all');

		const toast = page.locator('.toast').first();
		await expect(toast).toBeVisible({ timeout: 10_000 });
		await expect(page.locator('.toast')).not.toContainText(/non-2xx|Edge Function/);
	});

	test('a refused disconnect says what refused it in catalogue copy, not its code', async ({ page }) => {
		// Disconnect goes through the same function on purpose — it revokes at
		// Strava's end and wipes the vault rows rather than doing a bare DELETE
		// — so it inherits the same envelope, into the same reason-shaped slot
		// ("Couldn't disconnect: {error}").
		await page.route('**/functions/v1/strava-import', async (route) => {
			await route.fulfill({
				status: 503,
				contentType: 'application/json',
				body: JSON.stringify({ error: 'strava_not_configured' }),
			});
		});
		await page.goto('/settings/integrations');
		const card = page.locator('.integration-card', { hasText: 'Strava' });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await card.getByRole('button', { name: 'Disconnect' }).click();
		const confirm = page.locator('.modal', { hasText: 'Disconnect integration?' });
		await expect(confirm).toBeVisible({ timeout: 5_000 });
		await confirm.getByRole('button', { name: 'Disconnect' }).click();

		const toast = page.locator('.toast').first();
		await expect(toast).toBeVisible({ timeout: 10_000 });
		await expect(toast).toContainText("Strava isn't set up on this server yet");
		await expect(page.locator('.toast')).not.toContainText('strava_not_configured');
		await expect(page.locator('.toast')).not.toContainText(/non-2xx|Edge Function/);
		// The card must still say connected: the refusal left the row alone.
		await expect(card).toHaveClass(/connected/);
	});

	async function disconnectWith(
		mockRoute: MockRoute,
		page: import('@playwright/test').Page,
		status: number,
		body: unknown,
	) {
		await mockRoute(page, '**/functions/v1/strava-import', async (route) => {
			await route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });
		});
		await page.goto('/settings/integrations');
		const card = page.locator('.integration-card', { hasText: 'Strava' });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await card.getByRole('button', { name: 'Disconnect' }).click();
		await page
			.locator('.modal', { hasText: 'Disconnect integration?' })
			.getByRole('button', { name: 'Disconnect' })
			.click();
		return card;
	}

	test('a disconnect the server could not finish says Strava is still connected', async ({
		page,
		mockRoute
	}) => {
		const card = await disconnectWith(mockRoute, page, 500, { error: 'vault_cleanup_failed' });
		const toast = page.locator('.toast').first();
		await expect(toast).toContainText('Strava is still connected here', { timeout: 10_000 });
		await expect(toast).not.toContainText('vault_cleanup_failed');
		await expect(card).toHaveClass(/connected/);
	});

	test('a revoke Strava did not confirm says where to remove the app', async ({
		page,
		context,
		mockRoute
	}) => {
		await context.route('https://www.strava.com/**', (route) =>
			route.fulfill({ status: 200, contentType: 'text/html', body: '<title>Strava</title>' }),
		);
		await disconnectWith(mockRoute, page, 200, { ok: true, strava_deauth: 'failed' });
		const dialog = page.getByTestId('strava-grant-dialog');
		await expect(dialog).toContainText('strava.com/settings/apps', { timeout: 10_000 });
		await expect(page.locator('.toast', { hasText: 'Strava disconnected' })).toHaveCount(0);

		const popup = page.waitForEvent('popup');
		await dialog.getByRole('button', { name: 'Open Strava' }).click();
		expect((await popup).url()).toBe('https://www.strava.com/settings/apps');
		await expect(dialog).toHaveCount(0);
	});

	test('leaving the page before Strava answers still says where to remove the app', async ({
		page,
		mockRoute
	}) => {
		let answer = () => {};
		const answered = new Promise<void>((resolve) => (answer = resolve));
		await mockRoute(page, '**/functions/v1/strava-import', async (route) => {
			await answered;
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ ok: true, strava_deauth: 'failed' }),
			});
		});
		await page.goto('/settings/integrations');
		const card = page.locator('.integration-card', { hasText: 'Strava' });
		await expect(card).toBeVisible({ timeout: 15_000 });
		await card.getByRole('button', { name: 'Disconnect' }).click();
		const sent = page.waitForRequest('**/functions/v1/strava-import');
		await page
			.locator('.modal', { hasText: 'Disconnect integration?' })
			.getByRole('button', { name: 'Disconnect' })
			.click();
		await sent;

		await page.locator('a[href="/dashboard"]').first().click();
		await expect(page).toHaveURL(/\/dashboard/);
		const dialog = page.getByTestId('strava-grant-dialog');
		await expect(dialog).toHaveCount(0);

		answer();
		await expect(dialog).toContainText('strava.com/settings/apps', { timeout: 10_000 });
		await dialog.getByText('Close', { exact: true }).click();
		await expect(dialog).toHaveCount(0);
		await expect(page).toHaveURL(/\/dashboard/);
	});

	test('the Sync button is released after a refusal', async ({ page, mockRoute }) => {
		await syncWith(mockRoute, page, 503, { error: 'strava_not_configured' });
		const card = page.locator('.integration-card', { hasText: 'Strava' });
		await expect(card.getByRole('button', { name: /Sync/i })).toBeEnabled({ timeout: 10_000 });
	});
});
