import type { Page, Route } from '@playwright/test';

import { browserDayAt } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { MIN_TAP_TARGET_PX } from '../fixtures/tap-targets';
import { expect, test } from '../fixtures/test';

/**
 * /settings/account/waiting — Waiting for you (issue #1684 P3.3, decisions
 * § 3222): what connected apps ask to change, and what they changed already.
 * The three functions are stubbed at the network, because a request can only
 * be made by a connected app; the database side has its own pgTAP suite.
 */

const LIST = '**/rest/v1/rpc/list_change_requests*';
const ANSWER = '**/rest/v1/rpc/answer_change_request*';
const UNDO = '**/rest/v1/rpc/undo_change_request*';

const reply = (route: Route, body: unknown, status = 200) =>
	route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });
const SWITCHED_OFF = { code: '0A000', message: 'not switched on', details: null, hint: null };
const BOOM = { message: 'boom' };

const set = (reps: number, weight_kg: number) => ({
	exercise: 'Bench press',
	reps,
	weight_kg,
	duration_s: null,
	rpe: null,
	set_type: 'working',
});

function edit(over: Record<string, unknown> = {}) {
	return {
		id: '11111111-1111-4111-8111-111111111111',
		app_name: 'Claude',
		item_kind: 'gym_workout',
		item_id: '21111111-1111-4111-8111-111111111111',
		item_name: 'E2E push day',
		item_date: browserDayAt(-2, 12),
		action: 'edit',
		before: { title: 'E2E push day', sets: [set(8, 60), set(8, 60)] },
		after: { title: 'E2E upper body', sets: [set(8, 60), set(10, 62.5)] },
		status: 'waiting',
		created_at: browserDayAt(0, 0),
		expires_at: browserDayAt(1, 0),
		...over,
	};
}

const removal = (over: Record<string, unknown> = {}) =>
	edit({
		id: '31111111-1111-4111-8111-111111111111',
		item_name: 'E2E leg day',
		action: 'delete',
		before: { title: 'E2E leg day', duration_s: 2700, exercise_count: 3, set_count: 12 },
		after: null,
		...over,
	});

let user: SagaUser;

