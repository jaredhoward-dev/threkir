import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { browserDate, browserDayStart } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { openRouteActions } from '../fixtures/route-actions';
import {
	clearNotifications,
	deleteRoute,
	deleteRun,
	insertKudos,
	insertRoute,
	insertRun,
} from '../fixtures/simulate';
import { USER_A, USER_B, USER_C_PRO } from '../fixtures/users';
import { pressStep } from '../fixtures/gym_runner';

/**
 * Moving between two addresses of one route (decisions § 3428). SvelteKit
 * keeps the page component mounted when only its parameter changes, so a page
 * that loads on mount showed the previous item under the new address. Here
 * that would mean another run's details, sets logged on another routine, or a
 * donor's message sent to another cause (§ 3443), or a shared page whose view is
 * never counted (§ 3455).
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

async function seedRoute(name: string): Promise<string> {
	return insertRoute({
		user_id: USER_A.id,
		name,
		waypoints: [
			{ lat: 37.5407, lng: -77.436, elevation_m: 50 },
			{ lat: 37.5507, lng: -77.436, elevation_m: 60 },
		],
		distance_m: 1112,
	});
}

async function seedPlanWorkout(
	planId: string,
	name: string,
	kind: 'tempo' | 'long',
): Promise<string> {
	const admin = getAdminClient();
	const weekId = crypto.randomUUID();
	const workoutId = crypto.randomUUID();
	const plan = await admin.from('training_plans').insert({
		id: planId,
		user_id: USER_A.id,
		name,
		goal_event: 'distance_half',
		goal_distance_m: 21_097,
		start_date: browserDate(0),
		end_date: browserDate(30),
		status: 'completed',
		days_per_week: 4,
	});
	if (plan.error) throw plan.error;
	const week = await admin
		.from('plan_weeks')
		.insert({ id: weekId, plan_id: planId, week_index: 0, phase: 'build', target_volume_m: 30_000 });
	if (week.error) throw week.error;
	const workout = await admin.from('plan_workouts').insert({
		id: workoutId,
		week_id: weekId,
		scheduled_date: browserDate(1),
		kind,
		target_distance_m: 10_000,
	});
	if (workout.error) throw workout.error;
	return workoutId;
}

async function seedFundraiser(title: string, runId: string): Promise<string> {
	const { data, error } = await getAdminClient()
		.from('fundraisers')
		.insert({
			owner_user_id: USER_A.id,
			run_id: runId,
			charity_name: 'Test Charity',
			title,
			goal_cents: 10_000,
			currency: 'usd',
			status: 'open',
		})
		.select('id')
		.single();
	if (error || !data) throw error ?? new Error('seed fundraiser failed');
	return data.id as string;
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
			await pressStep(page, 'complete');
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

	test('a route keeps its draft through its own query and hash, and another route opens clean', async ({
		page,
	}) => {
		const stamp = Date.now();
		const names = [`E2E Sibling Route A ${stamp}`, `E2E Sibling Route B ${stamp}`];
		const ids: string[] = [];
		const heading = (name: string) => page.getByRole('heading', { name, level: 1 });
		try {
			for (const name of names) ids.push(await seedRoute(name));
			await page.goto(`/routes/${ids[0]}`);
			await expect(heading(names[0])).toBeVisible({ timeout: 15_000 });
			await page.getByTestId('route-edit-details').click();
			const draft = page.locator('#route-name-input');
			await draft.fill('Unsaved name');

			await followLink(page, `/routes/${ids[0]}?dir=reverse#segment-x`);
			await expect(page).toHaveURL(/dir=reverse#segment-x$/);
			await expect(draft).toHaveValue('Unsaved name');

			await followLink(page, `/routes/${ids[1]}`);
			await expect(heading(names[1])).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('route-details-form')).toHaveCount(0);

			await page.goBack();
			await expect(heading(names[0])).toBeVisible({ timeout: 15_000 });
		} finally {
			for (const id of ids) await deleteRoute(id);
		}
	});

	test('a delete that answers after its route was left does not move the next one', async ({
		page,
		mockRoute,
	}) => {
		const stamp = Date.now();
		const names = [`E2E Sibling Gone ${stamp}`, `E2E Sibling Kept ${stamp}`];
		const ids: string[] = [];
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		try {
			for (const name of names) ids.push(await seedRoute(name));
			await mockRoute(page, '**/rest/v1/routes?*', async (route) => {
				if (route.request().method() === 'DELETE') await held;
				return route.fallback();
			});
			await page.goto(`/routes/${ids[0]}`);
			await expect(page.getByRole('heading', { name: names[0], level: 1 })).toBeVisible({ timeout: 15_000 });
			await openRouteActions(page);
			await page.getByTestId('route-delete-btn').click();
			const asked = page.waitForRequest(
				(r) => r.method() === 'DELETE' && r.url().includes('/rest/v1/routes?'),
			);
			await page
				.getByTestId('route-delete-confirm-dialog')
				.getByRole('button', { name: 'Delete route' })
				.click();
			await asked;

			await followLink(page, `/routes/${ids[1]}`);
			await expect(page.getByRole('heading', { name: names[1], level: 1 })).toBeVisible({ timeout: 15_000 });
			release();
			await expect(page.locator('.toast').filter({ hasText: 'Route deleted' })).toBeVisible({
				timeout: 10_000,
			});
			await expect(page).toHaveURL(new RegExp(`/routes/${ids[1]}$`));
			await expect(page.getByRole('heading', { name: names[1], level: 1 })).toBeVisible();
		} finally {
			release();
			for (const id of ids) await deleteRoute(id);
		}
	});

	test('a link from one plan workout to another opens the other', async ({ page }) => {
		const stamp = Date.now();
		const plans = [crypto.randomUUID(), crypto.randomUUID()];
		const heading = (name: string) => page.getByRole('heading', { name, level: 1 });
		try {
			const tempo = await seedPlanWorkout(plans[0], `E2E Sibling Plan A ${stamp}`, 'tempo');
			const long = await seedPlanWorkout(plans[1], `E2E Sibling Plan B ${stamp}`, 'long');

			await page.goto(`/plans/${plans[0]}/workouts/${tempo}`);
			await expect(heading('Tempo')).toBeVisible({ timeout: 15_000 });
			await followLink(page, `/plans/${plans[1]}/workouts/${long}`);
			await expect(heading('Long run')).toBeVisible({ timeout: 15_000 });
			await page.goBack();
			await expect(heading('Tempo')).toBeVisible({ timeout: 15_000 });
		} finally {
			await getAdminClient().from('training_plans').delete().in('id', plans);
		}
	});
});

