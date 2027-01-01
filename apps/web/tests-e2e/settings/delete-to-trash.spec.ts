import type { Page, Route } from '@playwright/test';

import { noonOnBrowserDay } from '../fixtures/dates';
import { readCount, readRows } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { runFilesListedForErase } from '../fixtures/run-files';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { expect, test } from '../fixtures/test';
import { pickRunAction } from '../fixtures/run-actions.ts';

/**
 * Deletes made in the app go to Recently deleted (issue #1684 P3.9, decisions
 * § 3225): the workout, routine and session plan dialogs offer both outcomes,
 * a food entry keeps its undo bar and is deleted for good from the list. The
 * `recently_deleted` switch is open on every local stack (seed.sql); the off
 * state is the database's own refusal, answered by a mock. Runs have a second
 * switch, `recently_deleted_runs`, which only a move answers for (§ 3237).
 * Saved meals and recipes are deleted from their cards on /nutrition, which
 * the runner stays on (§ 3555).
 */

const LIST = '**/rest/v1/rpc/list_deleted_items*';
const MOVE = '**/rest/v1/rpc/move_to_trash';
const SWITCHED_OFF = {
	status: 400,
	contentType: 'application/json',
	body: JSON.stringify({ code: '0A000', message: 'recently deleted is not switched on', details: null, hint: null }),
};
const BROKEN = { status: 500, contentType: 'application/json', body: '{"message":"boom"}' };

/// The dialog asks for the runs switch by moving a run that cannot exist.
const NO_RUN = '00000000-0000-0000-0000-000000000000';
const movedId = (route: Route) => (route.request().postDataJSON() as { p_id: string }).p_id;

