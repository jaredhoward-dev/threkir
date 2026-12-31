import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * /social?tab=people — a blocked pair must not find each other in discovery.
 *
 * `search_user_profiles` leaves out every profile with a block between it and
 * the caller, and the hydrate step asks `blocked_with_me` for the suggestion
 * and pasted-id paths (migration 20280807100000, decisions § 3643). Both
 * directions are pinned: the viewer's own block, and a block made by the
 * other runner, which the viewer's session cannot read from `user_blocks`.
 */
test.describe('people search — block filter', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a runner the viewer has blocked disappears from name search', async ({ page }) => {
		const admin = getAdminClient();
		// Clean slate: make sure no stale block row exists from a prior run.
		await admin
			.from('user_blocks')
			.delete()
			.eq('blocker_id', USER_A.id)
			.eq('blocked_id', USER_B.id);

		const search = () => page.getByPlaceholder('Search runners by name');
		const alexRow = page.locator('.person-row', { hasText: 'Alex Chen' });

		try {
			// Baseline: Alex Chen is discoverable by name before any block.
			await page.goto('/social?tab=people');
			await expect(search()).toBeVisible({ timeout: 10_000 });
			await search().fill('Alex');
			await expect(alexRow).toBeVisible({ timeout: 5_000 });

			// The viewer blocks Alex (block_user's follow-drain is irrelevant here).
			const { error } = await admin
				.from('user_blocks')
				.insert({ blocker_id: USER_A.id, blocked_id: USER_B.id });
			expect(error).toBeNull();

			// Reload and repeat the exact same search: Alex must no longer appear.
			await page.reload();
			await expect(search()).toBeVisible({ timeout: 10_000 });
			await search().fill('Alex');
			// Give the debounced search + hydration time to resolve, then
			// assert the row is absent.
			await expect(
				page.getByRole('heading', { name: /No runners match/ })
			).toBeVisible({ timeout: 5_000 });
			await expect(alexRow).toHaveCount(0);
		} finally {
			await admin
				.from('user_blocks')
				.delete()
				.eq('blocker_id', USER_A.id)
				.eq('blocked_id', USER_B.id);
		}
	});

	test('a runner who blocked the viewer disappears from name search and a pasted id', async ({ page }) => {
		const admin = getAdminClient();
		const clear = () =>
			admin.from('user_blocks').delete().eq('blocker_id', USER_B.id).eq('blocked_id', USER_A.id);
		await clear();

		const search = () => page.getByPlaceholder('Search runners by name');
		const alexRow = page.locator('.person-row', { hasText: 'Alex Chen' });
		const none = page.getByRole('heading', { name: /No runners match/ });

		try {
			await page.goto('/social?tab=people');
			await expect(search()).toBeVisible({ timeout: 10_000 });
			await search().fill(USER_B.id);
			await expect(alexRow).toBeVisible({ timeout: 5_000 });

			const { error } = await admin
				.from('user_blocks')
				.insert({ blocker_id: USER_B.id, blocked_id: USER_A.id });
			expect(error).toBeNull();

			// By name: the same empty state a name nobody has gets.
			await page.reload();
			await expect(search()).toBeVisible({ timeout: 10_000 });
			await search().fill('Alex');
			await expect(none).toBeVisible({ timeout: 5_000 });
			await expect(alexRow).toHaveCount(0);

			// By pasted id, which does not go through the search function.
			await search().fill(USER_B.id);
			await expect(none).toBeVisible({ timeout: 5_000 });
			await expect(alexRow).toHaveCount(0);
		} finally {
			await clear();
		}
	});
});
