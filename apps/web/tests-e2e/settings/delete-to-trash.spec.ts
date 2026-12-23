import type { Page } from '@playwright/test';

import { noonOnBrowserDay } from '../fixtures/dates';
import { readCount } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { expect, test } from '../fixtures/test';

/**
 * Deletes made in the app go to Recently deleted (issue #1684 P3.9, decisions
 * § 3225): the workout, routine and session plan dialogs offer both outcomes,
 * a food entry keeps its undo bar and is deleted for good from the list. The
 * `recently_deleted` switch is open on every local stack (seed.sql); the off
 * state is the database's own refusal, answered by a mock.
 */

const LIST = '**/rest/v1/rpc/list_deleted_items*';
const MOVE = '**/rest/v1/rpc/move_to_trash';
const SWITCHED_OFF = {
	status: 400,
	contentType: 'application/json',
	body: JSON.stringify({ code: '0A000', message: 'recently deleted is not switched on', details: null, hint: null }),
};
const BROKEN = { status: 500, contentType: 'application/json', body: '{"message":"boom"}' };

type Table = 'food_log' | 'gym_workouts' | 'gym_routines' | 'session_plans';
interface Kind {
	kind: string;
	table: Table;
	name: string;
	row: () => Record<string, unknown>;
	path: (id: string) => string;
	/// Opens the delete dialog.
	ask: (page: Page) => Promise<void>;
	dialog: string;
	after: RegExp;
	failed: string;
}

let user: SagaUser;

const DIALOGS: Kind[] = [
	{
		kind: 'gym_workout',
		table: 'gym_workouts',
		name: 'E2E trash workout',
		row: () => ({ user_id: user.id, title: 'E2E trash workout', started_at: noonOnBrowserDay(-1) }),
		path: (id) => `/gym/${id}`,
		ask: (page) => page.getByRole('button', { name: 'Delete', exact: true }).click(),
		dialog: 'gym-delete-dialog',
		after: /\/gym$/,
		failed: 'Couldn’t delete this workout.',
	},
	{
		kind: 'gym_routine',
		table: 'gym_routines',
		name: 'E2E trash routine',
		row: () => ({ author_id: user.id, title: 'E2E trash routine' }),
		path: (id) => `/gym/routines/${id}`,
		ask: (page) => page.getByTestId('routine-delete').click(),
		dialog: 'routine-delete-dialog',
		after: /\/gym\/routines$/,
		failed: 'Couldn’t delete this routine.',
	},
	{
		kind: 'session_plan',
		table: 'session_plans',
		name: 'E2E trash plan',
		row: () => ({ author_id: user.id, title: 'E2E trash plan' }),
		path: (id) => `/sessions/${id}`,
		ask: async (page) => {
			await page.getByTestId('session-actions-trigger').click();
			await page.getByTestId('session-delete').click();
		},
		dialog: 'session-delete-dialog',
		after: /\/sessions$/,
		failed: "Couldn't delete the session plan.",
	},
];

async function seed(table: Table, row: Record<string, unknown>): Promise<string> {
	const id = crypto.randomUUID();
	const { error } = await getAdminClient().from(table).insert({ id, ...row });
	if (error) throw error;
	return id;
}

const live = (table: Table, id: string) =>
	readCount('the live item', getAdminClient().from(table).select('id', { count: 'exact', head: true }).eq('id', id));

const trashed = (id: string) =>
	readCount(
		'the trash',
		getAdminClient().from('deleted_items').select('item_id', { count: 'exact', head: true }).eq('item_id', id),
	);

