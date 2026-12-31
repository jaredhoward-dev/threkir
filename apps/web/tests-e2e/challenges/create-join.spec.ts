import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow } from '../fixtures/db-read';

/**
 * Challenges create + join lifecycle (challenges.md).
 * USER_A creates an individual distance challenge via the editor, it appears
 * in My challenges (the creator is NOT auto-joined), then joins it from the
 * detail page. Leave is then a row of the page's More actions menu, never a
 * button on the page, and still asks before it leaves.
 *
 * Also pins the goal field's unit contract (decisions § 758): the author types
 * in their own unit and the editor converts into the metres / seconds / count
 * `challenges.goal_value` stores, so a typed `100` on a distance board is
 * 100 km rather than the 100 metre goal every entrant cleared on their first
 * run. The two refusals `challenges_goal_ck` makes are named inline before the
 * insert, never as a raw 23514.
 */
test.describe('/challenges — create + join', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const created: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of created) {
			await admin.from('challenges').delete().eq('id', id);
		}
		created.length = 0;
	});

	test('create an individual distance challenge, then join it', async ({ page }) => {
		const title = `e2e-challenge ${Date.now()}`;

		await page.goto('/challenges');
		await expect(page.getByRole('heading', { level: 1, name: /Challenges/ })).toBeVisible({
			timeout: 10_000
		});

		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByLabel(/Title/).fill(title);

		// The field names the reader's own unit, so 100 means 100 km.
		await expect(modal.locator('.goal-unit')).toHaveText('km');
		await modal.getByLabel(/Goal/).fill('100');
		await expect(modal.getByText(/Entrants see\s+100(\.00)?\s?km/)).toBeVisible();

		await modal.getByRole('button', { name: /Create challenge/ }).click();

		// Lands on the new challenge's detail page.
		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		// Capture the id for cleanup from the URL.
		const url = new URL(page.url());
		const id = url.pathname.split('/').pop()!;
		created.push(id);

		// The stored figure is the converted one — the whole point of the field.
		const row = await readRow(
			'challenges by id',
			getAdminClient()
				.from('challenges')
				.select('goal_value')
				.eq('id', id)
				.single()
		);
		expect(Number(row.goal_value)).toBe(100_000);

		// Creator is not auto-joined → Join is offered.
		const joinBtn = page.getByRole('button', { name: /^Join$/ });
		await expect(joinBtn).toBeVisible();
		await joinBtn.click();

		// After joining, Leave is a row of the page menu, not a button.
		const trigger = page.getByTestId('challenge-actions-trigger');
		await expect(trigger).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('button', { name: /^Leave$/ })).toHaveCount(0);
		await expect(page.getByTestId('challenge-leave')).toHaveCount(0);

		await trigger.click();
		const leave = page.getByRole('menu', { name: 'More actions' }).getByTestId('challenge-leave');
		await expect(leave).toHaveAccessibleName('Leave');
		await leave.click();
		const dialog = page.getByRole('dialog', { name: 'Leave challenge?' });
		await expect(dialog).toBeVisible({ timeout: 5_000 });
		await dialog.getByRole('button', { name: 'Leave', exact: true }).click();

		await expect(joinBtn).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('challenge-actions')).toHaveCount(0);
	});

	test('create a vert (elevation) challenge', async ({ page }) => {
		const title = `e2e-vert ${Date.now()}`;

		await page.goto('/challenges');
		await expect(page.getByRole('heading', { level: 1, name: /Challenges/ })).toBeVisible({
			timeout: 10_000
		});

		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByLabel(/Title/).fill(title);
		await modal.getByLabel(/Metric/).selectOption({ label: 'Elevation' });
		await expect(modal.locator('.goal-unit')).toHaveText('m');
		await modal.getByLabel(/Goal/).fill('1000');
		await modal.getByRole('button', { name: /Create challenge/ }).click();

		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		const url = new URL(page.url());
		const id = url.pathname.split('/').pop()!;
		created.push(id);

		// The goal renders through formatElevation (km pref → "m"), proving the
		// vert metric flows create → leaderboard display.
		await expect(page.getByText(/1,?000\s?m/).first()).toBeVisible({ timeout: 10_000 });
	});

	test('create a parks challenge: the goal is a count of parks, on the form and on the detail page', async ({
		page
	}) => {
		const title = `e2e-parks ${Date.now()}`;

		await page.goto('/challenges');
		await expect(page.getByRole('heading', { level: 1, name: /Challenges/ })).toBeVisible({
			timeout: 10_000
		});

		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByLabel(/Title/).fill(title);
		await modal.getByLabel(/Metric/).selectOption({ label: 'Parks' });
		// A park tally counts distinct parks (decisions § 2903): the suffix names
		// that unit and nothing converts the typed number.
		await expect(modal.locator('.goal-unit')).toHaveText('parks');
		await modal.getByLabel(/Goal/).fill('3');
		await modal.getByRole('button', { name: /Create challenge/ }).click();

		await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({
			timeout: 10_000
		});

		const url = new URL(page.url());
		const id = url.pathname.split('/').pop()!;
		created.push(id);

		const row = await readRow(
			'challenges by id',
			getAdminClient().from('challenges').select('metric, goal_value').eq('id', id).single()
		);
		expect(row.metric).toBe('parks');
		expect(Number(row.goal_value)).toBe(3);

		// The goal renders through the parks unit label, plural, not as a distance.
		await expect(page.getByText(/\b3 parks\b/).first()).toBeVisible({ timeout: 10_000 });
		await expect(page.getByText(/3\.00 km|3 km\b/)).toHaveCount(0);

		// Joining shows the reader's own park count against the goal in the same unit.
		await page.getByRole('button', { name: /^Join$/ }).click();
		const trigger = page.getByTestId('challenge-actions-trigger');
		await expect(trigger).toBeFocused({ timeout: 10_000 });
		await trigger.click();
		await expect(page.getByTestId('challenge-leave')).toBeVisible();
		await expect(page.getByTestId('challenge-parks-line')).toContainText('0 of 3 parks');
	});

	test('a collection retired while the form was open is refused beside the picker, and another can be picked', async ({
		page
	}) => {
		const admin = getAdminClient();
		const tag = `${Date.now()}`;
		const { data: collection, error } = await admin
			.from('park_collections')
			.insert({ slug: `e2e-retired-${tag}`, title: `E2E retired ${tag}`, rule_park_slugs: [`e2e-none-${tag}`] })
			.select('id')
			.single();
		if (error) throw error;
		try {
			const title = `e2e-retired ${tag}`;
			await page.goto('/challenges/new');
			await page.getByLabel(/Title/).fill(title);
			await page.getByLabel(/Metric/).selectOption('parks');
			const picker = page.getByTestId('challenge-collection');
			await picker.selectOption(collection.id, { timeout: 10_000 });

			const { error: retireError } = await admin
				.from('park_collections')
				.update({ is_active: false })
				.eq('id', collection.id);
			expect(retireError).toBeNull();

			const create = page.getByRole('button', { name: 'Create challenge' });
			await create.click();
			await expect(page.getByTestId('challenge-collection-refused')).toContainText('no longer offered', {
				timeout: 10_000
			});
			await expect(picker).toHaveValue(collection.id);
			await expect(page.getByLabel(/Title/)).toHaveValue(title);

			await picker.selectOption('');
			await expect(page.getByTestId('challenge-collection-refused')).toHaveCount(0);
			await create.click();
			await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 10_000 });
			created.push(new URL(page.url()).pathname.split('/').pop()!);
		} finally {
			await admin.from('park_collections').delete().eq('id', collection.id);
		}
	});

	test('the goal unit follows the metric, and switching metric clears the number', async ({
		page
	}) => {
		await page.goto('/challenges');
		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		const goal = modal.getByLabel(/Goal/);
		await goal.fill('100');
		await expect(modal.locator('.goal-unit')).toHaveText('km');

		// A 100 that meant kilometres must not silently become 100 hours.
		await modal.getByLabel(/Metric/).selectOption({ label: 'Time' });
		await expect(modal.locator('.goal-unit')).toHaveText('h');
		await expect(goal).toHaveValue('');

		// Hours in, seconds stored — the readback is the leaderboard's own
		// rendering of the converted figure.
		await goal.fill('5');
		await expect(modal.getByText(/Entrants see\s+5:00:00/)).toBeVisible();

		await modal.getByLabel(/Metric/).selectOption({ label: 'Active days' });
		await expect(modal.locator('.goal-unit')).toHaveText('days');
		// The window ceiling is stated up front, not only on a refusal.
		await expect(modal.getByText(/At most \d+ active days fit in this window/)).toBeVisible();
	});

	test('a goal the window cannot hold is refused inline, before the insert', async ({ page }) => {
		await page.goto('/challenges');
		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByLabel(/Title/).fill(`e2e-unwinnable ${Date.now()}`);
		await modal.getByLabel(/Metric/).selectOption({ label: 'Active days' });
		// The default window is 30 days, so 400 active days can never be reached.
		await modal.getByLabel(/Goal/).fill('400');
		await modal.getByRole('button', { name: /Create challenge/ }).click();

		await expect(modal.getByRole('alert')).toContainText(/At most \d+ active days/);
		// Still on the list route: nothing was inserted, so nothing navigated.
		await expect(page).toHaveURL(/\/challenges$/);
	});

	test('a zero goal is refused inline — it would complete for everyone', async ({ page }) => {
		await page.goto('/challenges');
		await page.getByRole('button', { name: /Create challenge/ }).click();
		const modal = page.locator('.modal', { hasText: /Create challenge/ });
		await expect(modal).toBeVisible({ timeout: 5_000 });

		await modal.getByLabel(/Title/).fill(`e2e-zero-goal ${Date.now()}`);
		await modal.getByLabel(/Goal/).fill('0');
		await modal.getByRole('button', { name: /Create challenge/ }).click();

		await expect(modal.getByRole('alert')).toContainText(/above zero/);
		await expect(page).toHaveURL(/\/challenges$/);
	});
});
