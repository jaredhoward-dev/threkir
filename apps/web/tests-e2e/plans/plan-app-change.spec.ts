import { expect, test } from '../fixtures/test';
import { browserDate } from '../fixtures/dates';
import { readRow } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_B } from '../fixtures/users';

/**
 * A connected app's changes to a plan, on the plan page (issue #1672 J4,
 * decisions § 3116). USER_B owns a plan a connected app moved one workout
 * on; the page names the app, and Undo puts the workout back through
 * undo_plan_change, or says why it cannot when the workout changed since. An
 * open draft can be discarded. Rows are seeded the way mcp_save_plan_change
 * and mcp_draft_plan_change write them, and every write is read back.
 */

const admin = getAdminClient();
const APP = 'Claude';
let planId: string;
let weekId: string;
let easyId: string;
let changeId: string;

function image(id: string, date: string) {
	return {
		id,
		week_id: weekId,
		scheduled_date: date,
		kind: 'easy',
		target_distance_m: 8_000,
		target_duration_seconds: null,
		target_pace_sec_per_km: null,
		target_pace_end_sec_per_km: null,
		target_pace_tolerance_sec: null,
		pace_zone: null,
		target_rpe_min: null,
		target_rpe_max: null,
		structure: null,
		notes: null,
		race_name: null,
		race_priority: null,
		race_taper_applied_at: null,
		skipped_at: null,
		missed_ack_at: null,
		done: false,
	};
}

