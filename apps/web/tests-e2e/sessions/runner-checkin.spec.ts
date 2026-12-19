import type { Browser } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { pressDone } from '../fixtures/session-runner';
import { readRow, readRows } from '../fixtures/db-read';

/**
 * Pre-session check-in (issue #1656). A plan with a check-in question asks a
 * consenting runner for a 0-10 score before the runner opens, shows last
 * time's score, and logs the answer as `metadata.session_checkin`. A runner
 * without health-data consent is never asked and nothing is stored, because
 * the score is self-reported health data.
 *
 * Saga users, not the seeded ones: each needs its own consent state.
 *
 * The same two runs pin `metadata.session_discipline` (decisions § 3047): the
 * plan's discipline is copied onto the logged workout, and a plan without one
 * logs no key, so the calorie estimate charges it the session default.
 */

type WorkoutRow = { id: string; metadata: Record<string, unknown> };

const LABEL = 'How does your back feel? 0 = fine, 10 = worst';

let users: SagaUser[] = [];
let consenting: SagaUser;
let withheld: SagaUser;

test.beforeAll(async () => {
	users = await createSagaUsers(1, {
		displayNames: ['Saga Checkin Consent'],
		healthConsent: true
	});
	users.push(...(await createSagaUsers(1, { displayNames: ['Saga Checkin Withheld'] })));
	[consenting, withheld] = users;
});

test.afterAll(async () => {
	if (users.length > 0) await deleteSagaUsers(users);
});

async function seedPlan(
	authorId: string,
	discipline: string | null = 'Mobility'
): Promise<{ id: string; title: string }> {
	const admin = getAdminClient();
	const title = `e2e-checkin ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
	const { data, error } = await admin
		.from('session_plans')
		.insert({
			author_id: authorId,
			title,
			discipline,
			wait_between_steps: false,
			checkin_label: LABEL
		})
		.select('id')
		.single();
	if (error) throw error;
	const id = data!.id as string;
	const { error: itemsError } = await admin.from('session_plan_items').insert([
		{ plan_id: id, position: 0, movement_name: 'Cat cow', kind: 'reps', reps: 5 }
	]);
	if (itemsError) throw itemsError;
	return { id, title };
}

async function openPlan(browser: Browser, baseURL: string | undefined, user: SagaUser, planId: string) {
	const context = await browser.newContext({ baseURL, storageState: user.storageStatePath });
	const page = await context.newPage();
	await page.goto(`/sessions/${planId}`);
	return { context, page };
}

async function loggedWorkout(userId: string, planId: string): Promise<WorkoutRow> {
	const admin = getAdminClient();
	let workout: WorkoutRow | undefined;
	await expect
		.poll(
			async () => {
				const rows = await readRows(
					'gym_workouts by user',
					admin
						.from('gym_workouts')
						.select('id, metadata')
						.eq('user_id', userId)
						.order('started_at', { ascending: false })
				);
				workout = (rows as WorkoutRow[]).find(
					(w) => w.metadata?.session_plan_id === planId
				);
				return !!workout;
			},
			{ timeout: 10_000 }
		)
		.toBe(true);
	return workout!;
}

test('a consenting runner is asked, sees last time, and the score is logged', async ({
	browser,
	baseURL
}) => {
	const plan = await seedPlan(consenting.id);
	const admin = getAdminClient();
	const { error: priorError } = await admin.from('gym_workouts').insert({
		user_id: consenting.id,
		title: plan.title,
		started_at: new Date(Date.now() - 86_400_000).toISOString(),
		metadata: { session_plan_id: plan.id, session_checkin: { label: LABEL, score: 6 } }
	});
	if (priorError) throw priorError;

	const { context, page } = await openPlan(browser, baseURL, consenting, plan.id);
	try {
		await expect(page.getByRole('heading', { name: plan.title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();

		const prompt = page.getByTestId('session-checkin');
		await expect(prompt).toBeVisible();
		await expect(prompt).toContainText(LABEL);
		await expect(prompt.getByTestId('session-checkin-last')).toHaveText('Last time: 6');
		await expect(prompt.getByTestId('session-checkin-start')).toBeDisabled();

		await prompt.getByLabel('3 out of 10').check();
		await prompt.getByTestId('session-checkin-start').click();

		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		await pressDone(runner);
		await expect(runner).toBeHidden({ timeout: 10_000 });
		await expect(page.getByText('Session saved.')).toBeVisible({ timeout: 10_000 });

		const logged = await readRow(
			'the newest gym workout of this plan',
			admin
				.from('gym_workouts')
				.select('id, metadata, started_at')
				.eq('user_id', consenting.id)
				.eq('metadata->>session_plan_id', plan.id)
				.order('started_at', { ascending: false })
				.limit(1)
				.single()
		);
		expect((logged as WorkoutRow).metadata.session_checkin).toEqual({ label: LABEL, score: 3 });
		expect((logged as WorkoutRow).metadata.session_discipline).toBe('Mobility');
	} finally {
		await context.close();
	}
});

test('a runner without health-data consent is never asked and nothing is stored', async ({
	browser,
	baseURL
}) => {
	const plan = await seedPlan(withheld.id, null);
	const { context, page } = await openPlan(browser, baseURL, withheld, plan.id);
	try {
		await expect(page.getByRole('heading', { name: plan.title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();

		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		await expect(page.getByTestId('session-checkin')).toHaveCount(0);
		await pressDone(runner);
		await expect(runner).toBeHidden({ timeout: 10_000 });

		const workout = await loggedWorkout(withheld.id, plan.id);
		expect(workout.metadata).not.toHaveProperty('session_checkin');
		expect(workout.metadata).not.toHaveProperty('session_discipline');
	} finally {
		await context.close();
	}
});