test.describe('two fundraisers', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('a donor’s amount and message stay behind, and so does a checkout still opening', async ({
		page,
		mockRoute,
	}) => {
		const admin = getAdminClient();
		const stamp = Date.now();
		const titles = [`E2E Sibling Cause A ${stamp}`, `E2E Sibling Cause B ${stamp}`];
		const ids: string[] = [];
		const runIds: string[] = [];
		const amount = page.getByTestId('donate-amount');
		const message = page.locator('.donate-form textarea');
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		let sentToCheckout = false;
		page.on('request', (r) => {
			if (r.url().includes('e2e-checkout')) sentToCheckout = true;
		});
		try {
			await admin.from('instructor_payout_accounts').upsert({
				user_id: USER_A.id,
				stripe_connect_account_id: `acct_e2e_sib_${USER_A.id.slice(0, 8)}`,
				charges_enabled: true,
				payouts_enabled: true,
				details_submitted: true,
				country: 'US',
				default_currency: 'usd',
			});
			for (const title of titles) {
				const runId = await insertRun({
					user_id: USER_A.id,
					duration_s: 1800,
					distance_m: 5000,
					is_public: true,
				});
				runIds.push(runId);
				ids.push(await seedFundraiser(title, runId));
			}
			await mockRoute(page, '**/functions/v1/donations-checkout', async (route) => {
				await held;
				await route.fulfill({
					status: 200,
					contentType: 'application/json',
					body: JSON.stringify({ url: '/help?e2e-checkout' }),
				});
			});

			await page.goto(`/fundraisers/${ids[0]}`);
			await expect(page.getByRole('heading', { name: titles[0] })).toBeVisible({ timeout: 15_000 });
			await page.getByTestId('donate-cta').click();
			await amount.fill('25');
			await message.fill('For the first cause');
			const asked = page.waitForRequest(
				(r) => r.method() === 'POST' && r.url().includes('/functions/v1/donations-checkout'),
			);
			await page.getByTestId('donate-submit').click();
			await asked;

			await followLink(page, `/fundraisers/${ids[1]}`);
			await expect(page.getByRole('heading', { name: titles[1] })).toBeVisible({ timeout: 15_000 });
			await expect(amount).toHaveCount(0);
			await page.getByTestId('donate-cta').click();
			await expect(amount).toHaveValue('');
			await expect(message).toHaveValue('');

			const answered = page.waitForResponse(
				(r) => r.request().method() === 'POST' && r.url().includes('/functions/v1/donations-checkout'),
			);
			release();
			await (await answered).finished();
			await amount.fill('10');
			await message.fill('For the second cause');
			await expect(amount).toHaveValue('10');
			await expect(page).toHaveURL(new RegExp(`/fundraisers/${ids[1]}$`));
			expect(sentToCheckout).toBe(false);
		} finally {
			release();
			await admin.from('fundraisers').delete().in('id', ids);
			for (const id of runIds) await deleteRun(id);
			await admin.from('instructor_payout_accounts').delete().eq('user_id', USER_A.id);
		}
	});
});

