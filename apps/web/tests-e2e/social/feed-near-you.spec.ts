import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun } from '../fixtures/simulate';

/**
 * The Near you section under the Social feed's "Your feed is empty" block
 * (#1596). It belongs to the runner who follows nobody: once they follow
 * someone the feed's own states take over, quiet or not.
 */

test.describe('/social?tab=feed — Near you under the empty feed', () => {
	let loner: SagaUser;
	let follower: SagaUser;
	let followee: SagaUser;

	test.beforeAll(async () => {
		[loner, follower, followee] = await createSagaUsers(3, {
			displayNames: ['Feed Loner', 'Feed Follower', 'Feed Followee'],
		});
		const { error } = await getAdminClient()
			.from('user_follows')
			.insert({ follower_id: follower.id, followee_id: followee.id });
		if (error) throw new Error(`follow setup failed: ${error.message}`);
	});

	test.afterAll(async () => {
		await deleteSagaUsers([loner, follower, followee].filter(Boolean));
	});

	test('following nobody: the empty-feed block comes first, then Near you', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: loner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		try {
			await page.goto('/social?tab=feed');

			const empty = page.getByTestId('feed-empty');
			await expect(empty.getByRole('heading', { name: 'Your feed is empty' })).toBeVisible({
				timeout: 15_000,
			});
			await expect(empty.getByRole('link', { name: /Find people/ })).toHaveAttribute(
				'href',
				'/social?tab=people'
			);

			const section = page.getByTestId('near-you');
			await expect(section).toBeVisible();
			await expect(section.getByRole('heading', { level: 2, name: 'Near you' })).toBeVisible();
			await expect(page.getByTestId('near-you-ask')).toBeVisible();

			const nearYouFollowsEmpty = await empty.evaluate((el) => {
				const near = document.querySelector('[data-testid="near-you"]');
				return near !== null && Boolean(el.compareDocumentPosition(near) & Node.DOCUMENT_POSITION_FOLLOWING);
			});
			expect(nearYouFollowsEmpty).toBe(true);
		} finally {
			await ctx.close();
		}
	});

	test('following someone: no Near you, whether the feed is quiet or has runs', async ({
		browser,
	}) => {
		const ctx = await browser.newContext({ storageState: follower.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		try {
			await page.goto('/social?tab=feed');
			await expect(page.getByRole('heading', { name: 'No recent activity' })).toBeVisible({
				timeout: 15_000,
			});
			await expect(page.getByTestId('near-you')).toHaveCount(0);
			await expect(page.getByTestId('feed-empty')).toHaveCount(0);

			await insertRun({
				user_id: followee.id,
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				distance_m: 5_000,
				duration_s: 1_500,
				is_public: true,
				metadata: { activity_type: 'run' },
			});

			await page.reload();
			await expect(page.locator('article.entry').first()).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('near-you')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});
