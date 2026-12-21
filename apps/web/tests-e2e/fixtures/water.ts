import { expect } from '@playwright/test';

import { browserDate } from './dates';
import { getAdminClient } from './local-supabase';

/**
 * Waits until today's water taps have reached the account. The card counts a
 * tap before it is saved, and one still on its way survives a reload and is
 * counted then, so a spec that writes the row itself has to wait first.
 */
export async function expectWaterSaved(userId: string, ml: number): Promise<void> {
	await expect
		.poll(async () => {
			const { data, error } = await getAdminClient()
				.from('water_intake')
				.select('ml')
				.eq('user_id', userId)
				.eq('day', browserDate())
				.maybeSingle();
			if (error) throw error;
			return data?.ml ?? null;
		})
		.toBe(ml);
}
