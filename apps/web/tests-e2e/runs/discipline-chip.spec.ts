import { setStorageOnLoad } from '../fixtures/helpers';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/** What a watch file called the run, beside the activity: a word, never the stored code. */
test.use({ storageState: USER_A.storageStatePath });

for (const [stored, word] of [
	['virtual_activity', 'Virtuell'],
	['lap_swimming', null],
] as const) {
	test(`a run stored as ${stored} shows ${word ?? 'nothing'}`, async ({ page }) => {
		const id = await insertRun({
			user_id: USER_A.id,
			distance_m: 5000,
			duration_s: 1800,
			metadata: { sub_sport: stored },
		});
		try {
			await setStorageOnLoad(page, { consent: 'accepted', local: { locale: 'de' } });
			await page.goto(`/runs/${id}`);
			const meta = page.locator('.detail-meta');
			await expect(meta).toBeVisible({ timeout: 15_000 });
			await expect(meta).toContainText('Laufen');
			const chip = page.getByTestId('discipline-chip');
			if (word) await expect(chip).toContainText(word);
			else await expect(chip).toHaveCount(0);
			await expect(meta).not.toContainText(/virtual_|swimming/i);
		} finally {
			await deleteRun(id);
		}
	});
}
