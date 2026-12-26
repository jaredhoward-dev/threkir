import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { JsonObject } from '#lib/types.ts';
import { mergeGymWorkout, sameGymSets, type GymWorkoutCopy, type MergeSet } from './gym_workout_merge';
import {
	saveGymEdit,
	sessionStillWanted,
	type GymEditServer,
	type StoredGymWorkout,
} from './gym_workout_save';

const set = (name: string, reps: number): MergeSet => ({ exercise_name: name, reps, weight_kg: 50 });
const show = (sets: readonly MergeSet[]) => sets.map((s) => `${s.exercise_name} ${s.reps}`);
const OPEN: JsonObject = { gym_session_draft: { results: [] } };
const DONE: JsonObject = { gym_adherence: 'completed' };

function copy(sets: MergeSet[], row: Partial<GymWorkoutCopy['row']> = {}): GymWorkoutCopy {
	return {
		row: { title: 'Legs', duration_s: 60, notes: null, is_public: false, metadata: {}, ...row },
		sets,
	};
}

/// The account, saving only over the version and the sets named.
class Account implements GymEditServer {
	held: StoredGymWorkout | null = null;
	saves: JsonObject[] = [];
	loseAnswer = false;
	#clock = 0;

	put(c: GymWorkoutCopy): StoredGymWorkout {
		const row = { ...c.row, started_at: 's', last_modified_at: `v${++this.#clock}` };
		return (this.held = { row, sets: c.sets });
	}
	async save(_id: string, seen: StoredGymWorkout | null, patch: JsonObject, sets: readonly MergeSet[] | null) {
		const held = this.held;
		if (!held) return { status: 'gone' as const };
		if (
			seen?.row.last_modified_at !== held.row.last_modified_at ||
			(sets && !sameGymSets(seen.sets, held.sets))
		) {
			return { status: 'changed' as const, copy: held };
		}
		this.saves.push(patch);
		const stored = this.put({ row: { ...held.row, ...patch }, sets: sets ?? held.sets });
		if (this.loseAnswer) throw new Error('answer lost');
		return { status: 'saved' as const, copy: stored };
	}
	startedAt = '';
	async bringBack(_id: string, was: GymWorkoutCopy['row'] & { started_at: string }) {
		this.startedAt = was.started_at;
		this.put({ row: was, sets: [] });
	}
}

const edit = (from: GymWorkoutCopy, local: GymWorkoutCopy, seen: StoredGymWorkout | null) => ({
	from,
	local,
	seen,
	startedAt: 'when it began',
	bringBack: () => true,
});

test('an edit alone sends what it changed, over the version it was made on', async () => {
	const account = new Account();
	const from = copy([set('Squat', 5)]);
	const seen = account.put(from);
	const saved = await saveGymEdit(account, 'w', edit(from, copy([set('Squat', 5)], { title: 'Leg day' }), seen));
	assert.deepEqual(account.saves, [{ title: 'Leg day' }]);
	assert.equal(saved?.stored.row.title, 'Leg day');
	assert.ok(!saved?.keptBoth && !saved?.broughtBack);
});

test('sets logged on another device since stay, and a set changed on both is said', async () => {
	const account = new Account();
	const from = copy([set('Squat', 5), set('Row', 8)]);
	const seen = account.put(from);
	account.put(copy([set('Squat', 6), set('Row', 8), set('Curl', 1)]));
	const saved = await saveGymEdit(account, 'w', edit(from, copy([set('Squat', 7), set('Row', 8)]), seen));
	assert.deepEqual(show(account.held!.sets), ['Squat 6', 'Squat 7', 'Row 8', 'Curl 1']);
	assert.equal(saved?.keptBoth, true);
});

test('a save whose answer was lost adds nothing when it is sent again', async () => {
	const account = new Account();
	const from = copy([set('Squat', 5)]);
	const e = edit(from, copy([set('Squat', 5), set('Dip', 6)]), account.put(from));
	account.loseAnswer = true;
	await assert.rejects(saveGymEdit(account, 'w', e));
	account.loseAnswer = false;
	const saved = await saveGymEdit(account, 'w', e);
	assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Dip 6']);
	assert.equal(saved?.keptBoth, false);
});

test('a first save that landed unanswered gains the sets logged since, cut short or not', async () => {
	const first = copy([set('Squat', 5)], { metadata: OPEN });
	const local = copy([set('Squat', 5), set('Dip', 6)], { metadata: OPEN });
	for (const landed of [first, { ...first, sets: [] }]) {
		const account = new Account();
		account.put(landed);
		await saveGymEdit(account, 'w', edit(first, local, null));
		assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Dip 6']);
	}
});

test('a weight the form rounds is not an edit of the stored one', async () => {
	const account = new Account();
	const seen = account.put(copy([{ ...set('Squat', 5), weight_kg: 60 }]));
	const shown = [{ ...set('Squat', 5), weight_kg: 60.01 }];
	await saveGymEdit(account, 'w', edit(copy(shown), copy(shown, { title: 'Mine' }), seen));
	assert.equal(account.held!.sets[0].weight_kg, 60);
});

test('deleted elsewhere: brought back with every set, or left deleted', async () => {
	const account = new Account();
	const from = copy([set('Squat', 5)]);
	const e = edit(from, copy([set('Squat', 5), set('Dip', 6)]), account.put(from));
	account.held = null;
	assert.equal(await saveGymEdit(account, 'w', { ...e, bringBack: () => false }), null);
	assert.equal(account.held, null);
	const saved = await saveGymEdit(account, 'w', e);
	assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Dip 6']);
	assert.equal(saved?.broughtBack, true);
	assert.equal(account.startedAt, 'when it began');
});

test('a session finished elsewhere stays finished and gains each set logged here', async () => {
	const account = new Account();
	const opened = copy([set('Squat', 5)], { metadata: OPEN });
	account.put(copy([set('Squat', 5), set('Row', 8)], { metadata: DONE, duration_s: 900 }));
	let from = opened;
	let seen: StoredGymWorkout | null = null;
	for (const local of [
		copy([set('Squat', 5), set('Dip', 6)], { metadata: OPEN }),
		copy([set('Squat', 5), set('Dip', 6), set('Dip', 7)], { metadata: OPEN }),
		copy([set('Squat', 5), set('Dip', 6), set('Dip', 7)], { metadata: { gym_adherence: 'partial' } }),
	]) {
		seen = (await saveGymEdit(account, 'w', edit(from, local, seen)))!.stored;
		from = local;
	}
	assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Row 8', 'Dip 6', 'Dip 7']);
	assert.deepEqual(account.held!.row.metadata, DONE);
	assert.equal(account.held!.row.duration_s, 900);
});

test('ending a session from its card keeps the sets it does not know', () => {
	const held = copy([set('Squat', 5), set('Row', 8)], { metadata: OPEN });
	const { copy: ended } = mergeGymWorkout(copy([], { metadata: OPEN }), copy([], { metadata: {} }), held);
	assert.deepEqual(show(ended.sets), ['Squat 5', 'Row 8']);
	assert.deepEqual(ended.row.metadata, {});
});

test('a discarded session is wanted again for a new set or a finish, not for an autosave', () => {
	const from = copy([set('Squat', 5)], { metadata: OPEN });
	assert.equal(sessionStillWanted(from, copy([set('Squat', 5)], { metadata: OPEN })), false);
	assert.equal(sessionStillWanted(from, copy([set('Squat', 5), set('Dip', 6)], { metadata: OPEN })), true);
	assert.equal(sessionStillWanted(from, copy([set('Squat', 5)], { metadata: DONE })), true);
});
