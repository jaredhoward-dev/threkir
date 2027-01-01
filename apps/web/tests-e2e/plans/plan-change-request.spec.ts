import type { BrowserContext, Page, Route } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { callAsApp, connectApp } from '../fixtures/connected-app';
import type { MockRoute } from '../fixtures/mock-route';
import { browserDate, noonOnBrowserDay } from '../fixtures/dates';
import { readRow, readRows } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun } from '../fixtures/simulate';
import { USER_B, USER_C_PRO } from '../fixtures/users';

/**
 * Changes to a coach-assigned plan go to the coach for approval (issue #1215
 * Phase 2, decisions § 2382).
 *
 * USER_B (alex) is the athlete and owns the plan; USER_C_PRO (morgan) is the
 * coach who assigned it, with an active link. The athlete sends an AI-proposed
 * edit (the plan-edit endpoint mocked, as in ai-plan-edit.spec.ts) to the
 * coach instead of applying it; the coach approves some of its lines from the
 * plan page or declines from the DM thread; the athlete can withdraw or apply
 * it themselves. Every write is read back from the database.
 *
 * The last group sends its requests as a connected app does, through
 * mcp_draft_* and mcp_save_plan_change with that app's own token, so the
 * fingerprint an approval compares is the database's (decisions § 3543), and
 * the coach reads the load warnings the draft answered (§ 3662).
 */

const admin = getAdminClient();
let planId: string;
let easyId: string;
let tempoId: string;
let linkId: string;

async function seed(): Promise<void> {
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
		invite_token: `e2e-plan-change-${linkId}`,
		accepted_at: new Date().toISOString(),
	});
	expect(linkErr).toBeNull();
	const { error: planErr } = await admin.from('training_plans').insert({
		id: planId,
		user_id: USER_B.id,
		name: 'e2e coach review',
		goal_event: 'distance_half',
		goal_distance_m: 21097,
		start_date: browserDate(0),
		end_date: browserDate(13),
		status: 'active',
		days_per_week: 4,
		assigned_by_coach_id: USER_C_PRO.id,
	});
	expect(planErr).toBeNull();
	await admin.from('plan_weeks').insert([
		{ id: week0, plan_id: planId, week_index: 0, phase: 'build', target_volume_m: 32_000 },
	]);
	await admin.from('plan_workouts').insert([
		{ id: easyId, week_id: week0, scheduled_date: browserDate(1), kind: 'easy', target_distance_m: 8_000 },
		{ id: tempoId, week_id: week0, scheduled_date: browserDate(3), kind: 'tempo', target_distance_m: 8_000 },
	]);
}

async function cleanUp(): Promise<void> {
	await admin.from('training_plans').delete().eq('id', planId);
	await admin.from('coach_athletes').delete().eq('id', linkId);
}

/// A pending request moving the easy run a day later and easing the tempo's
/// distance, filed the way propose_plan_change files one.
async function seedRequest(): Promise<string> {
	const id = crypto.randomUUID();
	const { error } = await admin.from('plan_change_requests').insert({
		id,
		plan_id: planId,
		athlete_id: USER_B.id,
		coach_id: USER_C_PRO.id,
		include_following: false,
		workouts: [
			{ id: easyId, scheduled_date: browserDate(2) },
			{ id: tempoId, target_distance_m: 7_000 },
		],
		weeks: [],
	});
	expect(error).toBeNull();
	return id;
}

/// A pending request naming the seeded tempo day a race, or a stale one when
/// its fingerprint is not the plan's.
async function seedRaceRequest(): Promise<string> {
	const id = crypto.randomUUID();
	const day = { scheduled_date: browserDate(3), target_duration_seconds: null, race_name: null, race_priority: null, skipped_at: null };
	const { error } = await admin.from('plan_change_requests').insert({
		id,
		plan_id: planId,
		athlete_id: USER_B.id,
		coach_id: USER_C_PRO.id,
		race: {
			operation: { op: 'add_race', date: browserDate(3), name: 'Harbour 5K', distance_m: 5000, priority: 'C' },
			changes: [
				{
					id: tempoId,
					before: { ...day, kind: 'tempo', target_distance_m: 8_000 },
					after: { ...day, kind: 'race', target_distance_m: 5_000, race_name: 'Harbour 5K', race_priority: 'C' },
				},
			],
			goal: null,
			fingerprint: 'not the plan as it is',
		},
	});
	expect(error).toBeNull();
	return id;
}

