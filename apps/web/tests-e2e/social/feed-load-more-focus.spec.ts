import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * /social?tab=feed: Load more leaves once the last page is in, and focus lands
 * on the first row that page added (WCAG 2.4.3, decisions § 3370). The feed
 * pages by 20, so one followed runner with 22 public runs fills a page and
 * leaves two behind it. Badge rows are placed among the runs by time, so their
 * read is answered empty: these runs would earn some.
 */

const PAGE = 20;
const RUNS = PAGE + 2;

test.describe('/social?tab=feed: focus after Load more', () => {
	test.describe.configure({ timeout: 90_000 });

	let users: SagaUser[] = [];

	test.afterEach(async () => {
		if (users.length > 0) await deleteSagaUsers(users);
		users = [];
	});

	test('Load more keeps focus while it works, then lands on the first run it added', async ({
		browser,
		mockRoute,
	}) => {
		const stamp = Date.now();
		users = await createSagaUsers(2, { displayNames: [`Reader ${stamp}`, `Followed ${stamp}`] });
		const [reader, followed] = users;
		const admin = getAdminClient();
		const { error: followError } = await admin
			.from('user_follows')
			.insert({ follower_id: reader.id, followee_id: followed.id });
		if (followError) throw new Error(`follow seed failed: ${followError.message}`);
		const title = (i: number) => `E2E feed page ${stamp} #${String(i).padStart(2, '0')}`;
		const { error: runsError } = await admin.from('runs').insert(
			Array.from({ length: RUNS }, (_, i) => ({
				user_id: followed.id,
				started_at: new Date(stamp - (i + 1) * 3_600_000).toISOString(),
				distance_m: 5_000,
				duration_s: 1_500,
				source: 'app',
				is_public: true,
				activity_type: 'run',
				metadata: { title: title(i + 1) },
			})),
		);
		if (runsError) throw new Error(`run seed failed: ${runsError.message}`);

		const ctx = await browser.newContext({ storageState: reader.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		try {
			await mockRoute(
				page,
				(url) => url.pathname.endsWith('/rest/v1/achievements'),
				(route) => route.fulfill({ status: 200, contentType: 'application/json', body: '[]' }),
			);
			let release!: () => void;
			const held = new Promise<void>((resolve) => (release = resolve));
			// Only the second page carries the keyset `or=`.
			await mockRoute(
				page,
				(url) => url.pathname.endsWith('/rest/v1/public_runs') && url.searchParams.has('or'),
				async (route) => {
					await held;
					await route.continue();
				},
			);

			await page.goto('/social?tab=feed');
			const entries = page.locator('article.entry');
			await expect(entries).toHaveCount(PAGE, { timeout: 15_000 });
			const more = page.locator('.load-more button');
			await more.press('Enter');
			await expect(more).toHaveAttribute('aria-disabled', 'true');
			await expect(more).toBeFocused();

			release();
			await expect(entries).toHaveCount(RUNS, { timeout: 15_000 });
			await expect(more).toHaveCount(0);
			await expect(entries.filter({ hasText: title(PAGE + 1) })).toBeFocused();
		} finally {
			await ctx.close();
		}
	});
});
