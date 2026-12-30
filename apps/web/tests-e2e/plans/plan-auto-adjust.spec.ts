import type { Browser, Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { readRow, readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * The plan that adjusts itself (issue #1753). A Pro runner who opens a plan
 * with a missed long run gets the week adjusted once, a card saying what
 * changed and why, and Keep the original week, which puts it back for good.
 * A free runner's plan is not written: one line says what Pro would have
 * changed and links to the Pro page, and the missed-workout prompt stays.
 *
 * Each test mints its own runner, so no other plan or run shapes the week.
 */

type Kind = 'easy' | 'tempo' | 'long';

interface SeedWorkout {
	day: number;
	kind: Kind;
	metres: number;
	done?: boolean;
}

/// A four-week build plan from `start` days from today, three sessions a
/// week on the days `week` gives (offsets inside the plan week).
async function seedPlan(
	userId: string,
	start: number,
	week: (index: number) => SeedWorkout[]
): Promise<{ planId: string; workoutIds: Map<string, string> }> {
	const admin = getAdminClient();
	const plan = await readRow(
		'the seeded plan',
		admin
			.from('training_plans')
			.insert({
				user_id: userId,
				name: 'e2e auto adjust',
				goal_event: 'distance_10k',
				goal_distance_m: 10000,
				start_date: browserDate(start),
				end_date: browserDate(start + 27),
				days_per_week: 3,
				status: 'active'
			})
			.select('id')
			.single()
	);
	const workoutIds = new Map<string, string>();
	for (let i = 0; i < 4; i++) {
		const row = await readRow(
			`week ${i}`,
			admin
				.from('plan_weeks')
				.insert({ plan_id: plan.id, week_index: i, phase: 'build', target_volume_m: 24000 })
				.select('id')
				.single()
		);
		const inserted = await readRows(
			`week ${i} workouts`,
			admin
				.from('plan_workouts')
				.insert(
					week(i).map((w) => ({
						week_id: row.id,
						scheduled_date: browserDate(start + 7 * i + w.day),
						kind: w.kind,
						target_distance_m: w.metres,
						manually_completed: w.done ?? false
					}))
				)
				.select('id, scheduled_date')
		);
		for (const w of inserted) workoutIds.set(w.scheduled_date, w.id);
	}
	return { planId: plan.id, workoutIds };
}

/// A plan nine days in: week 0 fully done, and in week 1 the easy run done
/// and the long run two days ago missed, with a tempo run still ahead.
function missedLongRunWeek(index: number): SeedWorkout[] {
	if (index === 0) {
		return [
			{ day: 0, kind: 'easy', metres: 6000, done: true },
			{ day: 2, kind: 'tempo', metres: 6000, done: true },
			{ day: 5, kind: 'long', metres: 12000, done: true }
		];
	}
	if (index === 1) {
		return [
			{ day: 0, kind: 'long', metres: 12000 },
			{ day: 1, kind: 'easy', metres: 6000, done: true },
			{ day: 4, kind: 'tempo', metres: 6000 }
		];
	}
	return [
		{ day: 0, kind: 'easy', metres: 6000 },
		{ day: 2, kind: 'tempo', metres: 6000 },
		{ day: 5, kind: 'long', metres: 12000 }
	];
}

async function makePro(userId: string): Promise<void> {
	const { error } = await getAdminClient()
		.from('user_profiles')
		.update({ subscription_tier: 'pro' })
		.eq('id', userId);
	if (error) throw error;
}

async function adjustments(planId: string) {
	return readRows(
		'the plan adjustments',
		getAdminClient()
			.from('plan_adjustments')
			.select('id, trigger, reverted_at')
			.eq('plan_id', planId)
			.order('created_at')
	);
}

async function workout(id: string) {
	return readRow(
		'the workout',
		getAdminClient()
			.from('plan_workouts')
			.select('scheduled_date, kind, target_distance_m')
			.eq('id', id)
			.single()
	);
}

async function openAs(browser: Browser, runner: SagaUser, path: string): Promise<Page> {
	const ctx = await browser.newContext({ storageState: runner.storageStatePath });
	const page = await ctx.newPage();
	await page.goto(path);
	return page;
}

test.describe('a plan that adjusts itself', () => {
	let runner: SagaUser;
	test.beforeEach(async () => {
		[runner] = await createSagaUsers(1, { displayNames: ['Adjust Runner'] });
	});
	test.afterEach(async () => {
		await deleteSagaUsers([runner]);
	});

	test('the card says what changed and Keep the original week puts it back', async ({ browser }) => {
		const { planId, workoutIds } = await seedPlan(runner.id, 0, () => [
			{ day: 1, kind: 'easy', metres: 6000 },
			{ day: 3, kind: 'easy', metres: 5000 },
			{ day: 5, kind: 'long', metres: 12000 }
		]);
		const changedId = workoutIds.get(browserDate(3));
		if (!changedId) throw new Error('the seeded workout is missing');
		const admin = getAdminClient();
		const { error } = await admin.from('plan_adjustments').insert({
			plan_id: planId,
			user_id: runner.id,
			trigger: 'missed_session',
			week_index: 0,
			occurrence_key: 'e2e-seeded',
			changes: [
				{
					workout_id: changedId,
					reason: 'drop_key_session',
					before: { scheduled_date: browserDate(3), kind: 'tempo', target_distance_m: 8000 },
					after: { scheduled_date: browserDate(3), kind: 'easy', target_distance_m: 5000 },
					restore: {
						target_duration_seconds: null,
						structure: null,
						pace_zone: null,
						target_pace_sec_per_km: null,
						target_pace_end_sec_per_km: null,
						target_pace_tolerance_sec: null,
						target_hr_min_bpm: null,
						target_hr_max_bpm: null,
						target_rpe_min: null,
						target_rpe_max: null
					}
				}
			]
		});
		if (error) throw error;

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByRole('heading', { name: 'Your plan changed' })).toBeVisible();
		await expect(card.getByTestId('plan-adjust-why')).toHaveText(
			'You missed a session, so we moved your next runs around it.'
		);
		const lines = card.getByTestId('plan-adjust-line');
		await expect(lines).toHaveCount(1);
		await expect(lines.first()).toContainText(/8(\.0)? km/);
		await expect(lines.first()).toContainText(/5(\.0)? km/);
		await expect(lines.first()).toContainText('becomes');

		const keep = card.getByRole('button', { name: 'Keep the original week' });
		await keep.focus();
		await page.keyboard.press('Enter');
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		await expect(card).toHaveCount(0);

		expect(await workout(changedId)).toEqual({
			scheduled_date: browserDate(3),
			kind: 'tempo',
			target_distance_m: 8000
		});
		const rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].reverted_at).not.toBeNull();

		await page.reload();
		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		expect(await adjustments(planId)).toHaveLength(1);
	});

	test('a Pro runner who missed a long run gets the week adjusted once and can keep the original', async ({
		browser
	}) => {
		await makePro(runner.id);
		const { planId } = await seedPlan(runner.id, -9, missedLongRunWeek);
		const before = await readRows(
			'the plan workouts',
			getAdminClient()
				.from('plan_workouts')
				.select('id, scheduled_date, kind, target_distance_m, plan_weeks!inner(plan_id)')
				.eq('plan_weeks.plan_id', planId)
				.order('id')
		);

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-adjust-why')).toHaveText(
			'You missed your long run, so we changed your next runs to make up for it.'
		);
		await expect(card.getByTestId('plan-adjust-line').first()).toBeVisible();
		await expect(page.getByTestId('missed-prompt')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-pro-line')).toHaveCount(0);

		let rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].trigger).toBe('missed_long_run');
		expect(rows[0].reverted_at).toBeNull();

		await page.reload();
		await expect(page.getByTestId('plan-adjust-card')).toBeVisible({ timeout: 10_000 });
		expect(await adjustments(planId)).toHaveLength(1);

		await page.getByTestId('plan-adjust-keep').click();
		await expect(page.getByText('Your original week is back.')).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);

		const after = await readRows(
			'the plan workouts',
			getAdminClient()
				.from('plan_workouts')
				.select('id, scheduled_date, kind, target_distance_m, plan_weeks!inner(plan_id)')
				.eq('plan_weeks.plan_id', planId)
				.order('id')
		);
		expect(after.map((w) => [w.id, w.scheduled_date, w.kind, w.target_distance_m])).toEqual(
			before.map((w) => [w.id, w.scheduled_date, w.kind, w.target_distance_m])
		);

		await page.reload();
		await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		rows = await adjustments(planId);
		expect(rows).toHaveLength(1);
		expect(rows[0].reverted_at).not.toBeNull();
	});

	test('a free runner keeps the plan and reads what Pro would have changed', async ({ browser }) => {
		const { planId } = await seedPlan(runner.id, -9, missedLongRunWeek);

		const page = await openAs(browser, runner, `/plans/${planId}`);
		const line = page.getByTestId('plan-adjust-pro-line');
		await expect(line).toBeVisible({ timeout: 10_000 });
		await expect(line).toContainText('You missed your long run. With Pro, your plan would have changed');
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		await expect(page.getByTestId('missed-prompt')).toBeVisible();
		expect(await adjustments(planId)).toHaveLength(0);

		await line.getByTestId('pro-upsell-link').click();
		await expect(page).toHaveURL(/\/settings\/upgrade/);
		expect(await adjustments(planId)).toHaveLength(0);
	});
});
