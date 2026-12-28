import type { Page } from '@playwright/test';

import { browserDayAt, noonOnBrowserDay } from '../fixtures/dates';
import { readCount, readRow } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { MIN_TAP_TARGET_PX } from '../fixtures/tap-targets';
import { expect, test } from '../fixtures/test';

/**
 * /settings/account/deleted — Recently deleted (issue #1684 P3.7, decisions § 3202,
 * § 3213). Items go to the trash through `move_to_trash`, as the runner, so
 * what is restored is what the database really kept. The `recently_deleted`
 * switch is open on every local stack (seed.sql); the off state is the
 * database's own refusal, answered by a mock.
 */

const LIST = '**/rest/v1/rpc/list_deleted_items*';
const SWITCHED_OFF = {
	status: 400,
	contentType: 'application/json',
	body: JSON.stringify({ code: '0A000', message: 'recently deleted is not switched on', details: null, hint: null }),
};

let user: SagaUser;

type Table = 'food_log' | 'gym_workouts' | 'gym_routines' | 'session_plans';
type Seeded = { kind: string; table: Table; id: string; name: string };

/// One item of each kind, moved to the trash in this order.
async function trashOneOfEach(): Promise<Seeded[]> {
	const admin = getAdminClient();
	const seeds: { item: Seeded; row: Record<string, unknown> }[] = [
		{
			item: { kind: 'food', table: 'food_log', id: crypto.randomUUID(), name: 'E2E porridge' },
			row: { user_id: user.id, item_name: 'E2E porridge', meal_slot: 'breakfast', calories: 350, started_at: noonOnBrowserDay(-2) },
		},
		{
			item: { kind: 'gym_workout', table: 'gym_workouts', id: crypto.randomUUID(), name: 'E2E push day' },
			row: { user_id: user.id, title: 'E2E push day', started_at: noonOnBrowserDay(-3) },
		},
		{
			item: { kind: 'gym_routine', table: 'gym_routines', id: crypto.randomUUID(), name: 'E2E full body' },
			row: { author_id: user.id, title: 'E2E full body' },
		},
		{
			item: { kind: 'session_plan', table: 'session_plans', id: crypto.randomUUID(), name: 'E2E slow flow' },
			row: { author_id: user.id, title: 'E2E slow flow' },
		},
	];
	const client = await getUserClient(user);
	for (const { item, row } of seeds) {
		const { error } = await admin.from(item.table).insert({ id: item.id, ...row });
		if (error) throw error;
		const { error: moveError } = await client.rpc('move_to_trash', { p_kind: item.kind, p_id: item.id });
		if (moveError) throw moveError;
	}
	return seeds.map((s) => s.item);
}

/// Rows only the list reads, so their content can stay empty.
async function plantTrash(count: number, deletedAt: (i: number) => string): Promise<void> {
	const { error } = await getAdminClient().from('deleted_items').insert(
		Array.from({ length: count }, (_, i) => ({
			user_id: user.id,
			item_kind: 'food',
			item_id: crypto.randomUUID(),
			name: `E2E snack ${i + 1}`,
			content: {},
			deleted_at: deletedAt(i),
		})),
	);
	if (error) throw error;
}

const liveCount = (item: Seeded) =>
	readCount(
		`the live ${item.kind}`,
		getAdminClient().from(item.table).select('id', { count: 'exact', head: true }).eq('id', item.id),
	);

const inTrash = () =>
	readCount(
		'the trash',
		getAdminClient().from('deleted_items').select('item_id', { count: 'exact', head: true }).eq('user_id', user.id),
	);

const row = (page: Page, name: string) => page.getByTestId('deleted-item').filter({ hasText: name });