type Table = 'runs' | 'food_log' | 'gym_workouts' | 'gym_routines' | 'session_plans' | 'meal_templates' | 'recipes';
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
		ask: async (page) => {
			await page.getByTestId('gym-actions-trigger').click();
			await page.getByTestId('gym-delete').click();
		},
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
		ask: async (page) => {
			await page.getByTestId('routine-actions-trigger').click();
			await page.getByTestId('routine-delete').click();
		},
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
		// The nutrition page finds a saved meal by its name, so one left by the
		// case before would make two.
		for (const table of ['meal_templates', 'recipes'] as const) {
			const left = await getAdminClient().from(table).delete().eq('user_id', user.id);
			if (left.error) throw left.error;
		}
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

	const SAVED = [
		{
			kind: 'saved_meal',
			table: 'meal_templates',
			items: 'meal_template_items',
			parent: 'template_id',
			name: 'E2E trash breakfast',
			card: 'meal-templates',
			dialog: 'delete-template-dialog',
			failed: "Couldn't delete the saved meal",
		},
		{
			kind: 'recipe',
			table: 'recipes',
			items: 'recipe_ingredients',
			parent: 'recipe_id',
			name: 'E2E trash rice bowl',
			card: 'recipes',
			dialog: 'delete-recipe-dialog',
			failed: "Couldn't delete the recipe",
		},
	] as const;

	for (const k of SAVED) {
		const count = k.kind === 'recipe' ? 'ingredient_count' : 'item_count';
		const plant = async () => {
			const id = await seed(k.table, { user_id: user.id, name: k.name, [count]: 2 });
			const { error } = await getAdminClient()
				.from(k.items)
				.insert([
					{ [k.parent]: id, position: 0, item_name: 'Rice', calories: 260 },
					{ [k.parent]: id, position: 1, item_name: 'Egg', calories: 78 },
				]);
			if (error) throw error;
			return id;
		};
		const foods = (id: string) =>
			readRows(
				'the foods of a saved item',
				getAdminClient().from(k.items).select('id, position, item_name, calories').eq(k.parent, id).order('position'),
			);
		const ask = async () => {
			await page.goto('/nutrition');
			await page.getByTestId(k.card).getByRole('button', { name: `Delete ${k.name}`, exact: true }).click();
			return page.getByTestId(k.dialog);
		};

		test(`${k.kind}: Delete keeps it for 28 days, and a restore puts it back with its foods`, async () => {
			const id = await plant();
			const before = await foods(id);
			const dialog = await ask();
			await expect(dialog).toContainText('you can restore it for 28 days');
			await dialog.getByRole('button', { name: 'Delete', exact: true }).click();

			await expect(toasts()).toContainText(`${k.name} is deleted. You can restore it for 28 days.`);
			await expect(page.getByTestId(k.card).getByRole('button', { name: `Delete ${k.name}`, exact: true })).toHaveCount(0);
			expect([await live(k.table, id), await trashed(id)]).toEqual([0, 1]);
			expect(await foods(id)).toEqual([]);

			await page.getByTestId('toast-action').click();
			await expect(page).toHaveURL(/\/settings\/account\/deleted$/);
			await page.getByRole('button', { name: `Restore ${k.name}`, exact: true }).click();
			await expect(toasts()).toContainText(`${k.name} is restored.`);
			expect([await live(k.table, id), await trashed(id)]).toEqual([1, 0]);
			expect(await foods(id)).toEqual(before);

			await page.goto('/nutrition');
			await expect(page.getByTestId(k.card).getByRole('button', { name: `Delete ${k.name}`, exact: true })).toBeVisible();
		});

		test(`${k.kind}: Delete for good leaves nothing to restore, not even an older copy`, async () => {
			const id = await plant();
			const { error } = await getAdminClient()
				.from('deleted_items')
				.insert({ user_id: user.id, item_kind: k.kind, item_id: id, name: k.name, content: {} });
			if (error) throw error;
			const dialog = await ask();
			await dialog.getByRole('button', { name: 'Delete for good', exact: true }).click();

			await expect(toasts()).toContainText(`${k.name} is deleted for good.`);
			await expect(page.getByTestId('toast-action')).toHaveCount(0);
			expect([await live(k.table, id), await trashed(id)]).toEqual([0, 0]);
		});

		test(`${k.kind}: a move that fails deletes nothing and says so`, async ({ mockRoute }) => {
			const id = await plant();
			await mockRoute(page, MOVE, (route) => route.fulfill(BROKEN));
			const dialog = await ask();
			await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
			await expect(page.getByTestId('toast-live-assertive')).toContainText(k.failed);
			await expect(page.getByTestId(k.card).getByRole('button', { name: `Delete ${k.name}`, exact: true })).toBeVisible();
			expect(await live(k.table, id)).toBe(1);
		});

		test(`${k.kind}: while the switch is off, one permanent delete and no word of a restore`, async ({ mockRoute }) => {
			const id = await plant();
			await mockRoute(page, LIST, (route) => route.fulfill(SWITCHED_OFF));
			const dialog = await ask();
			await expect(dialog).toBeVisible();
			await expect(dialog).not.toContainText('28 days');
			await expect(dialog.getByRole('button', { name: 'Delete for good' })).toHaveCount(0);
			await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
			await expect(toasts()).toContainText(`${k.name} removed`);
			expect([await live(k.table, id), await trashed(id)]).toEqual([0, 0]);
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
		await expect(page.getByTestId('toast-live-assertive')).toContainText('Couldn’t delete the entry');
		await expect(page.getByRole('button', { name: 'Delete E2E trash porridge' })).toBeVisible();
		expect(await live('food_log', id)).toBe(1);
		const { error } = await getAdminClient().from('food_log').delete().eq('id', id);
		if (error) throw error;
	});

	const plantRun = (title: string, daysAgo: number, metres = 5_000) =>
		insertRun({
			user_id: user.id,
			started_at: noonOnBrowserDay(-daysAgo),
			duration_s: 1_800,
			distance_m: metres,
			metadata: title ? { title } : {},
			track: [
				{ lat: 51.5, lng: -0.12, ts: noonOnBrowserDay(-daysAgo) },
				{ lat: 51.51, lng: -0.12, ts: noonOnBrowserDay(-daysAgo) },
			],
		});
	const files = async (id: string) => {
		const { data, error } = await getAdminClient().storage.from('runs').list(user.id, { search: id });
		if (error) throw error;
		return data.map((f) => f.name);
	};
	async function askAboutRun(id: string) {
		await page.goto(`/runs/${id}`);
		await pickRunAction(page, 'run-delete');
		return page.getByTestId('run-delete-dialog');
	}

	test('run: Delete keeps it with its map for 28 days, and a restore puts it back', async () => {
		const id = await plantRun('E2E trash run', 1);
		const dialog = await askAboutRun(id);
		await expect(dialog).toContainText('you can restore it for 28 days');
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(page).toHaveURL(/\/runs$/);
		await expect(toasts()).toContainText('E2E trash run is deleted. You can restore it for 28 days.');
		expect([await live('runs', id), await trashed(id)]).toEqual([0, 1]);
		expect(await files(id)).toEqual([`${id}.json.gz`]);

		await page.getByTestId('toast-action').click();
		await page.getByRole('button', { name: 'Restore E2E trash run', exact: true }).click();
		await expect(toasts()).toContainText('E2E trash run is restored.');
		expect(await live('runs', id)).toBe(1);

		await page.goto('/runs?view=grid');
		await page.getByLabel('Date range').selectOption('all');
		await expect(page.locator(`a[href$="/runs/${id}"]`).first()).toBeVisible();
	});

	test('run: Delete for good takes the row and lists its files to be erased', async () => {
		const id = await plantRun('E2E gone run', 1);
		const dialog = await askAboutRun(id);
		await dialog.getByRole('button', { name: 'Delete for good', exact: true }).click();
		await expect(page).toHaveURL(/\/runs$/);
		await expect(toasts()).toContainText('E2E gone run is deleted for good.');
		expect([await live('runs', id), await trashed(id)]).toEqual([0, 0]);
		expect(await runFilesListedForErase(id)).toEqual([`${user.id}/${id}.json.gz`]);
	});

	// The app itself sees a paid donation and stops. A refunded one is in no
	// figure the owner can read, so there only the database refuses.
	for (const status of ['paid', 'refunded']) {
		test(`run: Delete for good is refused while its fundraiser has a ${status} donation`, async () => {
			const admin = getAdminClient();
			const id = await plantRun('E2E donated run', 1);
			let fundraiserId: string | undefined;
			try {
				const payouts = await admin.from('instructor_payout_accounts').upsert({
					user_id: user.id,
					stripe_connect_account_id: `acct_e2e_dt_${user.id.slice(0, 8)}`,
					charges_enabled: true,
				});
				if (payouts.error) throw payouts.error;
				const fundraiser = await admin
					.from('fundraisers')
					.insert({ owner_user_id: user.id, run_id: id, charity_name: 'Test Charity', title: 'E2E donated run', goal_cents: 50_000 })
					.select('id')
					.single();
				if (fundraiser.error) throw fundraiser.error;
				fundraiserId = fundraiser.data.id;
				const donation = await admin.from('donations').insert({
					fundraiser_id: fundraiserId,
					owner_user_id: user.id,
					amount_cents: 2_500,
					refunded_cents: status === 'refunded' ? 2_500 : 0,
					status,
				});
				if (donation.error) throw donation.error;
				const before = await files(id);
				expect(before).not.toEqual([]);

				const dialog = await askAboutRun(id);
				await dialog.getByRole('button', { name: 'Delete for good', exact: true }).click();
				await expect(page.getByTestId('toast-live-assertive')).toContainText('its fundraiser has received donations');

				expect([await live('runs', id), await trashed(id)]).toEqual([1, 0]);
				expect(await files(id)).toEqual(before);
				const kept = await readRows('the donation', admin.from('donations').select('status').eq('fundraiser_id', fundraiserId));
				expect(kept).toEqual([{ status }]);
			} finally {
				if (fundraiserId) await admin.from('donations').delete().eq('fundraiser_id', fundraiserId);
				await deleteRun(id);
				await admin.from('instructor_payout_accounts').delete().eq('user_id', user.id);
			}
		});
	}

	test('run: while only the runs switch is off, the dialog promises no restore', async ({ mockRoute }) => {
		const id = await plantRun('E2E old way run', 1);
		await mockRoute(page, MOVE, (route) => route.fulfill(SWITCHED_OFF));
		const dialog = await askAboutRun(id);
		await expect(dialog).toContainText('This cannot be undone');
		await expect(dialog.getByRole('button', { name: 'Delete for good' })).toHaveCount(0);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(page).toHaveURL(/\/runs$/);
		expect([await live('runs', id), await trashed(id)]).toEqual([0, 0]);
	});

	test('run: a run still being recorded is refused, and the reason is said', async ({ mockRoute }) => {
		const id = await plantRun('E2E busy run', 1);
		await mockRoute(page, MOVE, (route) =>
			movedId(route) === NO_RUN
				? route.fulfill({ status: 200, contentType: 'application/json', body: '"not_found"' })
				: route.fulfill({
						status: 400,
						contentType: 'application/json',
						body: JSON.stringify({ code: '55006', message: 'in use', details: null, hint: null }),
					}),
		);
		const dialog = await askAboutRun(id);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(page.getByTestId('toast-live-assertive')).toContainText('still being recorded');
		expect(await live('runs', id)).toBe(1);
	});

	async function selectRuns(ids: string[]) {
		await page.goto('/runs?view=grid');
		await page.getByLabel('Date range').selectOption('all');
		await expect(page.locator(`a.run-card[href$="/runs/${ids[0]}"]`)).toBeVisible();
		const order = await page.locator('.run-card').evaluateAll((cards) => cards.map((c) => c.getAttribute('href') ?? ''));
		await page.getByRole('button', { name: 'Select', exact: true }).click();
		for (const id of ids) await page.locator('.run-card').nth(order.findIndex((h) => h.endsWith(id))).click();
		await page.locator('.bulk-bar').getByRole('button', { name: 'Delete' }).click();
		return page.getByTestId('runs-delete-dialog');
	}
	async function clearRuns() {
		const left = await readRows(
			"the runner's own runs",
			getAdminClient().from('runs').select('id').eq('user_id', user.id),
		);
		for (const { id } of left) await deleteRun(id);
	}

	test('bulk delete: every run can be restored, and each is told apart by its day', async () => {
		await clearRuns();
		const ids = [await plantRun('', 2), await plantRun('', 3)];
		const dialog = await selectRuns(ids);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(toasts()).toContainText('Deleted 2 runs. You can restore them for 28 days.');
		await expect(dialog).toHaveCount(0);
		await page.getByTestId('toast-action').click();
		const listed = page.getByTestId('deleted-item').locator('.name');
		await expect(listed).toHaveCount(2);
		const names = await listed.allTextContents();
		expect(new Set(names).size).toBe(2);
	});

	test('bulk delete: a run that failed stays selected, and both halves are said', async ({ mockRoute }) => {
		await clearRuns();
		const ids = [await plantRun('E2E one', 2), await plantRun('E2E two', 3)];
		await mockRoute(page, MOVE, (route) =>
			movedId(route) === ids[1] ? route.fulfill(BROKEN) : route.continue(),
		);
		const dialog = await selectRuns(ids);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(page.getByTestId('toast-live-assertive')).toContainText(
			'Deleted 1 run. You can restore it for 28 days. 1 run could not be deleted.',
		);
		await expect(page.locator('.bulk-bar')).toContainText('1 selected');
		await expect(page.locator('.run-card')).toHaveCount(1);
		expect([await live('runs', ids[0]), await live('runs', ids[1])]).toEqual([0, 1]);
	});

	test('bulk delete: switched off part way, it asks again about the rest only', async ({ mockRoute }) => {
		await clearRuns();
		const ids = [await plantRun('E2E one', 2), await plantRun('E2E two', 3)];
		await mockRoute(page, MOVE, (route) =>
			movedId(route) === ids[1] ? route.fulfill(SWITCHED_OFF) : route.continue(),
		);
		const dialog = await selectRuns(ids);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(dialog).toContainText('Delete 1 run?');
		await expect(dialog).toContainText('permanently');
		expect([await trashed(ids[0]), await live('runs', ids[1])]).toEqual([1, 1]);
		await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
		await expect(dialog).toHaveCount(0);
		expect([await live('runs', ids[1]), await trashed(ids[1])]).toEqual([0, 0]);
	});
});