async function readWorkout(id: string) {
	return readRow(
		'plan workout',
		admin.from('plan_workouts').select('scheduled_date, target_distance_m').eq('id', id).single(),
	);
}

async function readRequest(id: string) {
	return readRow(
		'plan change request',
		admin.from('plan_change_requests').select('status, edited_by_coach, coach_note, workouts').eq('id', id).single(),
	);
}

test.describe('athlete — send a change to the coach', () => {
	test.use({ storageState: USER_B.storageStatePath });
	test.beforeEach(seed);
	test.afterEach(cleanUp);

	async function suggest(page: Page, mockRoute: MockRoute) {
		await mockRoute(page, '**/api/coach/plan-edit', async (route) => {
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					ops: [{ op: 'move_workout', workoutId: easyId, date: browserDate(2) }],
					dropped: 0,
					notes: [],
					today: browserDate(0),
				}),
			});
		});
		await page.goto(`/plans/${planId}`);
		await expect(page.getByRole('heading', { level: 1, name: 'e2e coach review' })).toBeVisible({
			timeout: 10_000,
		});
		await page.getByRole('button', { name: 'Adjust plan' }).click();
		await page.getByTestId('adjust-plan-dialog').getByRole('button', { name: 'Adjust with AI' }).click();
		const box = page.getByTestId('ai-adjust');
		await box.getByRole('textbox', { name: 'Adjust with AI' }).fill('move my easy run a day later');
		await box.getByRole('button', { name: 'Suggest changes' }).click();
		await expect(box).toContainText('Suggested changes', { timeout: 10_000 });
		return box;
	}

	test('the change goes to the coach and the plan is left as it was', async ({ page, mockRoute }) => {
		const box = await suggest(page, mockRoute);
		await expect(box.getByTestId('ai-adjust-coach-hint')).toBeVisible();
		await expect(box.getByRole('button', { name: 'Apply anyway' })).toBeVisible();
		await box.getByTestId('ai-adjust-send').click();
		await expect(page.getByTestId('ai-adjust-sent')).toBeVisible({ timeout: 10_000 });

		const rows = await readRows(
			'plan change requests on the plan',
			admin.from('plan_change_requests').select('status, coach_id, workouts').eq('plan_id', planId),
		);
		expect(rows).toHaveLength(1);
		expect(rows[0].status).toBe('pending');
		expect(rows[0].coach_id).toBe(USER_C_PRO.id);
		expect(rows[0].workouts).toEqual([{ id: easyId, scheduled_date: browserDate(2) }]);
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(1));
		const notices = await readRows(
			'coach notifications',
			admin
				.from('notifications')
				.select('kind')
				.eq('user_id', USER_C_PRO.id)
				.eq('plan_id', planId)
				.eq('kind', 'plan_change_request'),
		);
		expect(notices).toHaveLength(1);
	});

	test('with the coaching link ended, there is nobody to send it to', async ({ page, mockRoute }) => {
		await admin.from('coach_athletes').update({ status: 'ended', ended_at: new Date().toISOString() }).eq('id', linkId);
		const box = await suggest(page, mockRoute);
		await expect(box.getByRole('button', { name: 'Apply AI-suggested changes' })).toBeVisible();
		await expect(box.getByTestId('ai-adjust-send')).toHaveCount(0);
	});

	test('with the coach unread, the change is not offered as a plain apply', async ({ page, mockRoute }) => {
		let fail = true;
		await mockRoute(page, '**/rest/v1/training_plans*', async (route) => {
			const url = route.request().url();
			if (!fail || !url.includes('select=assigned_by_coach_id')) return route.fallback();
			await route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ message: 'simulated training_plans failure' }),
			});
		});
		const box = await suggest(page, mockRoute);
		const note = box.getByTestId('ai-adjust-coach-unread');
		await expect(note).toBeVisible({ timeout: 10_000 });
		await expect(box.getByRole('button', { name: 'Apply AI-suggested changes' })).toHaveCount(0);
		await expect(box.getByRole('button', { name: 'Apply anyway' })).toBeVisible();

		fail = false;
		await note.getByRole('button').click();
		await expect(box.getByTestId('ai-adjust-send')).toBeVisible({ timeout: 10_000 });
		await expect(note).toHaveCount(0);
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(1));
	});

	test('the athlete withdraws a pending request from the conversation', async ({ page }) => {
		const id = await seedRequest();
		await page.goto(`/messages/${USER_C_PRO.id}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card).toContainText('Waiting for your coach to answer', { timeout: 10_000 });
		await card.getByTestId('plan-change-withdraw').click();
		await page.getByTestId('plan-change-withdraw-confirm').getByRole('button', { name: 'Withdraw' }).click();
		await expect.poll(async () => (await readRequest(id)).status).toBe('withdrawn');
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(1));
		await expect(card.getByTestId('plan-change-status')).toBeFocused();
	});

	test('the athlete applies a pending request themselves', async ({ page }) => {
		const id = await seedRequest();
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-change-request');
		await card.getByTestId('plan-change-apply-myself').click({ timeout: 10_000 });
		await expect.poll(async () => (await readRequest(id)).status).toBe('overridden');
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(2));
		expect(Number((await readWorkout(tempoId)).target_distance_m)).toBe(7_000);
		await expect(card.getByTestId('plan-change-status')).toBeFocused();
	});
});

test.describe('coach — approve or decline', () => {
	test.use({ storageState: USER_C_PRO.storageStatePath });
	test.beforeEach(seed);
	test.afterEach(cleanUp);

	test('the coach approves one line of two from the plan page', async ({ page }) => {
		const id = await seedRequest();
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card).toContainText('Your athlete is waiting for your answer', { timeout: 10_000 });
		const toggles = card.getByTestId('plan-change-line-toggle');
		await expect(toggles).toHaveCount(2);
		// Lines sort by their current day: the easy run first, the tempo second.
		await toggles.nth(1).uncheck();
		await card.getByRole('button', { name: 'Approve selected' }).click();

		await expect.poll(async () => (await readRequest(id)).status).toBe('approved');
		const req = await readRequest(id);
		expect(req.edited_by_coach).toBe(true);
		expect(req.workouts).toEqual([{ id: easyId, scheduled_date: browserDate(2) }]);
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(2));
		expect(Number((await readWorkout(tempoId)).target_distance_m)).toBe(8_000);
	});

	test('a race the plan has moved on from is shown in words, not applied, and can be declined', async ({ page }) => {
		const id = await seedRaceRequest();
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card.getByTestId('plan-change-race')).toContainText('Harbour 5K', { timeout: 10_000 });
		await expect(card.getByTestId('plan-change-line-toggle')).toHaveCount(0);
		await expect(card.getByTestId('plan-change-unchecked')).toContainText("Couldn't check the training load");
		await expect(card.getByTestId('plan-change-warnings')).toHaveCount(0);
		await card.getByTestId('plan-change-approve').click();
		await expect(page.getByText('The plan has changed since this was sent')).toBeVisible({ timeout: 10_000 });
		expect((await readRequest(id)).status).toBe('pending');
		expect(Number((await readWorkout(tempoId)).target_distance_m)).toBe(8_000);
		await card.getByTestId('plan-change-decline').click();
		await expect.poll(async () => (await readRequest(id)).status).toBe('declined');
	});

	test('the coach can answer while the load check runs, and a late retry does not undo the answer', async ({ page, mockRoute }) => {
		const id = await seedRequest();
		const held: Route[] = [];
		await mockRoute(page, '**/rest/v1/rpc/plan_change_request_warnings', (route) => {
			held.push(route);
		});
		await page.goto(`/plans/${planId}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card.getByTestId('plan-change-checking')).toBeVisible({ timeout: 10_000 });
		await expect(card.getByTestId('plan-change-approve')).toBeEnabled();
		await expect(card.getByTestId('plan-change-decline')).toBeEnabled();

		await expect.poll(() => held.length).toBe(1);
		await held[0].abort();
		await expect(card.getByRole('status').getByTestId('plan-change-unchecked')).toBeVisible();
		await card.getByTestId('plan-change-recheck').click();
		await expect(card.getByTestId('plan-change-recheck')).toHaveAttribute('aria-disabled', 'true');
		// Playwright waits for an aria-disabled button, so the press is dispatched.
		await card.getByTestId('plan-change-recheck').dispatchEvent('click');
		await card.getByTestId('plan-change-decline').click();
		await expect(card.getByTestId('plan-change-status')).toHaveText('Declined by the coach', { timeout: 10_000 });
		expect(held).toHaveLength(2);
		await held[1].abort();
		await expect(card.getByTestId('plan-change-status')).toHaveText('Declined by the coach');
		await expect(card.getByTestId('plan-change-unchecked')).toHaveCount(0);
		expect((await readRequest(id)).status).toBe('declined');
	});

	test('the coach declines from the conversation with a note', async ({ page }) => {
		const id = await seedRequest();
		await page.goto(`/messages/${USER_B.id}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card).toBeVisible({ timeout: 10_000 });
		await card.getByTestId('plan-change-note-input').fill('Keep the tempo this week.');
		await card.getByTestId('plan-change-decline').click();

		await expect.poll(async () => (await readRequest(id)).status).toBe('declined');
		expect((await readRequest(id)).coach_note).toBe('Keep the tempo this week.');
		expect((await readWorkout(easyId)).scheduled_date).toBe(browserDate(1));
		await expect(page.getByTestId('plan-change-request')).toContainText('Declined by the coach');
		await expect(card.getByTestId('plan-change-status')).toBeFocused();
	});
});

test.describe('coach — approve what a connected app sent', () => {
	test.describe.configure({ mode: 'serial', timeout: 120_000 });

	interface Draft {
		draft_id: string | null;
		verdict: string;
		reasons: { code: string }[];
	}

	let athlete: SagaUser;
	let coach: SagaUser;
	let token: string;
	let appPlan: string;
	let ctx: BrowserContext;
	/// Workout ids by the day of the plan they start on.
	let byDay: Record<number, string>;

	test.beforeAll(async ({ browser }, testInfo) => {
		[athlete, coach] = await createSagaUsers(2, {
			displayNames: ['Request Athlete', 'Request Coach'],
			baseURL: testInfo.project.use.baseURL,
		});
		const { error } = await admin.from('coach_athletes').insert({
			coach_id: coach.id,
			athlete_id: athlete.id,
			status: 'active',
			invite_token: `e2e-plan-change-${crypto.randomUUID()}`,
			accepted_at: new Date().toISOString(),
		});
		expect(error).toBeNull();
		// Four weeks at 40 km, so the check has a base to grade against.
		for (const week of [0, 1, 2, 3]) {
			for (const day of [1, 3]) {
				await insertRun({
					user_id: athlete.id,
					started_at: noonOnBrowserDay(-(7 * week + day)),
					duration_s: 7_200,
					distance_m: 20_000,
				});
			}
		}
		token = await connectApp(browser, { storageStatePath: athlete.storageStatePath, appName: 'Plan helper' });
	});

	test.afterAll(async () => {
		const made = [athlete, coach].filter(Boolean);
		if (made.length === 0) return;
		await admin.from('coach_athletes').delete().eq('athlete_id', athlete.id);
		await deleteSagaUsers(made);
	});

	test.beforeEach(async ({ browser }) => {
		appPlan = crypto.randomUUID();
		const weeks = [0, 1, 2].map(() => crypto.randomUUID());
		const { error: planErr } = await admin.from('training_plans').insert({
			id: appPlan,
			user_id: athlete.id,
			name: 'e2e app request',
			goal_event: 'distance_10k',
			goal_distance_m: 10_000,
			goal_time_seconds: 3_000,
			vdot: 40,
			start_date: browserDate(0),
			end_date: browserDate(20),
			status: 'active',
			days_per_week: 4,
			assigned_by_coach_id: coach.id,
		});
		expect(planErr).toBeNull();
		const { error: weekErr } = await admin.from('plan_weeks').insert([
			{ id: weeks[0], plan_id: appPlan, week_index: 0, phase: 'build', target_volume_m: 40_000 },
			{ id: weeks[1], plan_id: appPlan, week_index: 1, phase: 'build', target_volume_m: 36_000 },
			{ id: weeks[2], plan_id: appPlan, week_index: 2, phase: 'race', target_volume_m: 18_000 },
		]);
		expect(weekErr).toBeNull();
		byDay = {};
		const rows = (
			[
				[2, 'easy', 14_000, 360],
				[3, 'tempo', 10_000, 300],
				[4, 'easy', 8_000, 360],
				[6, 'easy', 8_000, 360],
				[7, 'long', 16_000, null],
				[9, 'easy', 10_000, 360],
				[12, 'easy', 10_000, 360],
				[15, 'easy', 8_000, 360],
				[20, 'race', 10_000, 300],
			] as const
		).map(([day, kind, metres, pace]) => ({
			id: (byDay[day] = crypto.randomUUID()),
			week_id: weeks[Math.floor(day / 7)],
			scheduled_date: browserDate(day),
			kind,
			target_distance_m: metres,
			target_pace_sec_per_km: pace,
		}));
		const { error: rowErr } = await admin.from('plan_workouts').insert(rows);
		expect(rowErr).toBeNull();
		ctx = await browser.newContext({ storageState: coach.storageStatePath });
		await acceptCookieConsent(ctx);
	});

	test.afterEach(async () => {
		await ctx.close();
		await admin.from('training_plans').delete().eq('id', appPlan);
	});

	/// Drafts a change and saves it as the runner's app does after their yes.
	/// Answers the codes of the warnings the runner was shown.
	async function send(draftWith: 'mcp_draft_race_change' | 'mcp_draft_plan_change', change: Record<string, unknown>) {
		const drafted = await callAsApp<Draft>(token, draftWith, { ...change, p_plan_id: appPlan });
		expect(drafted.status, `the draft is taken (${JSON.stringify(drafted.body)})`).toBe(200);
		expect(drafted.body.draft_id).toBeTruthy();
		const saved = await callAsApp<{ outcome: string }>(token, 'mcp_save_plan_change', {
			p_draft_id: drafted.body.draft_id,
			p_confirmed: true,
		});
		expect(saved.status, `the save is taken (${JSON.stringify(saved.body)})`).toBe(200);
		expect(saved.body.outcome).toBe('sent_to_coach');
		return drafted.body.reasons.map((r) => r.code);
	}

	async function openCard() {
		const page = await ctx.newPage();
		await page.goto(`/plans/${appPlan}`);
		const card = page.getByTestId('plan-change-request');
		await expect(card).toContainText('Your athlete is waiting for your answer', { timeout: 10_000 });
		return card;
	}

	const requestStatus = async () =>
		(
			await readRow(
				'plan change request',
				admin.from('plan_change_requests').select('status').eq('plan_id', appPlan).single(),
			)
		).status;

	const workout = (day: number) =>
		readRow(
			'plan workout',
			admin
				.from('plan_workouts')
				.select('scheduled_date, kind, target_distance_m, target_pace_sec_per_km, race_name, race_priority')
				.eq('id', byDay[day])
				.single(),
		);

	/// The day of the month a warning names, whatever order the locale writes it in.
	const dayOfMonth = (day: number) => `\\b${Number(browserDate(day).slice(8))}\\b`;

	test('an approved goal time sets the goal and re-paces the workouts to come, with nothing to warn of', async () => {
		expect(await send('mcp_draft_race_change', { p_change: { op: 'set_goal_time', goal_time_s: 2_700 } })).toEqual([]);

		const card = await openCard();
		await expect(card.getByTestId('plan-change-race').first()).toContainText('45:00');
		await expect(card.getByTestId('plan-change-checking')).toHaveCount(0);
		await expect(card.getByTestId('plan-change-warnings')).toHaveCount(0);
		await expect(card.getByTestId('plan-change-unchecked')).toHaveCount(0);
		await card.getByTestId('plan-change-approve').click();
		await expect(card.getByTestId('plan-change-status')).toHaveText('Approved by the coach and applied', { timeout: 10_000 });

		expect(await requestStatus()).toBe('approved');
		const plan = await readRow(
			'training plan',
			admin.from('training_plans').select('goal_time_seconds').eq('id', appPlan).single(),
		);
		expect(plan.goal_time_seconds).toBe(2_700);
		expect((await workout(3)).target_pace_sec_per_km).toBe(270);
		expect((await workout(9)).target_pace_sec_per_km).toBe(324);
	});

	test('an approved race goes into the plan, after the coach reads the warnings the runner agreed to', async () => {
		const codes = await send('mcp_draft_race_change', {
			p_change: { op: 'add_race', date: browserDate(4), name: 'Harbour 25K', distance_m: 25_000, priority: 'C' },
		});
		expect(codes).toEqual(['race_week_load', 'hard_days_adjacent']);

		const card = await openCard();
		await expect(card.getByTestId('plan-change-race')).toContainText('Harbour 25K');
		await expect(card.getByTestId('plan-change-warnings')).toContainText('Warnings if you approve all of this:');
		const warnings = card.getByTestId('plan-change-warnings').getByRole('listitem');
		await expect(warnings).toHaveCount(2);
		await expect(warnings.nth(0)).toContainText('With this race, the week from');
		await expect(warnings.nth(0)).toHaveText(new RegExp(dayOfMonth(0)));
		await expect(warnings.nth(1)).toContainText('Two hard sessions would land on back-to-back days');
		await expect(warnings.nth(1)).toHaveText(new RegExp(`${dayOfMonth(3)}.*${dayOfMonth(4)}`));
		await card.getByTestId('plan-change-approve').click();
		await expect(card.getByTestId('plan-change-status')).toHaveText('Approved by the coach and applied', { timeout: 10_000 });
		await expect(card.getByTestId('plan-change-warnings')).toHaveCount(0);

		expect(await requestStatus()).toBe('approved');
		const race = await workout(4);
		expect(race).toMatchObject({ scheduled_date: browserDate(4), kind: 'race', race_name: 'Harbour 25K', race_priority: 'C' });
		expect(Number(race.target_distance_m)).toBe(25_000);
		expect((await workout(3)).kind).toBe('tempo');
	});

	test('ordinary workouts carry the same warnings, and an approval still applies them', async () => {
		const codes = await send('mcp_draft_plan_change', {
			p_operations: [{ op: 'move', workout_id: byDay[3], date: browserDate(6) }],
		});
		expect(codes).toEqual(['hard_days_adjacent']);

		const card = await openCard();
		await expect(card.getByTestId('plan-change-line-toggle')).toHaveCount(2);
		const warnings = card.getByTestId('plan-change-warnings').getByRole('listitem');
		await expect(warnings).toHaveCount(1);
		await expect(warnings).toHaveText(new RegExp(`${dayOfMonth(6)}.*${dayOfMonth(7)}`));
		await card.getByTestId('plan-change-approve').click();
		await expect(card.getByTestId('plan-change-status')).toHaveText('Approved by the coach and applied', { timeout: 10_000 });

		expect(await requestStatus()).toBe('approved');
		expect((await workout(3)).scheduled_date).toBe(browserDate(6));
		expect((await workout(6)).scheduled_date).toBe(browserDate(3));
	});
});
