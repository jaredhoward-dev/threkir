import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow, readRows } from '../fixtures/db-read';

/**
 * Session planner P3 (session_planner.md) — create a club-owned session template
 * from the club Templates tab. The single admin "Add template" button links to
 * the unified create hub (/plans/new?club=<id>) where the user picks the kind;
 * choosing "Session plan" mounts the SessionPlanEditor in club-owned mode (the
 * club id flows through), and on save it returns to the Templates tab with the
 * new template listed and the row carrying club_id.
 *
 * USER_A owns Richmond Run Club (admin), so the admin-only button is visible.
 *
 * Publishing a personal plan to the club from its detail page
 * (`publishSessionAsTemplate`) copies the block's rounds and rests, each
 * movement's repeats, rest and side order, and an unnamed rest movement onto
 * the club copy (issues #1654, #1690).
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs — create session template via the hub', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const createdTitles: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const title of createdTitles.splice(0)) {
			try {
				await admin.from('session_plans').delete().eq('title', title);
			} catch (_) {
				/* best-effort */
			}
		}
	});

	test('admin creates a club-owned session template; it lands club_id-set and lists', async ({
		page
	}) => {
		const title = `e2e-club-session-create ${Date.now()}`;
		createdTitles.push(title);

		await page.goto('/clubs/richmond-run-club?tab=templates');

		// One admin "Add template" front door → the create hub, scoped to this club.
		const newBtn = page.getByTestId('new-template');
		await expect(newBtn).toBeVisible({ timeout: 10_000 });
		await newBtn.click();
		await page.waitForURL(new RegExp(`/plans/new\\?.*club=${RICHMOND_CLUB_ID}`), {
			timeout: 10_000
		});

		// Pick the Session-plan kind from the hub chooser; the club id flows
		// through so the editor mounts in club-owned mode.
		await page.getByTestId('kind-session').click();
		const editor = page.locator('.session-editor');
		await expect(editor).toBeVisible({ timeout: 5_000 });
		await editor.getByLabel('Title', { exact: true }).fill(title);
		const card = editor.getByTestId('session-movement').first();
		await card.getByRole('combobox', { name: 'Movement' }).fill('Sun Salutation');
		await card.getByLabel('Seconds', { exact: true }).fill('60');

		await editor.getByRole('button', { name: 'Save', exact: true }).click();

		// A club-owned create returns to the Templates tab it came from, with the
		// new template listed.
		await page.waitForURL(/\/clubs\/richmond-run-club/, { timeout: 10_000 });
		await expect(page.getByRole('link', { name: title })).toBeVisible({ timeout: 10_000 });

		// It persisted as a club-owned plan (club_id set, author = the admin).
		const admin = getAdminClient();
		const rows = await readRows(
			'session_plans by title',
			admin
				.from('session_plans')
				.select('id, club_id, author_id')
				.eq('title', title)
		);
		expect(rows.length).toBe(1);
		expect(rows[0].club_id).toBe(RICHMOND_CLUB_ID);
		expect(rows[0].author_id).toBe(USER_A.id);
	});

	test('publishing a circuit to the club keeps its rounds, rests and wait choice on the template', async ({
		page
	}) => {
		const title = `e2e-club-session-publish ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		createdTitles.push(title);
		const admin = getAdminClient();
		const source = await readRow(
			'personal session plan insert',
			admin
				.from('session_plans')
				.insert({ author_id: USER_A.id, title, discipline: 'Circuit', wait_between_steps: false })
				.select('id')
				.single()
		);
		const block = await readRow(
			'session_plan_blocks insert',
			admin
				.from('session_plan_blocks')
				.insert({
					plan_id: source.id,
					position: 0,
					name: 'Circuit',
					rounds: 2,
					rest_between_s: 30,
					rest_between_rounds_s: 60
				})
				.select('id')
				.single()
		);
		const { error: itemsError } = await admin.from('session_plan_items').insert([
			{ plan_id: source.id, block_id: block.id, position: 0, movement_name: 'Squat', kind: 'reps', reps: 10, duration_s: null, per_side: true, repeats: 3, rest_s: 45, side_order: 'halfway' },
			{ plan_id: source.id, block_id: block.id, position: 1, movement_name: '', kind: 'rest', reps: null, duration_s: 20, per_side: false, repeats: 1, rest_s: null, side_order: 'alternate' },
			{ plan_id: source.id, block_id: block.id, position: 2, movement_name: 'Lunge', kind: 'reps', reps: 8, duration_s: null, per_side: false, repeats: 2, rest_s: 15, side_order: 'alternate' }
		]);
		if (itemsError) throw itemsError;

		await page.goto(`/sessions/${source.id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		await page.getByRole('combobox', { name: 'Publish to a club' }).selectOption(RICHMOND_CLUB_ID);
		await page.getByTestId('session-publish').click();
		await expect(page.getByText('Session published to the club.')).toBeVisible({ timeout: 10_000 });

		const copy = await readRow(
			'club session template by title',
			admin
				.from('session_plans')
				.select('id, wait_between_steps')
				.eq('title', title)
				.eq('club_id', RICHMOND_CLUB_ID)
				.single()
		);
		// Off is not the column default, so a copy that dropped it would read true.
		expect(copy.wait_between_steps).toBe(false);
		const blocks = await readRows(
			'club template blocks',
			admin
				.from('session_plan_blocks')
				.select('id, rounds, rest_between_s, rest_between_rounds_s')
				.eq('plan_id', copy.id)
		);
		expect(blocks).toHaveLength(1);
		expect(blocks[0]).toMatchObject({ rounds: 2, rest_between_s: 30, rest_between_rounds_s: 60 });
		const items = await readRows(
			'club template items',
			admin
				.from('session_plan_items')
				.select('movement_name, kind, duration_s, block_id, per_side, repeats, rest_s, side_order')
				.eq('plan_id', copy.id)
				.order('position')
		);
		expect(items.map((it) => it.kind)).toEqual(['reps', 'rest', 'reps']);
		expect(items.every((it) => it.block_id === blocks[0].id)).toBe(true);
		expect(items[1]).toMatchObject({ movement_name: '', duration_s: 20 });
		// None of these are the column defaults on the first movement.
		expect(items[0]).toMatchObject({ per_side: true, repeats: 3, rest_s: 45, side_order: 'halfway' });
		expect(items[2]).toMatchObject({ repeats: 2, rest_s: 15 });
	});
});