test.describe('/settings/account/deleted — Recently deleted', () => {
	test.describe.configure({ mode: 'serial', timeout: 60_000 });

	test.beforeAll(async ({}, testInfo) => {
		[user] = await createSagaUsers(1, {
			displayNames: ['Trash Tester'],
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

	test('all four kinds are listed newest first, and a restore puts each back under its own id', async () => {
		const items = await trashOneOfEach();
		await page.goto('/settings/account');
		await page.getByTestId('your-data-deleted').click();
		await expect(page).toHaveURL(/\/settings\/account\/deleted$/);

		const rows = page.getByTestId('deleted-item');
		await expect(rows).toHaveCount(4);
		await expect(rows.nth(0)).toContainText('E2E slow flow');
		await expect(rows.nth(0)).toContainText('Session plan');
		await expect(rows.nth(1)).toContainText('Gym routine');
		await expect(rows.nth(2)).toContainText('Gym workout');
		await expect(rows.nth(3)).toContainText('Food entry');
		await expect(rows.nth(3).getByTestId('deleted-time-left')).toHaveText('28 days left');

		for (const item of items) {
			await page.getByRole('button', { name: `Restore ${item.name}`, exact: true }).click();
			await expect(page.getByTestId('toast-live-polite')).toContainText(`${item.name} is restored.`);
			await expect(row(page, item.name)).toHaveCount(0);
			expect(await liveCount(item)).toBe(1);
		}
		await expect(page.getByTestId('deleted-empty')).toBeVisible();
		expect(await inTrash()).toBe(0);
	});

	test('delete for good asks first, and Cancel keeps the item', async () => {
		const [, workout] = await trashOneOfEach();
		await page.goto('/settings/account/deleted');
		const erase = page.getByRole('button', { name: `Delete for good ${workout.name}`, exact: true });

		await erase.click();
		const dialog = page.getByTestId('deleted-confirm');
		await expect(dialog).toContainText(`Delete ${workout.name} for good?`);
		await expect(dialog).toContainText("can't get it back");
		await dialog.getByRole('button', { name: 'Cancel' }).click();
		await expect(dialog).toHaveCount(0);
		await expect(erase).toBeFocused();
		expect(await inTrash()).toBe(4);

		await erase.click();
		await dialog.getByRole('button', { name: 'Delete for good' }).click();
		await expect(page.getByTestId('toast-live-polite')).toContainText(`${workout.name} is deleted for good.`);
		await expect(row(page, workout.name)).toHaveCount(0);
		// Newest first, so the food entry moved up into the workout's place.
		await expect(page.getByRole('button', { name: 'Restore E2E porridge', exact: true })).toBeFocused();
		expect(await inTrash()).toBe(3);
		expect(await liveCount(workout)).toBe(0);
	});

	test('a conflict says why, keeps the item and overwrites nothing', async () => {
		const [, , routine] = await trashOneOfEach();
		const { error } = await getAdminClient()
			.from('gym_routines')
			.insert({ id: routine.id, author_id: user.id, title: 'E2E newer copy' });
		if (error) throw error;
		await page.goto('/settings/account/deleted');

		await row(page, routine.name).getByTestId('deleted-restore').click();
		await expect(row(page, routine.name).getByRole('alert')).toContainText('something you added later took its place');
		await expect(row(page, routine.name).getByTestId('deleted-restore')).toBeFocused();
		const live = await readRow(
			'the live routine',
			getAdminClient().from('gym_routines').select('title').eq('id', routine.id).single(),
		);
		expect(live.title).toBe('E2E newer copy');
		expect(await inTrash()).toBe(4);
	});

	test('an item already gone, or already back, is said to be so and leaves the list', async () => {
		const [food, workout, routine] = await trashOneOfEach();
		await page.goto('/settings/account/deleted');
		await expect(page.getByTestId('deleted-item')).toHaveCount(4);

		const client = await getUserClient(user);
		for (const gone of [food, routine]) {
			const { error } = await client.rpc('delete_for_good', { p_kind: gone.kind, p_id: gone.id });
			if (error) throw error;
		}
		const { error } = await client.rpc('restore_deleted_item', { p_kind: workout.kind, p_id: workout.id });
		if (error) throw error;
		expect(await inTrash()).toBe(1);

		const toasts = page.getByTestId('toast-live-polite');
		await row(page, food.name).getByTestId('deleted-restore').click();
		await expect(toasts).toContainText(`${food.name} can't be restored.`);
		await expect(row(page, food.name)).toHaveCount(0);

		await row(page, workout.name).getByTestId('deleted-restore').click();
		await expect(toasts).toContainText(`${workout.name} was already restored.`);

		await row(page, routine.name).getByTestId('deleted-delete').click();
		await page.getByTestId('deleted-confirm').getByRole('button', { name: 'Delete for good' }).click();
		await expect(toasts).toContainText(`${routine.name} is no longer in Recently deleted.`);
		await expect(page.getByTestId('deleted-item')).toHaveCount(1);
	});

	test('the list pages, and an item part-way through its time says how long is left', async () => {
		await plantTrash(21, (i) => browserDayAt(-10, 12, 59 - i));
		await page.goto('/settings/account/deleted');
		const rows = page.getByTestId('deleted-item');
		await expect(rows).toHaveCount(20);
		await expect(rows.first().getByTestId('deleted-time-left')).toHaveText(/^1[89] days left$/);

		await page.getByTestId('deleted-load-more').click();
		await expect(rows).toHaveCount(21);
		await expect(rows.last()).toContainText('E2E snack 21');
		await expect(rows.last().getByTestId('deleted-restore')).toBeFocused();
		await expect(page.getByTestId('deleted-load-more')).toHaveCount(0);
	});

	test('both actions clear the tap-target bar and fit a 320 px screen', async () => {
		await plantTrash(1, () => noonOnBrowserDay(-1));
		await page.setViewportSize({ width: 320, height: 640 });
		await page.goto('/settings/account/deleted');
		for (const id of ['deleted-restore', 'deleted-delete']) {
			const box = await page.getByTestId(id).boundingBox();
			expect(box?.height ?? 0).toBeGreaterThan(MIN_TAP_TARGET_PX);
			expect((box?.x ?? 0) + (box?.width ?? 999)).toBeLessThanOrEqual(320);
		}
	});

	test('a run deleted on Strava is not promised to stay once restored', async ({ mockRoute }) => {
		const at = Date.now();
		await mockRoute(page, LIST, (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([
					{
						item_kind: 'run',
						item_id: '00000000-0000-4000-8000-000000000031',
						name: 'Tempo',
						item_date: new Date(at - 86_400_000).toISOString(),
						deleted_at: new Date(at - 3_600_000).toISOString(),
						expires_at: new Date(at + 45 * 3_600_000).toISOString(),
						gone_on_strava: true,
					},
				]),
			}),
		);
		await mockRoute(page, '**/rest/v1/rpc/restore_deleted_item*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: '"restored"' }),
		);
		await page.goto('/settings/account/deleted');
		await expect(page.getByTestId('deleted-gone-on-strava')).toContainText('even if you restore it');
		await page.getByTestId('deleted-restore').click();
		await expect(page.getByText(/^Tempo is restored\. .*even if you restore it/)).toBeVisible();
	});

	test('a failed read is not an empty list, and Try again reads it', async ({ mockRoute }) => {
		await plantTrash(1, () => noonOnBrowserDay(-1));
		let fail = true;
		await mockRoute(page, LIST, (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.continue(),
		);
		await page.goto('/settings/account/deleted');
		await expect(page.getByTestId('deleted-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('deleted-empty')).toHaveCount(0);

		fail = false;
		await page.getByTestId('deleted-retry').click();
		await expect(page.getByTestId('deleted-item')).toHaveCount(1);
	});

	test('a restore that fails says so on the row and can be tried again', async ({ mockRoute }) => {
		const [food] = await trashOneOfEach();
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/restore_deleted_item', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.continue(),
		);
		await page.goto('/settings/account/deleted');
		const restore = row(page, food.name).getByTestId('deleted-restore');
		await restore.click();
		await expect(row(page, food.name).getByRole('alert')).toContainText(`Couldn't restore ${food.name}.`);
		await expect(restore).toBeFocused();

		fail = false;
		await restore.click();
		await expect(row(page, food.name)).toHaveCount(0);
		expect(await liveCount(food)).toBe(1);
	});

	test('a held restore keeps focus and refuses a second press, its own or another row\'s', async ({ mockRoute }) => {
		const [food, workout] = await trashOneOfEach();
		let asked = 0;
		let answer = () => {};
		const held = new Promise<void>((resolve) => (answer = resolve));
		await mockRoute(page, '**/rest/v1/rpc/restore_deleted_item', async (route) => {
			asked++;
			await held;
			await route.continue();
		});
		await page.goto('/settings/account/deleted');
		const restore = row(page, food.name).getByTestId('deleted-restore');
		await restore.focus();
		await page.keyboard.press('Enter');
		await expect(restore).toHaveAttribute('aria-disabled', 'true');
		await expect(restore).toBeFocused();
		await page.keyboard.press('Enter');
		await row(page, workout.name).getByTestId('deleted-restore').click({ force: true });
		await row(page, workout.name).getByTestId('deleted-delete').click({ force: true });
		await expect(page.getByTestId('deleted-confirm')).toHaveCount(0);

		answer();
		await expect(row(page, food.name)).toHaveCount(0);
		await expect(row(page, workout.name)).toHaveCount(1);
		expect(asked).toBe(1);
		expect(await inTrash()).toBe(3);
	});

	test('while the switch is off, nothing leads here and the address says it is not available', async ({ mockRoute }) => {
		await mockRoute(page, LIST, (route) => route.fulfill(SWITCHED_OFF));
		const asked = page.waitForResponse((r) => r.url().includes('/rpc/list_deleted_items'));
		await page.goto('/settings/account');
		await asked;
		await expect(page.getByTestId('your-data-download')).toBeVisible();
		await expect(page.getByTestId('your-data-deleted')).toHaveCount(0);

		await page.goto('/settings/account/deleted');
		await expect(page.getByTestId('deleted-off')).toContainText("Recently deleted isn't available right now");
		await expect(page.getByTestId('deleted-list')).toHaveCount(0);
	});
});