test.describe('two pages of one kind, read by somebody else', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('each shared challenge is one view, and a failed join stays with its own', async ({
		page,
		mockRoute,
	}) => {
		const admin = getAdminClient();
		const stamp = Date.now();
		const ids = [crypto.randomUUID(), crypto.randomUUID()];
		const titles = [`E2E Sibling Challenge A ${stamp}`, `E2E Sibling Challenge B ${stamp}`];
		const heading = (title: string) => page.getByRole('heading', { name: title, level: 1 });
		const failed = page.getByTestId('share-challenge').getByRole('alert');
		const counted: string[] = [];
		page.on('request', (r) => {
			if (r.method() === 'POST' && r.url().includes('/rest/v1/rpc/record_share_visit')) {
				counted.push(r.postDataJSON().p_id);
			}
		});
		try {
			const { error } = await admin.from('challenges').insert(
				ids.map((id, i) => ({
					id,
					creator_id: USER_A.id,
					title: titles[i],
					metric: 'distance',
					scope: 'individual',
					goal_value: 50_000,
					starts_at: browserDayStart(-1),
					ends_at: browserDayStart(29),
					is_public: true,
				})),
			);
			if (error) throw error;
			await mockRoute(page, '**/rest/v1/challenge_participants*', (route) =>
				route.request().method() === 'POST'
					? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
					: route.fallback(),
			);

			await page.goto(`/share/challenge/${ids[0]}`);
			await expect(heading(titles[0])).toBeVisible({ timeout: 15_000 });
			await expect.poll(() => counted).toEqual([ids[0]]);
			await page.getByTestId('share-challenge-join').click();
			await expect(failed).toBeVisible({ timeout: 10_000 });

			await followLink(page, `/share/challenge/${ids[1]}`);
			await expect(heading(titles[1])).toBeVisible({ timeout: 15_000 });
			await expect(failed).toHaveCount(0);
			await expect.poll(() => counted).toEqual(ids);

			await page.goBack();
			await expect(heading(titles[0])).toBeVisible({ timeout: 15_000 });
			await expect(failed).toHaveCount(0);
			expect(counted).toEqual(ids);
		} finally {
			await admin.from('challenges').delete().in('id', ids);
		}
	});

	test('the next runner opens on Runs, and Back returns to the list that was left', async ({ page }) => {
		const tab = (name: RegExp) => page.getByTestId('profile-tabs').getByRole('tab', { name });
		await page.goto(`/u/${USER_A.id}`);
		await tab(/^Followers/).click();
		await expect(tab(/^Followers/)).toHaveAttribute('aria-selected', 'true');

		await followLink(page, `/u/${USER_C_PRO.id}`);
		await expect(page).toHaveURL(new RegExp(`/u/${USER_C_PRO.id}$`));
		await expect(tab(/^Runs/)).toHaveAttribute('aria-selected', 'true', { timeout: 15_000 });

		await page.goBack();
		await expect(page).toHaveURL(new RegExp(`/u/${USER_A.id}$`));
		await expect(tab(/^Followers/)).toHaveAttribute('aria-selected', 'true', { timeout: 15_000 });
	});
});