test.describe('connected app changes on the plan page', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test.beforeEach(async () => {
		planId = crypto.randomUUID();
		weekId = crypto.randomUUID();
		easyId = crypto.randomUUID();
		changeId = crypto.randomUUID();
		const { error: planErr } = await admin.from('training_plans').insert({
			id: planId,
			user_id: USER_B.id,
			name: 'e2e app change',
			goal_event: 'distance_10k',
			goal_distance_m: 10_000,
			start_date: browserDate(0),
			end_date: browserDate(6),
			status: 'active',
			days_per_week: 3,
		});
		expect(planErr).toBeNull();
		const { error: weekErr } = await admin
			.from('plan_weeks')
			.insert({ id: weekId, plan_id: planId, week_index: 0, phase: 'build', target_volume_m: 20_000 });
		expect(weekErr).toBeNull();
		const { error: woErr } = await admin.from('plan_workouts').insert({
			id: easyId,
			week_id: weekId,
			scheduled_date: browserDate(3),
			kind: 'easy',
			target_distance_m: 8_000,
		});
		expect(woErr).toBeNull();
		const { error: changeErr } = await admin.from('plan_changes').insert({
			id: changeId,
			user_id: USER_B.id,
			plan_id: planId,
			client_id: 'e2e-connected-app',
			client_name: APP,
			changes: [{ id: easyId, before: image(easyId, browserDate(2)), after: image(easyId, browserDate(3)) }],
			verdict: 'ok',
		});
		expect(changeErr).toBeNull();
	});

	test.afterEach(async () => {
		await admin.from('training_plans').delete().eq('id', planId);
	});

	test('the change names the app, and Undo puts the workout back', async ({ page }) => {
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-app-change');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-app-change-badge')).toContainText(`Made with ${APP}`);
		await expect(card).toContainText('Moved:');

		await card.getByTestId('plan-app-change-undo').click();
		const dialog = page.getByTestId('plan-app-change-confirm');
		await expect(dialog).toContainText(`Undo the change made with ${APP}?`);
		await dialog.getByRole('button', { name: 'Undo' }).click();

		await expect(card.getByTestId('plan-app-change-undone')).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-app-change-undo')).toHaveCount(0);
		const workout = await readRow(
			'plan workout',
			admin.from('plan_workouts').select('scheduled_date').eq('id', easyId).single(),
		);
		expect(workout.scheduled_date).toBe(browserDate(2));
		const change = await readRow(
			'plan change',
			admin.from('plan_changes').select('undone_at').eq('id', changeId).single(),
		);
		expect(change.undone_at).not.toBeNull();
	});

	test('a race whose goal time or priority alone changed says which', async ({ page }) => {
		const race = {
			...image(easyId, browserDate(3)),
			kind: 'race',
			race_name: 'Harbour 5K',
			target_distance_m: 5_000,
			target_duration_seconds: 1_500,
			race_priority: 'B',
		};
		const { error } = await admin
			.from('plan_changes')
			.update({
				changes: [
					{ id: easyId, before: race, after: { ...race, target_duration_seconds: 1_440 } },
					{ id: easyId, before: race, after: { ...race, race_priority: 'C' } },
				],
			})
			.eq('id', changeId);
		expect(error).toBeNull();

		await page.goto(`/plans/${planId}`);
		const lines = page.getByTestId('plan-app-change').locator('.diff li');
		await expect(lines.nth(0)).toContainText(/Goal 25:00 · Priority B → .*Goal 24:00 · Priority B/, { timeout: 10_000 });
		await expect(lines.nth(1)).toContainText(/Goal 25:00 · Priority B → .*Goal 25:00 · Priority C/);
	});

	test('a goal time change shows both times, and Undo brings the old one back', async ({ page }) => {
		const { error } = await admin.from('training_plans').update({ goal_time_seconds: 2700, vdot: 45.4 }).eq('id', planId);
		expect(error).toBeNull();
		const { error: goalErr } = await admin
			.from('plan_changes')
			.update({
				changes: [],
				goal: {
					distance_m: 10_000,
					recent_5k: false,
					before: { goal_time_seconds: 3000, vdot: 40 },
					after: { goal_time_seconds: 2700, vdot: 45.4 },
				},
			})
			.eq('id', changeId);
		expect(goalErr).toBeNull();

		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-app-change');
		await expect(card.getByTestId('plan-app-change-goal')).toHaveText('Goal time: 50:00 → 45:00', { timeout: 10_000 });
		await card.getByTestId('plan-app-change-undo').click();
		await page.getByTestId('plan-app-change-confirm').getByRole('button', { name: 'Undo' }).click();
		await expect(card.getByTestId('plan-app-change-undone')).toBeVisible({ timeout: 10_000 });
		const plan = await readRow(
			'training plan',
			admin.from('training_plans').select('goal_time_seconds').eq('id', planId).single(),
		);
		expect(plan.goal_time_seconds).toBe(3000);
	});

	test('Undo says why when the workout was changed since', async ({ page }) => {
		const { error } = await admin.from('plan_workouts').update({ target_distance_m: 9_000 }).eq('id', easyId);
		expect(error).toBeNull();

		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-app-change');
		await card.getByTestId('plan-app-change-undo').click({ timeout: 10_000 });
		await page.getByTestId('plan-app-change-confirm').getByRole('button', { name: 'Undo' }).click();

		await expect(card.getByTestId('plan-app-change-refusal')).toContainText(
			"This can't be undone",
			{ timeout: 10_000 },
		);
		await expect(card.getByTestId('plan-app-change-refusal')).toContainText('was changed again since');
		const workout = await readRow(
			'plan workout',
			admin.from('plan_workouts').select('scheduled_date, target_distance_m').eq('id', easyId).single(),
		);
		expect(workout).toEqual({ scheduled_date: browserDate(3), target_distance_m: 9_000 });
	});

	test('an open draft can be discarded, and the plan is left as it was', async ({ page }) => {
		const draftId = crypto.randomUUID();
		const { error } = await admin.from('plan_change_drafts').insert({
			id: draftId,
			user_id: USER_B.id,
			plan_id: planId,
			client_id: 'e2e-connected-app',
			operations: [{ op: 'move', workout_id: easyId, date: browserDate(4) }],
			changes: [{ id: easyId, before: image(easyId, browserDate(3)), after: image(easyId, browserDate(4)) }],
			verdict: 'ok',
			fingerprint: '0123456789abcdef0123456789abcdef',
		});
		expect(error).toBeNull();

		await page.goto(`/plans/${planId}`);
		const draft = page.getByTestId('plan-app-change-draft');
		await expect(draft).toBeVisible({ timeout: 10_000 });
		await expect(draft).toContainText(`Not saved yet: a change from ${APP}`);
		await draft.getByTestId('plan-app-change-discard').click();
		await page.getByTestId('plan-app-change-confirm').getByRole('button', { name: 'Discard' }).click();
		await expect(draft).toHaveCount(0, { timeout: 10_000 });

		const row = await readRow(
			'plan change draft',
			admin.from('plan_change_drafts').select('status').eq('id', draftId).single(),
		);
		expect(row.status).toBe('discarded');
		const workout = await readRow(
			'plan workout',
			admin.from('plan_workouts').select('scheduled_date').eq('id', easyId).single(),
		);
		expect(workout.scheduled_date).toBe(browserDate(3));
	});

	test('a draft saved meanwhile cannot be discarded, and the page says so and catches up', async ({ page }) => {
		const draftId = crypto.randomUUID();
		const { error } = await admin.from('plan_change_drafts').insert({
			id: draftId,
			user_id: USER_B.id,
			plan_id: planId,
			client_id: 'e2e-connected-app',
			operations: [{ op: 'move', workout_id: easyId, date: browserDate(4) }],
			changes: [{ id: easyId, before: image(easyId, browserDate(3)), after: image(easyId, browserDate(4)) }],
			verdict: 'ok',
			fingerprint: '0123456789abcdef0123456789abcdef',
		});
		expect(error).toBeNull();

		await page.goto(`/plans/${planId}`);
		const draft = page.getByTestId('plan-app-change-draft');
		await expect(draft).toBeVisible({ timeout: 10_000 });
		const { error: savedErr } = await admin
			.from('plan_change_drafts')
			.update({ status: 'saved', decided_at: new Date().toISOString() })
			.eq('id', draftId);
		expect(savedErr).toBeNull();

		await draft.getByTestId('plan-app-change-discard').click();
		await page.getByTestId('plan-app-change-confirm').getByRole('button', { name: 'Discard' }).click();
		await expect(page.getByText('This change was already saved or replaced')).toBeVisible({ timeout: 10_000 });
		await expect(draft).toHaveCount(0);
	});
});
