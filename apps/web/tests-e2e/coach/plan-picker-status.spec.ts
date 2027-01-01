import { setStorageOnLoad } from '../fixtures/helpers';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The Coach's plan picker says what state each plan is in, in the reader's
 * language: a paused or abandoned plan used to show the stored English key.
 */
const SEED_PLAN_ID = 'a1a1eada-aaaa-0000-0000-000000000001';

test.use({ storageState: USER_A.storageStatePath });

test('a paused and an abandoned plan are named in the reader’s language', async ({ page, mockRoute }) => {
	await setStorageOnLoad(page, { consent: 'accepted', local: { locale: 'de' } });
	await mockRoute(
		page,
		(url) =>
			url.pathname.endsWith('/rest/v1/training_plans') &&
			url.searchParams.get('is_template') === 'eq.false' &&
			url.searchParams.get('select') === '*',
		async (route) => {
			if (route.request().method() !== 'GET') return route.fallback();
			const response = await route.fetch();
			const rows = (await response.json()) as Array<Record<string, unknown>>;
			const seed = rows.find((r) => r.id === SEED_PLAN_ID);
			if (!seed) throw new Error('the seed plan is missing from the list read');
			await route.fulfill({
				response,
				json: [
					{ ...seed, status: 'paused', name: 'Plan A' },
					{ ...seed, id: 'a1a1eada-aaaa-0000-0000-0000000000e3', status: 'abandoned', name: 'Plan B' },
				],
			});
		}
	);
	await page.goto('/messages/coach');
	await page.locator('.context-strip button.chip').first().click();
	const options = page.locator('.context-strip').getByRole('option');
	await expect(options.filter({ hasText: 'Plan A' })).toContainText('pausiert');
	await expect(options.filter({ hasText: 'Plan B' })).toContainText('abgebrochen');
});