test.describe('deletes in the app and Recently deleted', () => {
	test.describe.configure({ mode: 'serial', timeout: 60_000 });

	test.beforeAll(async ({}, testInfo) => {
		[user] = await createSagaUsers(1, {
			displayNames: ['Delete Tester'],
			healthConsent: true,
			baseURL: testInfo.project.use.baseURL,
		});
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	let page: Page;
	test.beforeEach(async ({ browser }) => {
		const { error } = await getAdminClient().from('deleted_items').delete().eq('user_id', user.id);
		if (error) throw error;
		const ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
		page = await ctx.newPage();
	});
	test.afterEach(async () => {
		await page.context().close();
	});

	const toasts = () => page.getByTestId('toast-live-polite');

	for (const k of DIALOGS) {
		test(`${k.kind}: Delete keeps it for 28 days, and the link leads to a restore`, async () => {
			const id = await seed(k.table, k.row());
			await page.goto(k.path(id));
			await k.ask(page);
			const dialog = page.getByTestId(k.dialog);
			await expect(dialog).toContainText('you can restore it for 28 days');
			await dialog.getByRole('button', { name: 'Delete', exact: true }).click();

			await expect(page).toHaveURL(k.after);
			await expect(toasts()).toContainText(`${k.name} is deleted. You can restore it for 28 days.`);
			expect(await live(k.table, id)).toBe(0);
			expect(await trashed(id)).toBe(1);

			await page.getByTestId('toast-action').click();
			await expect(page).toHaveURL(/\/settings\/account\/deleted$/);
			await page.getByRole('button', { name: `Restore ${k.name}`, exact: true }).click();
			await expect(toasts()).toContainText(`${k.name} is restored.`);
			expect(await live(k.table, id)).toBe(1);
		});

		test(`${k.kind}: Delete for good leaves nothing to restore, not even an older copy`, async () => {
			const id = await seed(k.table, k.row());
			const { error } = await getAdminClient()
				.from('deleted_items')
				.insert({ user_id: user.id, item_kind: k.kind, item_id: id, name: k.name, content: {} });
			if (error) throw error;
			await page.goto(k.path(id));
			await k.ask(page);
			await page.getByTestId(k.dialog).getByRole('button', { name: 'Delete for good', exact: true }).click();

			await expect(page).toHaveURL(k.after);
			await expect(toasts()).toContainText(`${k.name} is deleted for good.`);
			await expect(page.getByTestId('toast-action')).toHaveCount(0);
			expect(await live(k.table, id)).toBe(0);
			expect(await trashed(id)).toBe(0);
		});

		test(`${k.kind}: a move that fails deletes nothing and says so`, async ({ mockRoute }) => {
			const id = await seed(k.table, k.row());
			await mockRoute(page, MOVE, (route) => route.fulfill(BROKEN));
			await page.goto(k.path(id));
			await k.ask(page);
			await page.getByTestId(k.dialog).getByRole('button', { name: 'Delete', exact: true }).click();
			await expect(page.getByTestId('toast-live-assertive')).toContainText(k.failed);
			await expect(page).toHaveURL(new RegExp(`${id}$`));
			expect(await live(k.table, id)).toBe(1);
		});

		test(`${k.kind}: while the switch is off, one permanent delete and no word of a restore`, async ({ mockRoute }) => {
			const id = await seed(k.table, k.row());
			await mockRoute(page, LIST, (route) => route.fulfill(SWITCHED_OFF));
			await page.goto(k.path(id));
			await k.ask(page);
			const dialog = page.getByTestId(k.dialog);
			await expect(dialog).toBeVisible();
			await expect(dialog).not.toContainText('28 days');
			await expect(dialog.getByRole('button', { name: 'Delete for good' })).toHaveCount(0);
			await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
			await expect(page).toHaveURL(k.after);
			expect(await live(k.table, id)).toBe(0);
			expect(await trashed(id)).toBe(0);
		});
	}

	test('switched off while the dialog is open: it asks again as a permanent delete', async ({ mockRoute }) => {
		const [workout] = DIALOGS;
		const id = await seed(workout.table, workout.row());
		await mockRoute(page, MOVE, (route) => route.fulfill(SWITCHED_OFF));
		await page.goto(workout.path(id));
		await workout.ask(page);
		const dialog = page.getByTestId(workout.dialog);
		await expect(dialog).toContainText('28 days');
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(dialog).toContainText('permanently');
		await expect(dialog).not.toContainText('28 days');
		expect(await live(workout.table, id)).toBe(1);

		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(page).toHaveURL(workout.after);
		expect(await live(workout.table, id)).toBe(0);
	});

	const food = () =>
		seed('food_log', {
			user_id: user.id,
			item_name: 'E2E trash porridge',
			meal_slot: 'breakfast',
			calories: 350,
			started_at: noonOnBrowserDay(0),
		});
	async function removeFood() {
		await page.goto('/nutrition');
		await page.getByRole('button', { name: 'Delete E2E trash porridge' }).click();
		await page.getByTestId('undo-dismiss').click();
	}

	test('food: the undo bar comes first, then the entry waits in Recently deleted, where it can go for good', async () => {
		const id = await food();
		await removeFood();
		await expect(toasts()).toContainText('E2E trash porridge is deleted. You can restore it for 28 days.');
		expect(await live('food_log', id)).toBe(0);
		expect(await trashed(id)).toBe(1);

		await page.getByTestId('toast-action').click();
		await page.getByRole('button', { name: 'Delete for good E2E trash porridge', exact: true }).click();
		await page.getByTestId('deleted-confirm').getByRole('button', { name: 'Delete for good' }).click();
		await expect(toasts()).toContainText('E2E trash porridge is deleted for good.');
		expect(await trashed(id)).toBe(0);
	});

	test('food: while the switch is off the entry is deleted, with no word of a restore', async ({ mockRoute }) => {
		const id = await food();
		await mockRoute(page, MOVE, (route) => route.fulfill(SWITCHED_OFF));
		await removeFood();
		await expect.poll(() => live('food_log', id)).toBe(0);
		await expect(page.getByTestId('toast-action')).toHaveCount(0);
		expect(await trashed(id)).toBe(0);
	});

	test('food: a move that fails puts the entry back in the day', async ({ mockRoute }) => {
		const id = await food();
		await mockRoute(page, MOVE, (route) => route.fulfill(BROKEN));
		await removeFood();
		await expect(page.getByTestId('toast-live-assertive')).toContainText('Delete failed');
		await expect(page.getByRole('button', { name: 'Delete E2E trash porridge' })).toBeVisible();
		expect(await live('food_log', id)).toBe(1);
		const { error } = await getAdminClient().from('food_log').delete().eq('id', id);
		if (error) throw error;
	});
});
