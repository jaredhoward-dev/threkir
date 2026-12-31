import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { readRow, readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { setUserSetting } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';
import { pressStep } from '../fixtures/gym_runner';

/**
 * /gym/routines/[id]/edit — a saved routine opened in the create form
 * (issue #1684 P4.5a, decisions § 3161).
 *
 * The contract: the edit shows on the routine page, a workout already logged
 * from the routine is untouched, a save over an older copy is refused with
 * everything typed still there, and only the author is offered the edit.
 */

type Seeded = { id: string; title: string; squat: string; row: string };

test.describe('/gym/routines/[id]/edit', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const routineIds: string[] = [];
	const workoutIds: string[] = [];

	async function seed(author = USER_A.id, isPublic = false): Promise<Seeded> {
		const admin = getAdminClient();
		const stamp = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const title = `E2E Edit ${stamp}`;
		const squat = `E2E Edit Squat ${stamp}`;
		const row = `E2E Edit Row ${stamp}`;
		const { data: routine, error } = await admin
			.from('gym_routines')
			.insert({ author_id: author, title, exercise_count: 2, is_public_template: isPublic })
			.select('id')
			.single();
		if (error) throw error;
		routineIds.push(routine.id);
		const { data: exercises, error: exError } = await admin
			.from('gym_routine_exercises')
			.insert([
				{ routine_id: routine.id, exercise_name: squat, position: 0 },
				{ routine_id: routine.id, exercise_name: row, position: 1 },
			])
			.select('id, position')
			.order('position');
		if (exError) throw exError;
		const { error: setError } = await admin.from('gym_routine_sets').insert([
			{ routine_exercise_id: exercises[0].id, set_index: 0, target_reps_min: 5, target_weight_kg: 60 },
			{ routine_exercise_id: exercises[1].id, set_index: 0, target_reps_min: 8, target_weight_kg: 40 },
		]);
		if (setError) throw setError;
		return { id: routine.id, title, squat, row };
	}

	async function logged(r: Seeded, metadata: Record<string, unknown>, setCount = 2) {
		const admin = getAdminClient();
		const { data, error } = await admin
			.from('gym_workouts')
			.insert({
				user_id: USER_A.id,
				title: r.title,
				started_at: new Date(Date.now() - 3_600_000).toISOString(),
				duration_s: 1200,
				metadata: { routine_id: r.id, ...metadata } as never,
			})
			.select('id')
			.single();
		if (error) throw error;
		workoutIds.push(data.id);
		const { error: setError } = await admin.from('gym_sets').insert([
			{ workout_id: data.id, set_index: 0, exercise_name: r.squat, reps: 5, weight_kg: 60 },
			{ workout_id: data.id, set_index: 1, exercise_name: r.row, reps: 7, weight_kg: 40 },
		].slice(0, setCount));
		if (setError) throw setError;
		return data.id;
	}

	async function workoutAsStored(id: string) {
		const admin = getAdminClient();
		return {
			workout: await readRow('the workout', admin.from('gym_workouts').select('*').eq('id', id).single()),
			sets: await readRows(
				'its sets',
				admin.from('gym_sets').select('*').eq('workout_id', id).order('set_index')
			),
		};
	}

	async function storedTitle(id: string) {
		const r = await readRow(
			'the routine',
			getAdminClient().from('gym_routines').select('title').eq('id', id).single()
		);
		return r.title;
	}

	async function changeElsewhere(id: string, title: string) {
		const { error } = await getAdminClient()
			.from('gym_routines')
			.update({ title, last_modified_at: new Date().toISOString() })
			.eq('id', id);
		if (error) throw error;
	}

	async function openEditor(page: Page, r: Seeded) {
		await page.goto(`/gym/routines/${r.id}`);
		await page.getByTestId('routine-edit').click();
		await page.waitForURL(new RegExp(`/gym/routines/${r.id}/edit$`));
		await expect(page.getByTestId('routine-exercise')).toHaveCount(2);
	}

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of workoutIds.splice(0)) await admin.from('gym_workouts').delete().eq('id', id);
		for (const id of routineIds.splice(0)) await admin.from('gym_routines').delete().eq('id', id);
	});

	test('removing an exercise by keyboard leaves focus on the next remove button', async ({ page }) => {
		const r = await seed();
		await openEditor(page, r);
		const remove = page.getByRole('button', { name: 'Remove exercise' });
		await remove.first().press('Enter');
		await expect(page.getByTestId('routine-exercise')).toHaveCount(1);
		await expect(remove).toBeFocused();
	});

	test('an edit shows on the routine page and leaves a logged workout as it was', async ({ page }) => {
		const r = await seed();
		const workoutId = await logged(r, {
			gym_adherence: 'partial',
			gym_step_results: [
				{
					exercise_key: r.row.toLowerCase(),
					step_index: 1,
					set_index: 0,
					status: 'partial',
					target_reps_min: 8,
					target_weight_kg: 40,
					actual_reps: 7,
					actual_weight_kg: 40,
				},
			],
		});
		const before = await workoutAsStored(workoutId);

		await openEditor(page, r);
		await expect(page.getByTestId('routine-title')).toHaveValue(r.title);
		await page.getByTestId('routine-title').fill(`${r.title} v2`);
		await page.getByTestId('routine-notes').fill('Slow on the way down');

		// Move the squat below the row, then remove the row.
		await page.getByTestId('routine-move-down').first().click();
		await expect(page.getByTestId('routine-exercise-name').nth(1)).toHaveValue(r.squat);
		await expect(page.getByTestId('routine-move-up').nth(1)).toBeFocused();
		await page
			.getByTestId('routine-exercise')
			.first()
			.getByRole('button', { name: 'Remove exercise' })
			.click();
		await expect(page.getByTestId('routine-exercise')).toHaveCount(1);
		await page.getByTestId('routine-set-weight').fill('70');

		await page.getByTestId('routine-add-exercise').click();
		await page.getByTestId('routine-exercise-name').nth(1).fill('E2E Edit Plank');
		await page.getByTestId('routine-modality').nth(1).selectOption('time');
		await page.getByTestId('routine-set-duration').fill('45');
		await page.getByTestId('routine-save').click();

		await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
		await expect(page.getByRole('heading', { name: `${r.title} v2` })).toBeVisible();
		await expect(page.getByText('Slow on the way down')).toBeVisible();
		const list = page.getByTestId('routine-exercises').getByRole('listitem');
		await expect(list).toHaveCount(2);
		await expect(list.nth(0)).toContainText(r.squat);
		await expect(list.nth(0)).toContainText('5 × 70 kg');
		await expect(list.nth(1)).toContainText('E2E Edit Plank');

		expect(await workoutAsStored(workoutId)).toEqual(before);
		await page.goto(`/gym/${workoutId}`);
		await expect(page.getByText(r.row).first()).toBeVisible();
	});

	test('a save over an older copy is refused, and nothing typed is lost', async ({ page }) => {
		const r = await seed();
		await openEditor(page, r);
		await changeElsewhere(r.id, 'From elsewhere');

		const title = page.getByTestId('routine-title');
		await title.fill('Typed here');
		await page.getByTestId('routine-save').click();
		await expect(page.getByTestId('routine-conflict')).toBeVisible();
		await expect(title).toHaveValue('Typed here');
		expect(await storedTitle(r.id)).toBe('From elsewhere');

		await page.getByTestId('routine-load-latest').click();
		await expect(title).toHaveValue('From elsewhere');
		await expect(page.getByTestId('routine-conflict')).toHaveCount(0);

		await changeElsewhere(r.id, 'Changed again');
		await title.fill('Typed again');
		await page.getByTestId('routine-save').click();
		await page.getByTestId('routine-keep-mine').click();
		await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
		expect(await storedTitle(r.id)).toBe('Typed again');
	});

	test('a failed save says so and keeps the form', async ({ page, mockRoute }) => {
		const r = await seed();
		await openEditor(page, r);
		await mockRoute(page, '**/rest/v1/rpc/save_gym_routine*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
		);
		await page.getByTestId('routine-title').fill('Not saved');
		await page.getByTestId('routine-save').click();
		await expect(page.getByText("Couldn't save routine.")).toBeVisible();
		await expect(page.getByTestId('routine-title')).toHaveValue('Not saved');
		expect(await storedTitle(r.id)).toBe(r.title);
	});

	test('nothing can be typed or left behind while a save or a reload is out', async ({
		page,
		mockRoute,
	}) => {
		const r = await seed();
		await openEditor(page, r);
		const title = page.getByTestId('routine-title');

		let release = () => {};
		let held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, '**/rest/v1/rpc/save_gym_routine*', async (route) => {
			await held;
			await route.continue();
		});
		await changeElsewhere(r.id, 'From elsewhere');
		await title.fill('Typed here');
		await page.getByTestId('routine-save').click();
		await expect(title).toBeDisabled();
		await expect(page.getByTestId('routine-add-exercise')).toBeDisabled();
		await page.locator('.page-head-back').click();
		await expect(page).toHaveURL(new RegExp(`/gym/routines/${r.id}/edit$`));
		release();
		await expect(page.getByTestId('routine-conflict')).toBeVisible();
		await expect(title).toBeEnabled();
		await expect(title).toHaveValue('Typed here');

		held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, /\/rest\/v1\/gym_routines\?/, async (route) => {
			await held;
			await route.continue();
		});
		await page.getByTestId('routine-load-latest').click();
		await expect(title).toBeDisabled();
		release();
		await expect(title).toBeEnabled();
		await expect(title).toHaveValue('From elsewhere');

		await title.fill('Saved at last');
		await page.getByTestId('routine-save').click();
		await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
		expect(await storedTitle(r.id)).toBe('Saved at last');
	});

	test('a failed read is an error, not a missing routine', async ({ page, mockRoute }) => {
		const r = await seed(USER_B.id, true);
		await mockRoute(page, '**/rest/v1/public_gym_routines*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
		);
		await page.goto(`/gym/routines/${r.id}`);
		await expect(page.getByTestId('routine-load-error')).toBeVisible();
		await expect(page.getByText('Routine not found.')).toHaveCount(0);
	});

	test('leaving with changes asks first, and leaving without them does not', async ({ page }) => {
		const r = await seed();
		await openEditor(page, r);
		await page.getByTestId('routine-title').fill('Half typed');
		await page.getByRole('button', { name: 'Cancel', exact: true }).click();
		const dialog = page.getByTestId('unsaved-changes-dialog');
		await expect(dialog).toBeVisible();
		await dialog.getByRole('button', { name: 'Cancel' }).click();
		await expect(page.getByTestId('routine-title')).toHaveValue('Half typed');

		await page.getByTestId('routine-title').fill(r.title);
		await page.getByRole('button', { name: 'Cancel', exact: true }).click();
		await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
	});

	test('in pounds, saving another change keeps the exact load', async ({ page }) => {
		const r = await seed();
		await setUserSetting(USER_A.id, 'weight_unit', 'lbs');
		try {
			// Cold, so the unit preference lands around the time the form is drawn.
			await page.goto(`/gym/routines/${r.id}/edit`);
			await expect(page.getByTestId('routine-set-weight').first()).toHaveValue('132.3');
			await page.getByTestId('routine-title').fill('Pounds');
			await page.getByTestId('routine-save').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
			const sets = await readRows(
				'planned sets',
				getAdminClient()
					.from('gym_routine_sets')
					.select('target_weight_kg, gym_routine_exercises!inner(routine_id)')
					.eq('gym_routine_exercises.routine_id', r.id)
					.order('target_weight_kg')
			);
			expect(sets.map((s) => s.target_weight_kg)).toEqual([40, 60]);
		} finally {
			await setUserSetting(USER_A.id, 'weight_unit', 'kg');
		}
	});

	test("someone else's routine offers no edit, by link or by address", async ({ page }) => {
		const r = await seed(USER_B.id, true);
		await page.goto(`/gym/routines/${r.id}`);
		await expect(page.getByRole('heading', { name: r.title })).toBeVisible();
		await expect(page.getByTestId('routine-edit')).toHaveCount(0);

		await page.goto(`/gym/routines/${r.id}/edit`);
		await expect(page.getByTestId('routine-edit-not-yours')).toBeVisible();
		await expect(page.getByTestId('routine-save')).toHaveCount(0);
	});

	const completed = { status: 'completed', rpe: null, duration_s: null, distance_m: null };
	const oldDraft = {
		saved_at: new Date().toISOString(),
		results: [
			{ ...completed, step_index: 0, reps: 5, weight_kg: 60 },
			{ ...completed, step_index: 1, reps: 7, weight_kg: 40 },
		],
	};

	async function swapExercises(page: Page, r: Seeded) {
		await openEditor(page, r);
		await page.getByTestId('routine-move-down').first().click();
		await page.getByTestId('routine-save').click();
		await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`));
	}

	test('an unfinished workout saved by an older app is kept, not replayed onto other exercises', async ({
		page,
	}) => {
		const r = await seed();
		const workoutId = await logged(r, { gym_session_draft: oldDraft });
		const before = await workoutAsStored(workoutId);

		await swapExercises(page, r);
		await page.goto(`/gym/session/${r.id}`);
		await expect(page.getByTestId('session-draft-outdated')).toBeVisible();
		await expect(page.getByTestId('gym-session-runner')).toHaveCount(0);
		await page.getByTestId('session-draft-save-as-is').click();
		await page.waitForURL(new RegExp(`/gym/${workoutId}$`));

		const after = await workoutAsStored(workoutId);
		expect(after.sets.map((s) => [s.exercise_name, s.reps, s.weight_kg])).toEqual(
			before.sets.map((s) => [s.exercise_name, s.reps, s.weight_kg])
		);
		expect(after.workout.metadata).toEqual({ routine_id: r.id });
	});

	test('the edit page offers to save an unfinished workout first', async ({ page }) => {
		const r = await seed();
		const workoutId = await logged(r, { gym_session_draft: oldDraft });
		await openEditor(page, r);
		const notice = page.getByTestId('routine-edit-unfinished');
		await expect(notice).toContainText('2 sets');
		await notice.getByTestId('routine-edit-save-as-is').click();
		await expect(notice).toHaveCount(0);
		expect((await workoutAsStored(workoutId)).workout.metadata).toEqual({ routine_id: r.id });
	});

	test('when the unfinished workout cannot be read, both pages say so and offer Retry', async ({
		page,
		mockRoute,
	}) => {
		const r = await seed();
		const workoutId = await logged(r, { gym_session_draft: oldDraft });
		let failing = true;
		await mockRoute(page, /\/rest\/v1\/gym_workouts\?.*gym_session_draft/, (route) =>
			failing
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.fallback()
		);

		await page.goto(`/gym/routines/${r.id}/edit`);
		const editError = page.getByTestId('routine-edit-load-error');
		await expect(editError).toBeVisible();
		await expect(page.getByTestId('routine-save')).toHaveCount(0);
		failing = false;
		await editError.getByRole('button').click();
		await expect(page.getByTestId('routine-edit-unfinished')).toBeVisible();
		await expect(page.getByRole('heading', { level: 1 })).toBeFocused();

		failing = true;
		await page.goto(`/gym/session/${r.id}`);
		const sessionError = page.getByTestId('session-load-error');
		await expect(sessionError).toBeVisible();
		await expect(page.getByTestId('gym-session-runner')).toHaveCount(0);
		failing = false;
		await sessionError.getByRole('button').click();
		await expect(page.getByTestId('gym-exec-band').or(page.getByTestId('gym-session-finish'))).toBeVisible();
		const rows = await readRows(
			'workouts of this routine',
			getAdminClient().from('gym_workouts').select('id').eq('title', r.title)
		);
		expect(rows.map((w) => w.id)).toEqual([workoutId]);
	});

	for (const fate of ['edited', 'deleted'] as const) {
		test(`a session that carries its steps resumes on them after the routine was ${fate}`, async ({
			page,
		}) => {
			const r = await seed();
			const step = (name: string, reps: number, kg: number) => ({
				exercise_name: name,
				exercise_key: name.toLowerCase(),
				set_index: 0,
				set_type: 'working',
				target_reps_min: reps,
				target_weight_kg: kg,
			});
			const gym_session_draft = {
				...oldDraft,
				results: oldDraft.results.slice(0, 1),
				steps: [step(r.squat, 5, 60), step(r.row, 8, 40)],
			};
			// One set, as the draft has: a second would read as another device's, and be kept.
			const workoutId = await logged(r, { gym_session_draft }, 1);
			if (fate === 'edited') await swapExercises(page, r);
			else {
				const { error } = await getAdminClient().from('gym_routines').delete().eq('id', r.id);
				if (error) throw error;
			}

			await page.goto(`/gym/session/${r.id}`);
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/2');
			await expect(page.getByTestId('gym-exec-band')).toContainText(r.row);
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-finish-save').click();
			await page.waitForURL(new RegExp(`/gym/${workoutId}$`));
			const { sets } = await workoutAsStored(workoutId);
			expect(sets.map((s) => [s.exercise_name, s.reps])).toEqual([
				[r.squat, 5],
				[r.row, 8],
			]);
		});
	}

	test("Delete is not offered on someone else's routine, and one that removes nothing says so", async ({
		page,
		mockRoute,
	}) => {
		const theirs = await seed(USER_B.id, true);
		await page.goto(`/gym/routines/${theirs.id}`);
		await expect(page.getByRole('heading', { name: theirs.title })).toBeVisible();
		await expect(page.getByTestId('routine-actions')).toHaveCount(0);

		const mine = await seed();
		await page.goto(`/gym/routines/${mine.id}`);
		// What PostgREST answers when row security refuses the delete.
		await mockRoute(page, /\/rest\/v1\/gym_routines\?/, (route) =>
			route.request().method() === 'DELETE'
				? route.fulfill({ status: 200, contentType: 'application/json', body: '[]' })
				: route.fallback()
		);
		await page.getByTestId('routine-actions-trigger').click();
		await page.getByTestId('routine-delete').click();
		await page
			.getByTestId('routine-delete-dialog')
			.getByRole('button', { name: 'Delete for good', exact: true })
			.click();
		await expect(page.getByText('Couldn’t delete this routine.')).toBeVisible();
		await expect(page).toHaveURL(new RegExp(`/gym/routines/${mine.id}$`));
		await expect(page.getByRole('heading', { name: mine.title })).toBeVisible();
	});
});
