import { expect, test } from '../fixtures/test';

import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { deleteRun, insertRun } from '../fixtures/simulate';

/**
 * The records list grades a record by the activity of the run that set it: a
 * 10 km record set on a walk has no age grade, a 5 km one that was run does.
 */
test.describe('/dashboard/progress record age grades', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	let users: SagaUser[] = [];
	const runIds: string[] = [];

	test.beforeAll(async () => {
		users = await createSagaUsers(1, { displayNames: ['Recorder'], healthConsent: true });
		const { error } = await getAdminClient()
			.from('user_profiles')
			.update({ gender: 'female', date_of_birth: '1986-03-04' })
			.eq('id', users[0].id);
		if (error) throw error;
		runIds.push(await insertRun({ user_id: users[0].id, distance_m: 5_000, duration_s: 1_500 }));
		runIds.push(
			await insertRun({ user_id: users[0].id, distance_m: 10_000, duration_s: 6_000, activity_type: 'walk' })
		);
	});

	test.afterAll(async () => {
		for (const id of runIds) await deleteRun(id).catch(() => {});
		await deleteSagaUsers(users);
	});

	test('a walked record has none, a run one does', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: users[0].storageStatePath });
		try {
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			await page.goto('/dashboard/progress');
			const row = (distance: string) =>
				page.locator('.pr-table tbody tr', { has: page.getByRole('cell', { name: distance, exact: true }) });
			await expect(row('5k').locator('.pr-age-grade')).toHaveText(/^\s*\d+\.\d%\s*$/);
			await expect(row('10k').locator('.pr-time')).toHaveText('1:40:00');
			await expect(row('10k').locator('.pr-age-grade')).toHaveText(/^\s*—\s*$/);
		} finally {
			await ctx.close();
		}
	});
});
