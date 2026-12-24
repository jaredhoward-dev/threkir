import { browserDayAt } from './dates';
import { getAdminClient } from './local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from './saga-users';
import type { test as Test } from './test';

/**
 * A signed-in user of the test's own who may log food. The usual and recent
 * foods are built from 28 days of history, so a shared user's food would show
 * up among them. A spec passes in the `test` it imports from `fixtures/test`.
 */
export const withEater = (base: typeof Test) => base.extend<{ eater: SagaUser }>({
	eater: async ({}, use) => {
		const [user] = await createSagaUsers(1, { displayNames: ['Eater'], healthConsent: true });
		try {
			await use(user);
		} finally {
			await deleteSagaUsers([user]);
		}
	},
	storageState: async ({ eater }, use) => {
		await use(eater.storageStatePath);
	},
});

/// The page's read of past food behind the usual and recent shortcuts. Every
/// food read pages by 1,000 rows, so the size cannot tell them apart; only this
/// one asks for the newest first.
export function isFoodHistoryRead(url: URL): boolean {
	return url.pathname.endsWith('/rest/v1/food_log') && url.searchParams.get('order') === 'started_at.desc';
}

export type SeededFood = { item: string; slot: string; day: number; hour: number; kcal: number | null };

export async function seedFood(user: SagaUser, rows: SeededFood[]): Promise<void> {
	const { error } = await getAdminClient()
		.from('food_log')
		.insert(
			rows.map((r) => ({
				user_id: user.id,
				item_name: r.item,
				meal_slot: r.slot,
				started_at: browserDayAt(r.day, r.hour),
				calories: r.kcal,
				protein_g: 12,
				sodium_mg: 90,
			})),
		);
	if (error) throw error;
}
