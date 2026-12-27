import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { clearNotifications, deleteRun, insertKudos, insertRun } from '../fixtures/simulate';
import { USER_A, USER_C_PRO } from '../fixtures/users';

/**
 * Moving between two addresses of one route (decisions § 3428). SvelteKit
 * keeps the page component mounted when only its parameter changes, so a page
 * that loads on mount showed the previous item under the new address. Here
 * that would mean another run's details, and sets logged on another routine.
 */

/// Follows a link inside the app without passing another route, as the bell
/// does. SvelteKit's router answers the click, so the document is not reloaded.
async function followLink(page: Page, href: string): Promise<void> {
	await page.evaluate((to) => {
		const link = document.createElement('a');
		link.href = to;
		link.textContent = 'sibling';
		document.getElementById('main-content')?.append(link);
		link.click();
		link.remove();
	}, href);
}

async function seedRoutine(title: string, exercise: string): Promise<string> {
	const admin = getAdminClient();
	const { data: routine, error } = await admin
		.from('gym_routines')
		.insert({ author_id: USER_A.id, title, exercise_count: 1 })
		.select('id')
		.single();
	if (error || !routine) throw error ?? new Error('seed routine failed');
	const { data: ex, error: exError } = await admin
		.from('gym_routine_exercises')
		.insert({
			routine_id: routine.id,
			exercise_name: exercise,
			exercise_key: exercise.trim().toLowerCase(),
			position: 0,
		})
		.select('id')
		.single();
	if (exError || !ex) throw exError ?? new Error('seed exercise failed');
	const { error: setError } = await admin.from('gym_routine_sets').insert([
		{ routine_exercise_id: ex.id, set_index: 0, target_reps_min: 5, target_weight_kg: 60 },
		{ routine_exercise_id: ex.id, set_index: 1, target_reps_min: 5, target_weight_kg: 60 },
	]);
	if (setError) throw setError;
	return routine.id as string;
}

test.describe('two addresses of one page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a bell link from one run opens the other run', async ({ page }) => {
		const stamp = Date.now();
		const first = `E2E sibling first ${stamp}`;
		const second = `E2E sibling second ${stamp}`;
		const ids: string[] = [];
		try {
			await clearNotifications(USER_A.id);
			for (const title of [first, second]) {
				ids.push(
					await insertRun({
						user_id: USER_A.id,
						duration_s: 1800,
						distance_m: 5000,
						is_public: true,
						metadata: { title },
					}),
				);
			}
			await insertKudos(ids[1], USER_C_PRO.id);

			await page.goto(`/runs/${ids[0]}`);
			await expect(page.getByRole('heading', { name: first, level: 1 })).toBeVisible({ timeout: 15_000 });

			await page.locator('.bell-wrap .bell-btn').click();
			await page.locator('.bell-wrap .popover .item').first().click();
			await expect(page).toHaveURL(new RegExp(`/runs/${ids[1]}`));
			await expect(page.getByRole('heading', { name: second, level: 1 })).toBeVisible({ timeout: 15_000 });
			await expect(page.getByText(first)).toHaveCount(0);

			await page.goBack();
			await expect(page).toHaveURL(new RegExp(`/runs/${ids[0]}`));
			await expect(page.getByRole('heading', { name: first, level: 1 })).toBeVisible({ timeout: 15_000 });
		} finally {
			for (const id of ids) await deleteRun(id);
			await clearNotifications(USER_A.id);
		}
	});

	test('a gym session asks before it is left for another, and each keeps its own sets', async ({ page }) => {
		test.setTimeout(90_000);
		const stamp = Date.now();
		const a = { title: `E2E Sibling A ${stamp}`, lift: `E2E Sibling Press ${stamp}`, id: '' };
		const b = { title: `E2E Sibling B ${stamp}`, lift: `E2E Sibling Row ${stamp}`, id: '' };
		const band = page.getByTestId('gym-exec-band');
		try {
			a.id = await seedRoutine(a.title, a.lift);
			b.id = await seedRoutine(b.title, b.lift);

			await page.goto(`/gym/session/${a.id}`);
			await expect(band).toContainText(a.lift, { timeout: 15_000 });
			await page.getByTestId('gym-step-complete').click();
			await expect(band).toContainText('Set 2/2');

			await followLink(page, `/gym/session/${b.id}`);
			await expect(page.getByTestId('gym-leave-dialog')).toBeVisible({ timeout: 10_000 });
			await page.getByTestId('gym-leave-keep-draft').click();
			await expect(page).toHaveURL(new RegExp(`/gym/session/${b.id}$`), { timeout: 15_000 });
			await expect(band).toContainText(b.lift, { timeout: 15_000 });
			await expect(band).toContainText('Set 1/2');
			await expect(page.getByRole('heading', { name: b.title, level: 1 })).toBeVisible();

			await page.goBack();
			await expect(page).toHaveURL(new RegExp(`/gym/session/${a.id}$`));
			await expect(band).toContainText(a.lift, { timeout: 15_000 });
			await expect(band).toContainText('Set 2/2');
		} finally {
			const admin = getAdminClient();
			await admin
				.from('gym_workouts')
				.delete()
				.eq('user_id', USER_A.id)
				.in('title', [a.title, b.title]);
			await admin.from('gym_routines').delete().in('id', [a.id, b.id].filter(Boolean));
		}
	});
});
