import { expect, test } from '../fixtures/test';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * The Followers and Following lists on /u/[id] read who the viewer follows on
 * their own. Until that has answered, a row has no Follow button: "Follow" on
 * someone already followed is a guess (decisions § 3646).
 */

const FOLLOWS_READ = '**/rest/v1/user_follows*followee_id=in.*';
const down = { status: 500, contentType: 'application/json', body: '{"message":"simulated"}' };

test.describe('/u/[id] — who the viewer follows could not be read', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async () => {
		const { error } = await getAdminClient()
			.from('user_follows')
			.upsert(
				{ follower_id: USER_A.id, followee_id: USER_B.id },
				{ onConflict: 'follower_id,followee_id' }
			);
		expect(error).toBeNull();
	});

	test('no row offers Follow until the read answers, and Retry brings the buttons', async ({
		page,
		mockRoute
	}) => {
		let fail = true;
		let release = () => {};
		const held = new Promise<void>((resolve) => {
			release = resolve;
		});
		await mockRoute(page, FOLLOWS_READ, async (route) => {
			await held;
			await (fail ? route.fulfill(down) : route.fallback());
		});
		await page.goto(`/u/${USER_A.id}?tab=following`);

		const alex = page.locator('.person-row', { hasText: 'Alex Chen' });
		const unknown = page.getByTestId('profile-follows-unknown');
		await expect(alex).toBeVisible({ timeout: 10_000 });
		await expect(page.locator('.person-toggle')).toHaveCount(0);
		await expect(unknown).toHaveCount(0);

		release();
		await expect(unknown).toContainText("Couldn't check who you follow.");
		await expect(page.locator('.person-toggle')).toHaveCount(0);

		fail = false;
		await unknown.getByRole('button', { name: 'Retry' }).click();
		await expect(alex.getByRole('button', { name: 'Unfollow Alex Chen' })).toBeVisible();
		await expect(unknown).toHaveCount(0);
		await expect(alex.locator('.person-main')).toBeVisible();
	});

	test('the line fits a 320 px screen with the text at 200%', async ({ page, mockRoute }) => {
		await page.setViewportSize({ width: 320, height: 640 });
		await mockRoute(page, FOLLOWS_READ, (route) => route.fulfill(down));
		await openAtTextSize(page, `/u/${USER_A.id}?tab=following`, 32);
		const unknown = page.getByTestId('profile-follows-unknown');
		await expect(unknown).toBeVisible({ timeout: 10_000 });
		const found = await itemsWiderThanScreen(page);
		const own = (lines: string[]) => lines.filter((l) => l.includes('check-failed'));
		expect({ wide: own(found.wide), cut: own(found.cut) }).toEqual({ wide: [], cut: [] });
	});
});
