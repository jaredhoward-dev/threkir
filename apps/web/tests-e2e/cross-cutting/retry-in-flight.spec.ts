import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * A Retry that is still out must not say the list is empty. Each page here
 * cleared its error on the press while the failed read had left an empty
 * list behind, so "nothing here" showed until the answer landed.
 */
const PAGES = [
	{
		name: 'the plan library',
		path: '/plans/library',
		read: '**/rest/v1/training_plans*',
		error: 'plan-library-error',
		empty: 'No published plans yet.',
	},
	{
		name: 'Browse challenges',
		path: '/challenges',
		read: '**/rest/v1/rpc/browse_public_challenges*',
		error: 'challenges-browse-error',
		empty: 'No public challenges to join right now.',
	},
	{
		name: 'profile achievements',
		path: `/u/${USER_A.id}?tab=achievements`,
		read: '**/rest/v1/achievements?*',
		error: 'profile-section-error',
		empty: 'No badges yet — keep running.',
	},
];

test.describe('a Retry in flight is not an empty list', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const p of PAGES) {
		test(p.name, async ({ page, mockRoute }) => {
			let fail = true;
			let release = () => {};
			const held = new Promise<void>((r) => (release = r));
			await mockRoute(page, p.read, async (route) => {
				if (fail) {
					await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
					return;
				}
				await held;
				await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
			});
			await page.goto(p.path);
			const error = page.getByTestId(p.error);
			await expect(error).toBeVisible({ timeout: 15_000 });

			fail = false;
			await error.getByRole('button', { name: 'Retry' }).click();
			await expect(error).toHaveCount(0);
			await expect(page.getByText(p.empty)).toHaveCount(0);

			release();
			await expect(page.getByText(p.empty)).toBeVisible({ timeout: 15_000 });
		});
	}
});
