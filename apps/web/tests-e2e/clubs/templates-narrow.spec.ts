import { acceptCookieConsent } from '../fixtures/helpers';
import { openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * A plan on a club's Templates tab, on phone widths: its goal is named in
 * words, and its details and its buttons never share the same space.
 */
const CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs/[slug] Templates tab on a phone', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const ids: string[] = [];
	const stamp = Date.now();
	const named = `E2E first 5K plan ${stamp}`;
	const custom = `E2E ultra builder ${stamp}`;

	test.beforeAll(async () => {
		const row = {
			user_id: USER_A.id,
			club_id: CLUB_ID,
			is_template: true,
			status: 'completed',
			days_per_week: 4,
			start_date: '2026-01-05',
			end_date: '2026-03-01',
		};
		const { data, error } = await getAdminClient()
			.from('training_plans')
			.insert([
				{ ...row, name: named, goal_event: 'distance_5k', goal_distance_m: 5000 },
				{ ...row, name: custom, goal_event: 'custom', goal_distance_m: 50000 },
			])
			.select('id');
		if (error || !data) throw error ?? new Error('seed templates failed');
		ids.push(...data.map((r) => r.id as string));
	});

	test.afterAll(async () => {
		await getAdminClient().from('training_plans').delete().in('id', ids);
	});

	test('names the goal the way the plan pages do', async ({ page }) => {
		await page.goto('/clubs/richmond-run-club');
		await page.getByRole('tab', { name: /^Templates/ }).click();
		const meta = (name: string) =>
			page.locator('.template-row', { hasText: name }).locator('.template-meta');
		await expect(meta(named)).toHaveText(/^\s*5K\s+· 4\/wk\s*$/, { timeout: 10_000 });
		await expect(meta(custom)).toHaveText(/^\s*(50\.00 km|31\.07 mi)\s+· 4\/wk\s*$/);
	});

	for (const px of [16, 24, 32]) {
		test(`details and buttons keep apart at ${px / 0.16} % text`, async ({ page, context }) => {
			await acceptCookieConsent(context);
			for (const width of [320, 390]) {
				await page.setViewportSize({ width, height: 844 });
				await openAtTextSize(page, '/clubs/richmond-run-club', px, page.getByTestId('club-invite-card'));
				await page.getByRole('tab', { name: /^Templates/ }).click();
				await expect(page.locator('.template-row', { hasText: named })).toBeVisible({ timeout: 10_000 });
				const faults = await page.locator('.template-row').evaluateAll((rows) =>
					rows.flatMap((row) => {
						const edge = row.getBoundingClientRect();
						const buttons = [...row.querySelectorAll('.btn')].map((b) => b.getBoundingClientRect());
						const out: string[] = [];
						for (const el of row.querySelectorAll('strong, .template-meta')) {
							const range = document.createRange();
							range.selectNodeContents(el);
							for (const t of range.getClientRects()) {
								if (t.right > edge.right + 0.5) out.push(`"${el.textContent?.trim()}" leaves its card`);
								for (const b of buttons) {
									if (
										Math.min(t.right, b.right) - Math.max(t.left, b.left) > 0.5 &&
										Math.min(t.bottom, b.bottom) - Math.max(t.top, b.top) > 0.5
									)
										out.push(`"${el.textContent?.trim()}" runs under a button`);
								}
							}
						}
						if (buttons.some((b) => b.right > edge.right + 0.5 || b.left < edge.left - 0.5))
							out.push(`a button of "${row.querySelector('strong')?.textContent}" leaves its card`);
						return [...new Set(out)];
					})
				);
				expect.soft(faults, `${width} px`).toEqual([]);
			}
		});
	}
});