test.describe('/settings/account/waiting — Waiting for you', () => {
	test.describe.configure({ mode: 'serial', timeout: 60_000 });

	test.beforeAll(async ({}, testInfo) => {
		[user] = await createSagaUsers(1, {
			displayNames: ['Waiting Tester'],
			baseURL: testInfo.project.use.baseURL,
		});
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	let page: Page;
	test.beforeEach(async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
		page = await ctx.newPage();
	});
	test.afterEach(async () => {
		await page.context().close();
	});

	test('Home and Account lead here while something waits; approving moves it to the changes that can be undone', async ({
		mockRoute,
	}) => {
		let rows: unknown[] = [edit()];
		const sent: unknown[] = [];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, (route) => {
			sent.push(route.request().postDataJSON());
			rows = [edit({ status: 'applied', item_name: 'E2E upper body' })];
			return reply(route, 'applied');
		});

		await page.goto('/dashboard');
		await expect(page.getByTestId('dash-waiting')).toContainText('1 change is waiting for your answer');
		await page.goto('/settings/account');
		await page.getByTestId('your-data-waiting').click();
		await expect(page).toHaveURL(/\/settings\/account\/waiting$/);

		const card = page.getByTestId('waiting-request');
		await expect(card).toContainText('Claude wants to change this.');
		const diff = card.getByTestId('waiting-diff');
		await expect(diff).toContainText('E2E upper body');
		await expect(diff).toContainText('Bench press, set 2');
		await expect(diff).toContainText('8 × 60 kg');
		await expect(diff).toContainText('10 × 62.5 kg');
		await expect(diff).not.toContainText('set 1');

		await page.getByRole('button', { name: 'Approve E2E push day', exact: true }).click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('E2E push day is changed.');
		await expect(page.getByTestId('waiting-request')).toHaveCount(0);
		await expect(page.getByTestId('waiting-applied')).toContainText('Changed by Claude');
		await expect(page.getByRole('button', { name: 'Undo E2E upper body', exact: true })).toBeVisible();
		expect(sent).toEqual([{ p_id: edit().id, p_approve: true }]);
	});

	test('water and a recipe say what they are, for which day, and what would change', async ({ mockRoute }) => {
		const water = edit({
			item_kind: 'water_day',
			item_name: null,
			item_date: null,
			before: { day: '2026-12-05', water_ml: 3500 },
			after: { day: '2026-12-05', water_ml: 300 },
		});
		const recipe = edit({
			id: '41111111-1111-4111-8111-111111111111',
			item_kind: 'recipe',
			item_name: 'E2E stew',
			item_date: null,
			before: { servings: 2, per_serving: { calories: 32.1, protein_g: null, carbs_g: null, fat_g: null } },
			after: { servings: 4, per_serving: { calories: 16, protein_g: null, carbs_g: null, fat_g: null } },
		});
		await mockRoute(page, LIST, (route) => reply(route, [water, recipe]));
		await page.goto('/settings/account/waiting');
		const cards = page.getByTestId('waiting-request');
		await expect(cards.nth(0)).toContainText('Total for the day');
		await expect(cards.nth(0)).toContainText('3.5 L');
		await expect(cards.nth(0)).toContainText('0.3 L');
		await expect(cards.nth(0)).toContainText(/Water, .*\b0?5\b/);
		await expect(cards.nth(1)).toContainText('Recipe');
		await expect(cards.nth(1)).toContainText('Servings it makes');
		await expect(cards.nth(1)).toContainText('16 kcal');
		await expect(page.getByTestId('waiting-partial')).toHaveCount(0);
	});

	test('a delete says where the item goes, and a refusal leaves it alone', async ({ mockRoute }) => {
		let rows: unknown[] = [removal()];
		const sent: unknown[] = [];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, (route) => {
			sent.push(route.request().postDataJSON());
			rows = [];
			return reply(route, 'refused');
		});
		await page.goto('/settings/account/waiting');
		const card = page.getByTestId('waiting-request');
		await expect(card).toContainText('Claude wants to delete this.');
		await expect(card).toContainText('Recently deleted');

		await card.getByTestId('waiting-refuse').click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('E2E leg day stays as it is.');
		await expect(page.getByTestId('waiting-empty')).toBeVisible();
		expect(sent).toEqual([{ p_id: removal().id, p_approve: false }]);
	});

	test('a saved meal delete says what the meal holds, and approving it moves it to Recently deleted', async ({ mockRoute }) => {
		const meal = removal({
			id: '51111111-1111-4111-8111-111111111111',
			item_kind: 'saved_meal',
			item_name: 'E2E oats',
			item_date: null,
			before: { meal_slot: 'breakfast', per_serving: { calories: 403.5, protein_g: 10.6, carbs_g: 79, fat_g: 5.3 } },
		});
		let rows: unknown[] = [meal];
		const sent: unknown[] = [];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, (route) => {
			sent.push(route.request().postDataJSON());
			rows = [{ ...meal, status: 'applied' }];
			return reply(route, 'applied');
		});
		await page.goto('/settings/account/waiting');
		const card = page.getByTestId('waiting-request');
		await expect(card).toContainText('Saved meal');
		await expect(card).toContainText('E2E oats');
		await expect(card).toContainText('Claude wants to delete this.');
		await expect(card).toContainText('Recently deleted');
		await expect(card).toContainText('Breakfast');
		await expect(card).toContainText('403.5 kcal');
		await expect(card).toContainText('5.3 g fat');
		await expect(page.getByTestId('waiting-partial')).toHaveCount(0);

		await card.getByTestId('waiting-approve').click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('E2E oats is deleted.');
		expect(sent).toEqual([{ p_id: meal.id, p_approve: true }]);
	});

	for (const [answer, said] of [
		['stale', 'Something changed after the app asked'],
		['expired', 'The time to answer ran out'],
		['not_found', 'This request is no longer waiting'],
	]) {
		test(`"${answer}" to an approval says so, and the list is read again`, async ({ mockRoute }) => {
			let rows: unknown[] = [edit()];
			await mockRoute(page, LIST, (route) => reply(route, rows));
			await mockRoute(page, ANSWER, (route) => {
				rows = [];
				return reply(route, answer);
			});
			await page.goto('/settings/account/waiting');
			await page.getByTestId('waiting-approve').click();
			await expect(page.getByText(said).first()).toBeAttached();
			await expect(page.getByTestId('waiting-empty')).toBeVisible();
		});
	}

	for (const [answer, said] of [
		['expired', 'The time to answer ran out'],
		['not_found', 'This request is no longer waiting'],
	]) {
		test(`"${answer}" to a refusal says so, and only the other request is left to answer`, async ({ mockRoute }) => {
			let rows: unknown[] = [edit(), removal()];
			const sent: unknown[] = [];
			await mockRoute(page, LIST, (route) => reply(route, rows));
			await mockRoute(page, ANSWER, (route) => {
				sent.push(route.request().postDataJSON());
				rows = [removal()];
				return reply(route, answer);
			});
			await page.goto('/settings/account/waiting');
			const cards = page.getByTestId('waiting-request');
			await expect(cards).toHaveCount(2);
			await cards.filter({ hasText: 'E2E push day' }).getByTestId('waiting-refuse').click();
			await expect(page.getByText(said).first()).toBeAttached();
			await expect(cards).toHaveCount(1);
			await expect(cards).toContainText('E2E leg day');
			await expect(page.getByTestId('waiting-applied')).toHaveCount(0);
			await expect(page.getByTestId('waiting-problem')).toHaveCount(0);
			expect(sent).toEqual([{ p_id: edit().id, p_approve: false }]);
		});
	}

	for (const [answer, said] of [
		['expired', 'The time to undo this ran out'],
		['not_found', 'This can no longer be undone'],
	]) {
		test(`"${answer}" to an undo says so, and the change is no longer offered`, async ({ mockRoute }) => {
			let rows: unknown[] = [edit({ status: 'applied' })];
			const sent: unknown[] = [];
			await mockRoute(page, LIST, (route) => reply(route, rows));
			await mockRoute(page, UNDO, (route) => {
				sent.push(route.request().postDataJSON());
				rows = [];
				return reply(route, answer);
			});
			await page.goto('/settings/account/waiting');
			await expect(page.getByTestId('waiting-applied')).toContainText('Changed by Claude');
			await page.getByRole('button', { name: 'Undo E2E push day', exact: true }).click();
			await expect(page.getByText(said).first()).toBeAttached();
			await expect(page.getByTestId('waiting-applied')).toHaveCount(0);
			await expect(page.getByTestId('waiting-empty')).toBeVisible();
			await expect(page.getByTestId('waiting-problem')).toHaveCount(0);
			expect(sent).toEqual([{ p_id: edit().id }]);
		});
	}

	test('undo puts a change back, and one edited since says why it cannot', async ({ mockRoute }) => {
		let rows: unknown[] = [edit({ status: 'applied' }), removal({ status: 'applied' })];
		let answer = 'stale';
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, UNDO, (route) => {
			if (answer === 'undone') rows = rows.slice(0, 1);
			return reply(route, answer);
		});
		await page.goto('/settings/account/waiting');
		await expect(page.getByTestId('waiting-applied').nth(1)).toContainText('Deleted by Claude');

		await page.getByRole('button', { name: 'Undo E2E push day', exact: true }).click();
		await expect(page.getByText('Something has changed since').first()).toBeAttached();
		await expect(page.getByTestId('waiting-applied')).toHaveCount(2);

		answer = 'undone';
		await page.getByRole('button', { name: 'Undo E2E leg day', exact: true }).click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('E2E leg day is back to how it was.');
		await expect(page.getByTestId('waiting-applied')).toHaveCount(1);
	});

	test('an answer that fails says so on the request, and no second one goes out meanwhile', async ({ mockRoute }) => {
		let calls = 0;
		let release = () => {};
		const held = new Promise<void>((done) => (release = done));
		await mockRoute(page, LIST, (route) => reply(route, [edit()]));
		await mockRoute(page, ANSWER, async (route) => {
			calls += 1;
			await held;
			await reply(route, BOOM, 500);
		});
		await page.goto('/settings/account/waiting');
		const approve = page.getByTestId('waiting-approve');
		await approve.click();
		await expect(approve).toBeDisabled();
		await expect(page.getByTestId('waiting-refuse')).toBeDisabled();
		release();
		await expect(page.getByTestId('waiting-problem')).toContainText("We couldn't confirm your answer");
		await expect(approve).toBeFocused();
		expect(calls).toBe(1);
	});

	test('a run whose fundraiser took money says why it cannot be deleted', async ({ mockRoute }) => {
		await mockRoute(page, LIST, (route) => reply(route, [removal()]));
		await mockRoute(page, ANSWER, (route) =>
			reply(route, { code: '55006', message: 'in use', details: null, hint: null }, 409),
		);
		await page.goto('/settings/account/waiting');
		await page.getByTestId('waiting-approve').click();
		await expect(page.getByTestId('waiting-problem')).toContainText('its fundraiser has received donations');
	});

	test('an answer that arrived though its reply was lost is not offered again', async ({ mockRoute }) => {
		let rows: unknown[] = [edit()];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, (route) => {
			rows = [edit({ status: 'applied' })];
			return reply(route, BOOM, 500);
		});
		await page.goto('/settings/account/waiting');
		await page.getByTestId('waiting-approve').click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('This list shows how things stand now.');
		await expect(page.getByTestId('waiting-applied')).toHaveCount(1);
		await expect(page.getByTestId('waiting-problem')).toHaveCount(0);
	});

	test('a delete refused because Recently deleted went off leaves the rest of the page working', async ({ mockRoute }) => {
		let rows: unknown[] = [removal(), edit()];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, (route) => {
			rows = [edit()];
			return reply(route, SWITCHED_OFF, 400);
		});
		await page.goto('/settings/account/waiting');
		await page.getByRole('button', { name: 'Approve E2E leg day', exact: true }).click();
		await expect(page.getByTestId('toast-live-polite')).toContainText('This list shows how things stand now.');
		await expect(page.getByTestId('waiting-request')).toHaveCount(1);
		await expect(page.getByTestId('waiting-off')).toHaveCount(0);
	});

	test('a failed read is not an empty list, and Try again reads it', async ({ mockRoute }) => {
		let fail = true;
		await mockRoute(page, LIST, (route) => (fail ? reply(route, BOOM, 500) : reply(route, [edit()])));
		await page.goto('/settings/account/waiting');
		await expect(page.getByTestId('waiting-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('waiting-empty')).toHaveCount(0);
		fail = false;
		await page.getByTestId('waiting-retry').click();
		await expect(page.getByTestId('waiting-request')).toHaveCount(1);
	});

	test('the buttons clear the tap-target bar, and long text fits a 320 px screen', async ({ mockRoute }) => {
		const long = 'Superlongexercisename'.repeat(6);
		await mockRoute(page, LIST, (route) =>
			reply(route, [edit({ before: { title: 'E2E push day', notes: null }, after: { title: long, notes: long } })]),
		);
		await page.setViewportSize({ width: 320, height: 640 });
		await page.goto('/settings/account/waiting');
		for (const id of ['waiting-approve', 'waiting-refuse']) {
			const box = await page.getByTestId(id).boundingBox();
			expect(box?.height ?? 0).toBeGreaterThan(MIN_TAP_TARGET_PX);
			expect((box?.x ?? 0) + (box?.width ?? 999)).toBeLessThanOrEqual(320);
		}
		const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
		expect(overflow).toBeLessThanOrEqual(0);
	});

	test('while the switch is off, nothing leads here and the address says it is not available', async ({ mockRoute }) => {
		await mockRoute(page, LIST, (route) => reply(route, SWITCHED_OFF, 400));
		for (const [path, id] of [
			['/dashboard', 'dash-waiting'],
			['/settings/account', 'your-data-waiting'],
		]) {
			const asked = page.waitForResponse((r) => r.url().includes('/rpc/list_change_requests'));
			await page.goto(path);
			await asked;
			await expect(page.getByTestId(id)).toHaveCount(0);
		}
		await page.goto('/settings/account/waiting');
		await expect(page.getByTestId('waiting-off')).toContainText("isn't available right now");
	});
});
