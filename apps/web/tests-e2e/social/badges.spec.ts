import { expect, test } from '../fixtures/test';

import { insertAchievement, deleteAchievement } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * Achievements / badges (docs/features/achievements.md).
 *
 * Pins the three surfaces: the profile Achievements tab renders the owner's
 * badges, the public share page loads anonymously, and a cross-user view shows
 * only public badges (a private badge is invisible to another user, per the
 * achievements_public_select RLS policy).
 */

test.describe('Achievements — profile, share page, cross-user privacy', () => {
	let publicBadgeId: string | null = null;
	let privateBadgeId: string | null = null;

	test.beforeAll(async () => {
		// insertAchievement upserts on (user_id, badge_key, tier): the award
		// triggers derive badges from USER_A's runs/PRs, so a sibling spec's
		// data can auto-award these slots first — the upsert pins the row to
		// the value/visibility asserted below either way.
		publicBadgeId = await insertAchievement({
			user_id: USER_A.id,
			badge_key: 'distance_single',
			tier: 'platinum',
			source_kind: 'distance',
			value_num: 60_000,
			is_public: true
		});
		privateBadgeId = await insertAchievement({
			user_id: USER_A.id,
			badge_key: 'pr',
			tier: 'gold',
			source_kind: 'pr',
			value_num: 5,
			is_public: false
		});
	});

	test.afterAll(async () => {
		if (publicBadgeId) await deleteAchievement(publicBadgeId).catch(() => {});
		if (privateBadgeId) await deleteAchievement(privateBadgeId).catch(() => {});
	});

	test.describe('as the owner', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test('owner sees both the public and the private badge', async ({ page }) => {
			await page.goto(`/u/${USER_A.id}?tab=achievements`);
			await expect(page.getByText('Ultra')).toBeVisible();
			await expect(page.getByText('PR collector')).toBeVisible();
		});
	});

	test.describe('as another user', () => {
		test.use({ storageState: USER_B.storageStatePath });

		test("one profile's failed badge read never shows on the next", async ({ page, mockRoute }) => {
			let fail!: () => void;
			const held = new Promise<void>((resolve) => (fail = resolve));
			await mockRoute(page, `**/rest/v1/achievements?*user_id=eq.${USER_A.id}*`, async (route) => {
				await held;
				await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
			});
			const asked = page.waitForRequest(`**/rest/v1/achievements?*user_id=eq.${USER_A.id}*`);
			await page.goto(`/u/${USER_A.id}?tab=achievements`);
			await asked;
			// A same-route client navigation, as a followers-list link is.
			const next = page.waitForResponse(`**/rest/v1/achievements?*user_id=eq.${USER_B.id}*`);
			await page.evaluate((href) => {
				const a = document.createElement('a');
				a.href = href;
				document.body.append(a);
				a.click();
			}, `/u/${USER_B.id}?tab=achievements`);
			await next;
			const failed = page.waitForResponse(`**/rest/v1/achievements?*user_id=eq.${USER_A.id}*`);
			fail();
			await failed;
			await expect(page).toHaveURL(new RegExp(USER_B.id));
			await expect(page.getByTestId('profile-section-error')).toHaveCount(0);
		});

		test('only the public badge is visible cross-user', async ({ page }) => {
			await page.goto(`/u/${USER_A.id}?tab=achievements`);
			await expect(page.getByText('Ultra')).toBeVisible();
			await expect(page.getByText('PR collector')).toHaveCount(0);
		});
	});

	test.describe('public share page', () => {
		test('the share page loads anonymously for a public badge', async ({ page }) => {
			await page.goto(`/share/badge/${publicBadgeId}`);
			await expect(page.getByRole('heading', { name: 'Ultra' })).toBeVisible();
		});

		test('a private badge share renders the not-available card', async ({ page }) => {
			await page.goto(`/share/badge/${privateBadgeId}`);
			await expect(page.getByText("This badge isn't available.")).toBeVisible();
		});
	});
});
