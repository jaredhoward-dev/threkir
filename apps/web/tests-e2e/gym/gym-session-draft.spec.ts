import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { readCount, readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { pressStep } from '../fixtures/gym_runner';

/**
 * /gym/session/[routineId] — the draft / resume path (decisions.md § 483,
 * brought to web by § 493).
 *
 * Web is the canonical feature surface, but until now a refresh mid-session
 * lost the runner outright: the sets were never persisted before Finish. The
 * runner now durably saves onto a single `gym_workouts` draft row carrying the
 * `gym_session_draft` metadata snapshot, so a force-kill (refresh, tab close)
 * is as resumable as a graceful leave. These cover both entry points — a
 * reload of the session URL, and the /gym resume card — plus the three-way
 * leave prompt that replaced the binary Abandon confirm.
 */

type SeededRoutine = { id: string; title: string; press: string; row: string };

async function seedRoutine(stamp: number): Promise<SeededRoutine> {
	const admin = getAdminClient();
	const title = `E2E Draft ${stamp}`;
	const press = `E2E Draft Press ${stamp}`;
	const row = `E2E Draft Row ${stamp}`;

	const { data: routine, error } = await admin
		.from('gym_routines')
		.insert({ author_id: USER_A.id, title, exercise_count: 2 })
		.select('id')
		.single();
	if (error || !routine) throw error ?? new Error('seed routine failed');
	const routineId = routine.id as string;

	const { data: pressEx } = await admin
		.from('gym_routine_exercises')
		.insert({
			routine_id: routineId,
			exercise_name: press,
			exercise_key: press.trim().toLowerCase(),
			position: 0,
		})
		.select('id')
		.single();
	const { data: rowEx } = await admin
		.from('gym_routine_exercises')
		.insert({
			routine_id: routineId,
			exercise_name: row,
			exercise_key: row.trim().toLowerCase(),
			position: 1,
		})
		.select('id')
		.single();

	// No rest on any set: the rest timer is exercised by gym_session.spec.ts and
	// only gets in the way of the draft assertions here.
	await admin.from('gym_routine_sets').insert([
		{ routine_exercise_id: pressEx!.id, set_index: 0, target_reps_min: 5, target_weight_kg: 60 },
		{ routine_exercise_id: pressEx!.id, set_index: 1, target_reps_min: 5, target_weight_kg: 60 },
		{ routine_exercise_id: rowEx!.id, set_index: 0, target_reps_min: 8, target_weight_kg: 40 },
	]);

	return { id: routineId, title, press, row };
}

async function cleanup(r: SeededRoutine): Promise<void> {
	const admin = getAdminClient();
	await admin.from('gym_workouts').delete().eq('user_id', USER_A.id).eq('title', r.title);
	await admin.from('gym_routines').delete().eq('id', r.id);
}

async function draftRows(title: string) {
	const admin = getAdminClient();
	const { data } = await admin
		.from('gym_workouts')
		.select('id, metadata, duration_s')
		.eq('user_id', USER_A.id)
		.eq('title', title);
	return data ?? [];
}

/// The runner writes durably on a 10 s tick, so the draft appears a beat after
/// the set does. Poll rather than sleep a fixed span.
async function waitForDraft(title: string): Promise<{ id: string; metadata: unknown }> {
	for (let i = 0; i < 30; i++) {
		const rows = await draftRows(title);
		const withDraft = rows.find(
			(r) => (r.metadata as Record<string, unknown> | null)?.gym_session_draft != null,
		);
		if (withDraft) return withDraft as { id: string; metadata: unknown };
		await new Promise((resolve) => setTimeout(resolve, 1000));
	}
	throw new Error(`no gym_session_draft row appeared for "${title}"`);
}

async function startSession(page: Page, routineId: string): Promise<void> {
	await page.goto(`/gym/session/${routineId}`);
	await expect(page.getByTestId('gym-session-runner')).toBeVisible({ timeout: 15_000 });
	await expect(page.getByTestId('gym-exec-band')).toBeVisible();
}

test.describe('/gym/session — draft and resume', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a refresh mid-session resumes where the runner left off', async ({ page }) => {
		// The durable save is on a 10 s tick, so this one waits for real time.
		test.setTimeout(90_000);
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');

			const draft = await waitForDraft(r.title);
			const snapshot = (draft.metadata as Record<string, unknown>).gym_session_draft as {
				results: Array<{ step_index: number; status: string; reps: number | null }>;
			};
			// Only the steps already left behind — the step in hand carries no
			// outcome, or the resume would land a step ahead of the runner.
			expect(snapshot.results).toHaveLength(1);
			expect(snapshot.results[0]).toMatchObject({ step_index: 0, status: 'completed', reps: 5 });

			await page.reload();
			await expect(page.getByTestId('gym-session-runner')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');
			await expect(page.getByTestId('gym-exec-band')).toContainText(r.press);

			// Finishing from the resumed runner replaces the draft in place: one
			// row, no fork, and the marker is gone because it is no longer in flight.
			await pressStep(page, 'complete');
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-finish-save').click();
			await page.waitForURL(/\/gym\/[0-9a-f-]+$/, { timeout: 15_000 });

			const rows = await draftRows(r.title);
			expect(rows).toHaveLength(1);
			expect(rows[0].id).toBe(draft.id);
			const finished = rows[0].metadata as Record<string, unknown>;
			expect(finished.gym_session_draft).toBeUndefined();
			expect(finished.gym_adherence).toBe('completed');
		} finally {
			await cleanup(r);
		}
	});

	test('leaving keeps a draft the gym page offers to resume', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');

			await page.getByTestId('gym-session-discard').click();
			await expect(page.getByTestId('gym-leave-dialog')).toBeVisible({ timeout: 10_000 });
			await page.getByTestId('gym-leave-keep-draft').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 15_000 });

			await page.goto('/gym');
			const card = page.getByTestId('gym-session-draft-card');
			await expect(card).toBeVisible({ timeout: 15_000 });
			await expect(card).toContainText(r.title);

			await page.getByTestId('gym-draft-resume').click();
			await expect(page.getByTestId('gym-session-runner')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');
		} finally {
			await cleanup(r);
		}
	});

	test('save as is keeps the workout and clears the draft marker', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-discard').click();
			await page.getByTestId('gym-leave-keep-draft').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 15_000 });

			await page.goto('/gym');
			await expect(page.getByTestId('gym-session-draft-card')).toBeVisible({ timeout: 15_000 });
			await page.getByTestId('gym-draft-save-as-is').click();
			await expect(page.getByTestId('gym-session-draft-card')).toHaveCount(0, { timeout: 15_000 });

			const rows = await draftRows(r.title);
			expect(rows).toHaveLength(1);
			const metadata = rows[0].metadata as Record<string, unknown>;
			// The routine link is real and survives; no adherence verdict is
			// claimed, because the session never ran to completion.
			expect(metadata.routine_id).toBe(r.id);
			expect(metadata.gym_session_draft).toBeUndefined();
			expect(metadata.gym_adherence).toBeUndefined();
		} finally {
			await cleanup(r);
		}
	});

	test('discarding the draft from the gym card deletes the row', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-discard').click();
			await page.getByTestId('gym-leave-keep-draft').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 15_000 });

			await page.goto('/gym');
			await expect(page.getByTestId('gym-session-draft-card')).toBeVisible({ timeout: 15_000 });
			await page.getByTestId('gym-draft-discard').click();
			const dialog = page.getByTestId('gym-draft-discard-dialog');
			await expect(dialog).toBeVisible({ timeout: 10_000 });
			await dialog.getByRole('button', { name: 'Discard', exact: true }).click();

			await expect(page.getByTestId('gym-session-draft-card')).toHaveCount(0, { timeout: 15_000 });
			expect(await draftRows(r.title)).toHaveLength(0);
		} finally {
			await cleanup(r);
		}
	});

	// A draft from before drafts carried their own steps needs its routine to resume.
	async function seedOldDraft(r: SeededRoutine): Promise<void> {
		const { error } = await getAdminClient()
			.from('gym_workouts')
			.insert({
				user_id: USER_A.id,
				title: r.title,
				started_at: new Date().toISOString(),
				metadata: { routine_id: r.id, gym_session_draft: { saved_at: new Date().toISOString(), results: [] } },
			});
		if (error) throw error;
	}

	test('an old draft whose routine has 100 newer ones above it still resumes', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		const admin = getAdminClient();
		const newer = `E2E Newer ${Date.now()}`;
		try {
			await admin.from('gym_routines').update({ last_modified_at: '2020-01-01T00:00:00Z' }).eq('id', r.id);
			const { error } = await admin.from('gym_routines').insert(
				Array.from({ length: 100 }, () => ({ author_id: USER_A.id, title: newer, exercise_count: 0 })),
			);
			if (error) throw error;
			await seedOldDraft(r);

			await page.goto('/gym');
			await expect(page.getByTestId('gym-session-draft-card')).toContainText(r.title, { timeout: 15_000 });
			await page.getByTestId('gym-draft-resume').click();
			await expect(page.getByTestId('gym-session-runner')).toBeVisible({ timeout: 15_000 });
		} finally {
			await admin.from('gym_routines').delete().eq('author_id', USER_A.id).eq('title', newer);
			await cleanup(r);
		}
	});

	test('an old draft whose routine is gone can be saved, and says why it cannot resume', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		try {
			await seedOldDraft(r);
			const { error } = await getAdminClient().from('gym_routines').delete().eq('id', r.id);
			if (error) throw error;

			await page.goto('/gym');
			const card = page.getByTestId('gym-session-draft-card');
			await expect(card).toContainText(r.title, { timeout: 15_000 });
			await expect(page.getByTestId('gym-draft-routine-gone')).toBeVisible();
			await expect(page.getByTestId('gym-draft-resume')).toHaveCount(0);
			await expect(page.getByTestId('gym-draft-discard')).toBeVisible();

			await page.getByTestId('gym-draft-save-as-is').click();
			await expect(card).toHaveCount(0, { timeout: 15_000 });
			const rows = await draftRows(r.title);
			expect(rows).toHaveLength(1);
			expect((rows[0].metadata as Record<string, unknown>).gym_session_draft).toBeUndefined();
		} finally {
			await cleanup(r);
		}
	});

	test('navigating away mid-session prompts before the runner is lost', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');

			await page.getByRole('link', { name: /Back to routines/ }).click();
			const dialog = page.getByTestId('gym-leave-dialog');
			await expect(dialog).toBeVisible({ timeout: 10_000 });

			// Keep going stays put with the runner exactly where it was.
			await dialog.getByRole('button', { name: 'Keep going' }).click();
			await expect(dialog).toHaveCount(0);
			await expect(page).toHaveURL(new RegExp(`/gym/session/${r.id}`));
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');
		} finally {
			await cleanup(r);
		}
	});

	test('a failed keep-draft save keeps the runner put instead of losing the session', async ({
		page
	}) => {
		// leaveKeepingDraft awaited a save whose failure was swallowed to
		// console.error, then departed regardless. Offline — or before the
		// first 10 s autosave tick has landed — the runner asked to KEEP the
		// draft and the entire session vanished with no feedback.
		const r = await seedRoutine(Date.now());
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');

			// Fail every first save so the draft cannot land.
			await page.route('**/rest/v1/rpc/create_gym_workout*', (route) =>
				route.fulfill({ status: 500, body: 'boom' })
			);

			await page.getByTestId('gym-session-discard').click();
			await expect(page.getByTestId('gym-leave-dialog')).toBeVisible({ timeout: 10_000 });
			await page.getByTestId('gym-leave-keep-draft').click();

			// Still on the session, with the failure stated and the logged set
			// intact — not navigated away with the work thrown out.
			await expect(page.getByTestId('gym-leave-save-failed')).toBeVisible({
				timeout: 15_000
			});
			await expect(page).toHaveURL(new RegExp(`/gym/session/${r.id}`));
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3');

			// Recovering the connection and retrying departs as it should.
			await page.unroute('**/rest/v1/rpc/create_gym_workout*');
			await page.getByTestId('gym-leave-keep-draft').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 15_000 });

			await page.goto('/gym');
			await expect(page.getByTestId('gym-session-draft-card')).toBeVisible({
				timeout: 15_000
			});
		} finally {
			await cleanup(r);
		}
	});

	test('a session finished on another device keeps the sets of both, and says so', async ({ page }) => {
		// Two autosaves, each on the 10 s tick.
		test.setTimeout(90_000);
		const r = await seedRoutine(Date.now());
		const admin = getAdminClient();
		try {
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			const draft = await waitForDraft(r.title);
			const { error } = await admin
				.from('gym_workouts')
				.update({
					metadata: { routine_id: r.id, gym_adherence: 'partial' },
					last_modified_at: new Date().toISOString(),
				})
				.eq('id', draft.id);
			if (error) throw error;
			await admin
				.from('gym_sets')
				.insert({ workout_id: draft.id, set_index: 1, exercise_name: 'Phone curl', reps: 9 });

			await expect(page.getByTestId('gym-finished-elsewhere')).toBeVisible({ timeout: 25_000 });
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-discard').click();
			await expect(page.getByTestId('gym-leave-discard')).toHaveCount(0);
			await page.getByTestId('gym-leave-keep-draft').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 15_000 });

			const sets = await readRows(
				'the sets of the workout',
				admin.from('gym_sets').select('exercise_name').eq('workout_id', draft.id).order('set_index')
			);
			expect(sets.map((s) => s.exercise_name).sort()).toEqual([r.press, r.press, 'Phone curl'].sort());
			const [kept] = await draftRows(r.title);
			expect(kept.metadata).toEqual({ routine_id: r.id, gym_adherence: 'partial' });
		} finally {
			await cleanup(r);
		}
	});

	test('a workout edited here and on another device keeps the sets of both', async ({ page }) => {
		const r = await seedRoutine(Date.now());
		const admin = getAdminClient();
		try {
			const { data: workout, error } = await admin
				.from('gym_workouts')
				.insert({ user_id: USER_A.id, title: r.title, started_at: new Date().toISOString() })
				.select('id')
				.single();
			if (error) throw error;
			await admin
				.from('gym_sets')
				.insert({ workout_id: workout.id, set_index: 0, exercise_name: r.press, reps: 5 });
			await page.goto(`/gym/${workout.id}`);
			await page.getByRole('button', { name: 'Edit', exact: true }).click();
			const reps = page.getByRole('dialog').getByLabel('Reps').first();
			await expect(reps).toHaveValue('5');

			await admin
				.from('gym_sets')
				.insert({ workout_id: workout.id, set_index: 1, exercise_name: r.row, reps: 8 });
			await admin
				.from('gym_workouts')
				.update({ last_modified_at: new Date().toISOString() })
				.eq('id', workout.id);

			await reps.fill('6');
			await page.getByRole('dialog').getByRole('button', { name: 'Save workout' }).click();
			await expect(page.getByRole('dialog')).toHaveCount(0);
			const sets = await readRows(
				'the sets of the workout',
				admin.from('gym_sets').select('exercise_name, reps').eq('workout_id', workout.id).order('set_index')
			);
			expect(sets).toEqual([
				{ exercise_name: r.press, reps: 6 },
				{ exercise_name: r.row, reps: 8 },
			]);
		} finally {
			await cleanup(r);
		}
	});

	test('a first save that reaches the server after the tab closed adds no second workout', async ({
		page,
		request,
		mockRoute,
	}) => {
		// The first autosave comes on the 10 s tick and holds its turn for 15 s.
		test.setTimeout(90_000);
		const r = await seedRoutine(Date.now());
		let stalled: { url: string; headers: Record<string, string>; body: string } | null = null;
		try {
			await mockRoute(page, '**/rest/v1/rpc/create_gym_workout*', async (route) => {
				const sent = route.request();
				if (stalled) return route.continue();
				// Never answered: this is the request still out when the tab goes.
				stalled = { url: sent.url(), headers: await sent.allHeaders(), body: sent.postData() ?? '' };
			});
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect.poll(() => stalled !== null, { timeout: 20_000 }).toBe(true);

			await pressStep(page, 'complete');
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-finish-save').click();
			await page.waitForURL(/\/gym\/[0-9a-f-]+$/, { timeout: 30_000 });
			await page.close();

			const { url, headers, body } = stalled!;
			const late = await request.post(url, {
				headers: {
					apikey: headers['apikey'],
					authorization: headers['authorization'],
					prefer: headers['prefer'],
					'content-type': 'application/json',
				},
				data: body,
			});
			expect(await late.json()).toMatchObject({ status: 'changed' });

			const rows = await draftRows(r.title);
			expect(rows).toHaveLength(1);
			const kept = rows[0].metadata as Record<string, unknown>;
			expect(kept.gym_session_draft).toBeUndefined();
			expect(kept.gym_adherence).toBe('completed');
		} finally {
			await cleanup(r);
		}
	});

	test('a page reloaded while its first save has no answer goes on with that session', async ({
		page,
		mockRoute,
	}) => {
		test.setTimeout(90_000);
		const r = await seedRoutine(Date.now());
		let lost = false;
		try {
			await mockRoute(page, '**/rest/v1/rpc/create_gym_workout*', async (route) => {
				if (lost) return route.continue();
				lost = true;
				await route.fetch();
				await route.abort();
			});
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect.poll(() => lost, { timeout: 20_000 }).toBe(true);
			await waitForDraft(r.title);

			await page.reload();
			await expect(page.getByTestId('gym-exec-band')).toContainText('Set 2/3', { timeout: 15_000 });
			await pressStep(page, 'complete');
			await pressStep(page, 'complete');
			await page.getByTestId('gym-session-finish-save').click();
			await page.waitForURL(/\/gym\/[0-9a-f-]+$/, { timeout: 30_000 });

			const rows = await draftRows(r.title);
			expect(rows).toHaveLength(1);
			expect((rows[0].metadata as Record<string, unknown>).gym_session_draft).toBeUndefined();
		} finally {
			await cleanup(r);
		}
	});

	test('a first save that lands after a discard leaves the copy in Recently deleted and no workout', async ({
		page,
		mockRoute,
	}) => {
		// The first autosave holds its turn for 15 s, and the next one stores the session.
		test.setTimeout(120_000);
		const r = await seedRoutine(Date.now());
		const admin = getAdminClient();
		let held = false;
		let letGo = () => {};
		const released = new Promise<void>((resolve) => (letGo = resolve));
		let sessionId = '';
		try {
			await mockRoute(page, '**/rest/v1/rpc/create_gym_workout*', async (route) => {
				if (held) return route.continue();
				held = true;
				sessionId = (route.request().postDataJSON() as { p_workout: { id: string } }).p_workout.id;
				await released;
				await route.continue();
			});
			await startSession(page, r.id);
			await pressStep(page, 'complete');
			await expect.poll(() => held, { timeout: 20_000 }).toBe(true);
			await waitForDraft(r.title);

			await page.getByTestId('gym-session-discard').click();
			await page.getByTestId('gym-leave-discard').click();
			await page.waitForURL(new RegExp(`/gym/routines/${r.id}$`), { timeout: 30_000 });
			const trashed = () =>
				readCount(
					'the trash',
					admin.from('deleted_items').select('item_id', { count: 'exact', head: true }).eq('item_id', sessionId),
				);
			expect(await trashed()).toBe(1);
			expect(await draftRows(r.title)).toHaveLength(0);

			// The id is in Recently deleted, so the database stores no second row
			// under it and the copy the runner can restore stays the only one.
			const late = page.waitForResponse((res) => res.url().includes('/rest/v1/rpc/create_gym_workout'));
			letGo();
			expect(await (await late).json()).toEqual({ status: 'gone' });
			expect(await draftRows(r.title)).toHaveLength(0);
			expect(await trashed()).toBe(1);
		} finally {
			letGo();
			await cleanup(r);
			if (sessionId) await admin.from('deleted_items').delete().eq('item_id', sessionId);
		}
	});
});
