import { createHash } from 'node:crypto';

import { expect, test } from '../fixtures/test';
import { browserDate } from '../fixtures/dates';
import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_B } from '../fixtures/users';

/**
 * A whole plan a connected app drafted is started by a tap in the app, never
 * by a yes in the chat (issue #1672 C5/C8, decisions § 3115). USER_B has an
 * open draft on /plans, seeded the way mcp_draft_training_plan stores one;
 * Start asks for a yes to its warning, then start_drafted_plan creates the
 * plan and the page opens it. Discard leaves no plan behind.
 */

const admin = getAdminClient();
const NAME = 'e2e drafted 10K';
// private.grade_whole_plan's fingerprint of a runner whose plans the draft
// overlaps none of; any other value is refused as "your plans changed".
const NO_OVERLAP = createHash('md5').update('[]').digest('hex');
let draftId: string;

function weeks() {
	return [0, 1].map((w) => ({
		week_index: w,
		phase: 'build',
		target_volume_m: 15_000,
		notes: null,
		advice: null,
		workouts: [1, 3, 5].map((d) => ({
			scheduled_date: browserDate(7 + w * 7 + d),
			kind: 'easy',
			target_distance_m: 5_000,
			target_duration_seconds: null,
			target_pace_sec_per_km: null,
			target_pace_tolerance_sec: null,
			structure: null,
			notes: null,
			race_name: null,
			race_priority: null,
		})),
	}));
}

test.describe('starting a plan a connected app drafted', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test.beforeEach(async () => {
		draftId = crypto.randomUUID();
		const { error } = await admin.from('training_plan_drafts').insert({
			id: draftId,
			user_id: USER_B.id,
			client_id: 'e2e-connected-app',
			client_name: 'Claude',
			plan: {
				name: NAME,
				goal_event: 'distance_10k',
				goal_distance_m: 10_000,
				start_date: browserDate(7),
				end_date: browserDate(20),
				days_per_week: 3,
			},
			weeks: weeks(),
			overlap: 'refuse',
			verdict: 'unknown',
			reasons: [{ code: 'history_too_short', level: 'unknown' }],
			fingerprint: NO_OVERLAP,
		});
		expect(error).toBeNull();
	});

	test.afterEach(async () => {
		const { data } = await admin.from('training_plan_drafts').select('plan_id').eq('id', draftId).maybeSingle();
		if (data?.plan_id) await admin.from('training_plans').delete().eq('id', data.plan_id);
		await admin.from('training_plan_drafts').delete().eq('id', draftId);
	});

	test('Start asks for a yes to the warning, then opens the new plan', async ({ page }) => {
		await page.goto('/plans');
		const card = page.getByTestId('plan-draft');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card).toContainText('Drafted with Claude');
		await expect(card).toContainText(NAME);
		await expect(card.getByTestId('plan-draft-reasons')).toContainText("There isn't enough running history");

		await card.getByTestId('plan-draft-start').click();
		const dialog = page.getByTestId('plan-draft-start-confirm');
		await expect(dialog).toContainText(`Start "${NAME}"?`);
		await expect(dialog).toContainText("There isn't enough running history");
		await dialog.getByRole('button', { name: 'Start plan' }).click();

		await expect(page).toHaveURL(/\/plans\/[0-9a-f-]{36}$/, { timeout: 10_000 });
		await expect(page.getByRole('heading', { level: 1, name: NAME })).toBeVisible({ timeout: 10_000 });
		const draft = await readRow(
			'training plan draft',
			admin.from('training_plan_drafts').select('status, plan_id').eq('id', draftId).single(),
		);
		expect(draft.status).toBe('started');
		expect(page.url()).toContain(`/plans/${draft.plan_id}`);
	});

	test('Discard drops the draft and starts nothing', async ({ page }) => {
		await page.goto('/plans');
		const card = page.getByTestId('plan-draft');
		await card.getByTestId('plan-draft-discard').click({ timeout: 10_000 });
		await page.getByTestId('plan-draft-discard-confirm').getByRole('button', { name: 'Discard' }).click();
		await expect(card).toHaveCount(0, { timeout: 10_000 });

		const draft = await readRow(
			'training plan draft',
			admin.from('training_plan_drafts').select('status, plan_id').eq('id', draftId).single(),
		);
		expect(draft).toEqual({ status: 'discarded', plan_id: null });
	});
});
