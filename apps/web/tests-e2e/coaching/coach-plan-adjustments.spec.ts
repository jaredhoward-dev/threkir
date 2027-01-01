import { expect, test } from '../fixtures/test';
import { browserDate } from '../fixtures/dates';
import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_B, USER_C_PRO } from '../fixtures/users';

/**
 * The coach who assigned a plan sees what it changed about itself, read only,
 * and the runner is told on their own card that the coach can (issue #1753,
 * decisions § 3612).
 *
 * USER_B (alex) is the runner and owns the plan; USER_C_PRO (morgan) is the
 * coach who assigned it, with an active link. The adjustments are filed the
 * way apply_plan_adjustment records them, so the runner's tier plays no part.
 */

const admin = getAdminClient();
let planId: string;
let easyId: string;
let tempoId: string;
let linkId: string;

async function seed(options: { assigned?: boolean } = {}): Promise<void> {
	planId = crypto.randomUUID();
	const week0 = crypto.randomUUID();
	easyId = crypto.randomUUID();
	tempoId = crypto.randomUUID();
	linkId = crypto.randomUUID();
	await admin.from('coach_athletes').delete().eq('coach_id', USER_C_PRO.id).eq('athlete_id', USER_B.id);
	const { error: linkErr } = await admin.from('coach_athletes').insert({
		id: linkId,
		coach_id: USER_C_PRO.id,
		athlete_id: USER_B.id,
		status: 'active',
		invite_token: `e2e-coach-adjust-${linkId}`,
		accepted_at: new Date().toISOString(),
	});
	expect(linkErr).toBeNull();
	const { error: planErr } = await admin.from('training_plans').insert({
		id: planId,
		user_id: USER_B.id,
		name: 'e2e coach sees changes',
		goal_event: 'distance_half',
		goal_distance_m: 21097,
		start_date: browserDate(0),
		end_date: browserDate(13),
		status: 'active',
		days_per_week: 4,
		assigned_by_coach_id: options.assigned === false ? null : USER_C_PRO.id,
	});
	expect(planErr).toBeNull();
	const { error: weekErr } = await admin
		.from('plan_weeks')
		.insert([{ id: week0, plan_id: planId, week_index: 0, phase: 'build', target_volume_m: 13_000 }]);
	expect(weekErr).toBeNull();
	const { error: workoutErr } = await admin.from('plan_workouts').insert([
		{ id: easyId, week_id: week0, scheduled_date: browserDate(2), kind: 'easy', target_distance_m: 5_000 },
		{ id: tempoId, week_id: week0, scheduled_date: browserDate(4), kind: 'easy', target_distance_m: 5_000 },
	]);
	expect(workoutErr).toBeNull();
}

async function cleanUp(): Promise<void> {
	await admin.from('training_plans').delete().eq('id', planId);
	await admin.from('coach_athletes').delete().eq('id', linkId);
}

/// One adjustment easing a workout from an 8 km tempo to the 5 km easy run the
/// seeded row now is.
async function seedAdjustment(options: {
	workoutId: string;
	day: number;
	key: string;
	trigger: 'missed_session' | 'missed_days';
	reverted?: boolean;
	restoredCount?: number;
	alsoWorkoutId?: string;
	createdDaysAgo?: number;
}): Promise<string> {
	const id = crypto.randomUUID();
	const created = new Date(Date.now() - (options.createdDaysAgo ?? 0) * 86_400_000).toISOString();
	const { error } = await admin.from('plan_adjustments').insert({
		id,
		plan_id: planId,
		user_id: USER_B.id,
		trigger: options.trigger,
		week_index: 0,
		occurrence_key: options.key,
		created_at: created,
		reverted_at: options.reverted ? new Date().toISOString() : null,
		restored_count: options.restoredCount ?? null,
		changes: [options.workoutId, ...(options.alsoWorkoutId ? [options.alsoWorkoutId] : [])].map((workoutId) => ({
			workout_id: workoutId,
			reason: 'drop_key_session',
			before: { scheduled_date: browserDate(options.day), kind: 'tempo', target_distance_m: 8000 },
			after: { scheduled_date: browserDate(options.day), kind: 'easy', target_distance_m: 5000 },
			restore: {},
		})),
	});
	expect(error).toBeNull();
	return id;
}

