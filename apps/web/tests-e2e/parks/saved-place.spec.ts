import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The saved place on `/collections` (issue #1586 S7, decisions § 2953). Seed
 * opens the `saved_place` gate, so the controls render: the runner saves the
 * device's fix, the database keeps it to two decimals, the next visit starts
 * from it, and forgetting it removes the row. The gate-shut half (no control,
 * no read) is pinned from source by `src/lib/parks/saved_place.test.ts` and
 * on the server by `saved_place_park_local_test.sql`.
 */

test.describe('saved place on Collections (web)', () => {
	test.use({
		storageState: USER_A.storageStatePath,
		geolocation: { latitude: 37.33412, longitude: -78.20367 },
		permissions: ['geolocation'],
	});

	const specStartedAt = new Date().toISOString();

	async function clear() {
		const admin = getAdminClient();
		await admin.from('user_saved_places').delete().eq('user_id', USER_A.id);
		await admin
			.from('achievements')
			.delete()
			.eq('user_id', USER_A.id)
			.eq('badge_key', 'park_local')
			.gte('earned_at', specStartedAt);
	}

	test.beforeAll(clear);
	test.afterAll(clear);

	test('save the fix, come back to it, then forget it', async ({ page }) => {
		await page.goto('/collections');
		await expect(page.getByTestId('collections-saved-place')).toBeVisible();
		await expect(page.getByTestId('collections-saved-place-save')).toHaveCount(0);

		await page.getByTestId('collections-near-locate').click();
		await page.getByTestId('collections-saved-place-save').click();
		await expect(page.getByTestId('collections-saved-place-saved')).toHaveText('Place saved.');

		const { data: row, error } = await getAdminClient()
			.from('user_saved_places')
			.select('lat, lng, label')
			.eq('user_id', USER_A.id)
			.single();
		expect(error).toBeNull();
		expect(row).toEqual({ lat: 37.33, lng: -78.2, label: null });

		await page.reload();
		await expect(page.getByTestId('collections-near-from')).toContainText('From your saved place');
		await expect(page.getByTestId('collections-saved-place-save')).toHaveCount(0);

		await page.getByTestId('collections-saved-place-forget').click();
		await expect(page.getByTestId('collections-saved-place-forget')).toHaveCount(0);
		await expect(page.getByTestId('collections-near-from')).toHaveCount(0);
		const { count } = await getAdminClient()
			.from('user_saved_places')
			.select('user_id', { count: 'exact', head: true })
			.eq('user_id', USER_A.id);
		expect(count).toBe(0);
	});
});
