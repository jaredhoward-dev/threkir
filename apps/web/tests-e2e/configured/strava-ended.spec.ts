import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_B } from '../fixtures/users';

/**
 * A Strava link the runner did not end says so on the card (decisions § 3397).
 * In the configured lane because a build with no Strava client id draws no
 * card for a link that is not live. USER_B holds no `integrations` row in the
 * seed and is put back to that after each test.
 */

const ENDED_AT = '2026-05-10T12:00:00.123456+00:00';

async function plantEndedLink(reason: string) {
	const { error } = await getAdminClient().from('integrations').upsert(
		{
			user_id: USER_B.id,
			provider: 'strava',
			disconnected_at: ENDED_AT,
			disconnected_reason: reason,
			end_dismissed_for: null,
		},
		{ onConflict: 'user_id,provider' },
	);
	if (error) throw error;
}

async function openCard(page: Page) {
	const read = page.waitForResponse(
		(r) =>
			r.request().method() === 'GET' &&
			(new URL(r.url()).searchParams.get('select') ?? '').includes('end_dismissed_for'),
	);
	await page.goto('/settings/integrations');
	await read;
	const card = page.getByTestId('integration-strava');
	await expect(card).toBeVisible();
	return card;
}

test.describe('/settings/integrations: a Strava link that ended by itself', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test.afterEach(async () => {
		await getAdminClient().from('integrations').delete().eq('user_id', USER_B.id);
	});

	test('is told with its date until the runner closes it', async ({ page }) => {
		await plantEndedLink('athlete_deauthorized');
		const card = await openCard(page);
		await expect(card.getByTestId('strava-ended')).toContainText('10 May 2026');
		const connect = card.getByRole('button', { name: 'Connect', exact: true });
		await expect(connect).toBeVisible();

		const saved = page.waitForResponse((r) => r.request().method() === 'PATCH' && r.url().includes('/integrations'));
		await card.getByRole('button', { name: 'Dismiss' }).click();
		await expect(card.getByTestId('strava-ended')).toHaveCount(0);
		await expect(connect).toBeFocused();
		expect((await saved).ok()).toBe(true);

		await expect((await openCard(page)).getByTestId('strava-ended')).toHaveCount(0);
	});

	test('ended because another account holds it, says to disconnect it there first', async ({ page }) => {
		await plantEndedLink('duplicate_athlete');
		const note = (await openCard(page)).getByTestId('strava-ended');
		await expect(note).toContainText('10 May 2026');
		await expect(note).toContainText('connected to another Threkir account');
	});

	test('is not told when the runner ended it', async ({ page }) => {
		await plantEndedLink('user_initiated');
		await expect((await openCard(page)).getByTestId('strava-ended')).toHaveCount(0);
	});
});