test.describe('coach: what an assigned plan changed', () => {
	test.use({ storageState: USER_C_PRO.storageStatePath });
	test.afterEach(cleanUp);

	test('the coach reads each adjustment, newest first, and cannot change one', async ({ page }) => {
		await seed();
		await seedAdjustment({ workoutId: easyId, day: 2, key: 'e2e-older', trigger: 'missed_days', reverted: true, createdDaysAgo: 2 });
		const newest = await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-newest', trigger: 'missed_session' });

		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('coach-adjust-card');
		await expect(card).toHaveAttribute('data-state', 'list', { timeout: 10_000 });
		await expect(card).toContainText('Changes this plan made to itself');
		const items = card.getByTestId('coach-adjust-item');
		await expect(items).toHaveCount(2);
		await expect(items.nth(0).getByTestId('coach-adjust-why')).toHaveText(
			'A key session was missed, so it moved to an easy day.',
		);
		await expect(items.nth(0).getByTestId('coach-adjust-line')).toHaveCount(1);
		await expect(items.nth(0).getByTestId('coach-adjust-line')).toContainText('becomes');
		await expect(items.nth(0).getByTestId('coach-adjust-reverted')).toHaveCount(0);
		await expect(items.nth(1).getByTestId('coach-adjust-why')).toHaveText(
			'Several days in a row were missed, so the first sessions back are easier.',
		);
		await expect(items.nth(1).getByTestId('coach-adjust-reverted')).toHaveText(
			'Your athlete kept the original week.',
		);

		// Read only: no control on the card, and neither the runner's card nor
		// its Keep the original week is on the coach's page.
		await expect(card.getByRole('button')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-card')).toHaveCount(0);
		await expect(page.getByTestId('plan-adjust-keep')).toHaveCount(0);
		const rows = await readRows(
			'the newest adjustment',
			admin.from('plan_adjustments').select('id, reverted_at').eq('plan_id', planId).eq('id', newest),
		);
		expect(rows).toEqual([{ id: newest, reverted_at: null }]);
	});

	test('a week put back whole, in part or not at all each say which', async ({ page }) => {
		await seed();
		const both = { workoutId: easyId, alsoWorkoutId: tempoId, day: 4, trigger: 'missed_days', reverted: true } as const;
		await seedAdjustment({ ...both, key: 'e2e-whole', restoredCount: 2, createdDaysAgo: 1 });
		await seedAdjustment({ ...both, key: 'e2e-part', restoredCount: 1, createdDaysAgo: 2 });
		await seedAdjustment({ ...both, key: 'e2e-none', restoredCount: 0, createdDaysAgo: 3 });

		await page.goto(`/plans/${planId}`);
		const said = page.getByTestId('coach-adjust-card').getByTestId('coach-adjust-reverted');
		await expect(said).toHaveText(
			[
				'Your athlete kept the original week.',
				'Your athlete put back 1 of 2 runs. The others are done, skipped, changed or in the past.',
				'Your athlete asked for the original week back, but those runs were done, skipped, changed or in the past.',
			],
			{ timeout: 10_000 },
		);
	});

	test('the notice that a week was put back opens the plan and its card', async ({ page }) => {
		await seed();
		await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-notice', trigger: 'missed_session', reverted: true, restoredCount: 1 });
		const { error } = await admin
			.from('notifications')
			.insert({ user_id: USER_C_PRO.id, actor_id: USER_B.id, kind: 'plan_adjustment_reverted', plan_id: planId });
		expect(error).toBeNull();

		await page.goto('/notifications');
		await page.getByText('chose to keep the original week on a plan you assigned').first().click();
		await expect(page).toHaveURL(new RegExp(`/plans/${planId}`));
		await expect(page.getByTestId('coach-adjust-reverted')).toHaveText('Your athlete kept the original week.', {
			timeout: 10_000,
		});
	});

	test('a plan that has not changed itself says so', async ({ page }) => {
		await seed();
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('coach-adjust-card');
		await expect(card).toHaveAttribute('data-state', 'none', { timeout: 10_000 });
		await expect(card.getByTestId('coach-adjust-none')).toHaveText('This plan has not changed itself.');
	});

	test('a failed read offers Try again and never says there are no changes', async ({ page, mockRoute }) => {
		await seed();
		await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-after-retry', trigger: 'missed_session' });
		let fail = true;
		await mockRoute(page, '**/rest/v1/plan_adjustments*', async (route) => {
			if (fail) await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
			else await route.continue();
		});

		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('coach-adjust-card');
		await expect(card).toHaveAttribute('data-state', 'failed', { timeout: 10_000 });
		await expect(card.getByTestId('coach-adjust-failed')).toContainText("Couldn't check this plan for changes.");
		await expect(card.getByTestId('coach-adjust-none')).toHaveCount(0);

		fail = false;
		await card.getByRole('button', { name: 'Try again' }).click();
		await expect(card).toHaveAttribute('data-state', 'list');
		await expect(card.getByTestId('coach-adjust-item')).toHaveCount(1);
	});

	test('a plan the runner made for themselves shows the coach no such card', async ({ page }) => {
		await seed({ assigned: false });
		await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-own-plan', trigger: 'missed_session' });
		await page.goto(`/plans/${planId}`);
		await expect(page.getByRole('heading', { level: 1 })).toContainText('e2e coach sees changes', { timeout: 10_000 });
		await expect(page.getByTestId('coach-adjust-card')).toHaveCount(0);
	});
});

test.describe('runner: told the coach can see the change', () => {
	test.use({ storageState: USER_B.storageStatePath });
	test.afterEach(cleanUp);

	test('the card on a coach-assigned plan says the coach is told and can see it', async ({ page }) => {
		await seed();
		await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-runner-told', trigger: 'missed_session' });
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-adjust-card');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-adjust-coach-told')).toHaveText(
			'Your coach is told about this change and can see it.',
		);
		await expect(page.getByTestId('coach-adjust-card')).toHaveCount(0);
	});

	test('with the coaching link ended the card does not say it', async ({ page }) => {
		await seed();
		await seedAdjustment({ workoutId: tempoId, day: 4, key: 'e2e-runner-untold', trigger: 'missed_session' });
		await admin.from('coach_athletes').update({ status: 'ended', ended_at: new Date().toISOString() }).eq('id', linkId);
		const linkRead = page.waitForResponse(
			(r) => r.url().includes('/rest/v1/coach_athletes') && r.url().includes(`coach_id=eq.${USER_C_PRO.id}`) && r.ok(),
		);
		await page.goto(`/plans/${planId}`);
		await expect(page.getByTestId('plan-adjust-card')).toBeVisible({ timeout: 10_000 });
		expect(await (await linkRead).json()).toEqual([]);
		await expect(page.getByTestId('plan-adjust-coach-told')).toHaveCount(0);
	});
});
