import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { JsonObject } from '#lib/types.ts';
import { mergeGymWorkout, sameGymSets, type GymWorkoutCopy, type MergeSet } from './gym_workout_merge';
import {
	keptSessionOpen,
	resendFirstSave,
	saveGymEdit,
	sendGymCreate,
	sessionStillWanted,
	type GymEdit,
	type GymEditServer,
	type StoredGymWorkout,
} from './gym_workout_save';
import type { PendingFirstSave } from './pending_first_save';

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
	/// A refused save's answer is lost too.
	loseRefusal = false;
	/// The save never arrives.
	drop = false;
	/// One of those turning up as the next is on its way.
	late: (() => void) | null = null;
	delayed = false;
	/// How many reads still fail.
	offline = 0;
	/// A database from before save ids (decisions § 3533).
	older = false;
	/// The id is held: the workout was discarded.
	refuses = false;
	#stored: string[] = [];
	#clock = 0;

	stamp = () => new Date(++this.#clock).toISOString();
	put(c: GymWorkoutCopy, at = this.stamp()): StoredGymWorkout {
		const row = { ...c.row, started_at: 's', last_modified_at: at };
		return (this.held = { row, sets: c.sets });
	}
	async save(
		_id: string,
		seen: StoredGymWorkout | null,
		patch: JsonObject,
		sets: readonly MergeSet[] | null,
		asked: { id: string | null; sent: string[] } = { id: null, sent: [] },
	) {
		if (this.older && asked.id) throw Object.assign(new Error('no such function'), { code: 'PGRST202' });
		const note = () => {
			if (asked.id) this.#stored.push(asked.id);
		};
		const landed = () =>
			this.older ? undefined : [...asked.sent, asked.id].filter((i) => i !== null && this.#stored.includes(i)) as string[];
		if (seen) {
			this.late?.();
			this.late = null;
		}
		const held = this.held;
		if (!seen && this.saves.length > 0 && this.offline-- > 0) throw new Error('offline');
		if (!held) return { status: 'gone' as const };
		if (
			seen?.row.last_modified_at !== held.row.last_modified_at ||
			(sets && !sameGymSets(seen.sets, held.sets))
		) {
			if (this.loseRefusal && seen) throw new Error('answer lost');
			return { status: 'changed' as const, copy: held, landed: landed() };
		}
		if (this.drop) {
			this.late = () => {
				if (this.held !== held) return;
				this.put({ row: { ...held.row, ...patch }, sets: sets ?? held.sets });
				note();
			};
			if (!this.delayed) this.late = null;
			throw new Error('never arrived');
		}
		this.saves.push(patch);
		const stored = this.put({ row: { ...held.row, ...patch }, sets: sets ?? held.sets });
		note();
		if (this.loseAnswer) throw new Error('answer lost');
		return { status: 'saved' as const, copy: stored, landed: landed() };
	}
	/// What `createGymWorkout` does: an id that is taken is left as it is.
	create(c: GymWorkoutCopy, at: string, saveId: string | null = null) {
		if (this.older && saveId) throw Object.assign(new Error('no such function'), { code: 'PGRST202' });
		if (this.refuses) throw Object.assign(new Error('gone'), { code: 'PGRST116' });
		const land = () => {
			if (this.held) return;
			this.put(c, at);
			if (saveId) this.#stored.push(saveId);
		};
		if (this.drop) {
			if (this.delayed) this.late = land;
			throw new Error('never arrived');
		}
		land();
		if (this.loseAnswer) throw new Error('answer lost');
	}
	startedAt = '';
	async bringBack(_id: string, was: GymWorkoutCopy['row'] & { started_at: string }) {
		this.startedAt = was.started_at;
		this.#stored = [];
		this.put({ row: was, sets: [] });
	}
}

const edit = (from: GymWorkoutCopy, local: GymWorkoutCopy, seen: StoredGymWorkout | null): GymEdit => ({
	from,
	local,
	seen,
	startedAt: 'when it began',
	bringBack: () => true,
	trail: { out: null, created: [] },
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

const squats = (...reps: number[]) => reps.map((r) => set('Squat', r));

/// One edit here and one there, then the save sent again after `lost` answers.
async function retried(base: number[], here: number[], there: number[], lost: number, older: boolean) {
	const account = new Account();
	account.older = older;
	const from = copy(squats(...base));
	const e = edit(from, copy(squats(...here)), account.put(from));
	account.put(copy(squats(...there)));
	account.loseAnswer = lost > 0;
	account.offline = lost - 1;
	let saved = null;
	while (!saved) saved = await saveGymEdit(account, 'w', e).catch(() => ((account.loseAnswer = false), null));
	return { reps: account.held!.sets.map((s) => s.reps), keptBoth: saved.keptBoth };
}

test('lost answers change neither the sets nor the notice', async () => {
	for (const [base, here, there, want, keptBoth] of [
		[[5, 5, 5], [5, 5], [5, 5, 5, 5], [5, 5, 5], false],
		[[5, 5, 5], [4, 5, 5], [6, 5, 5], [6, 4, 5, 5], true],
		[[5, 5], [5, 5, 9], [5, 5, 5], [5, 5, 5, 9], false],
	] as const) {
		for (const lost of [0, 1, 2, 5]) {
			for (const older of [false, true]) {
				assert.deepEqual(
					await retried([...base], [...here], [...there], lost, older),
					{ reps: want, keptBoth },
					`${base} / ${here} / ${there}, ${lost} lost, older ${older}`,
				);
			}
		}
	}
});

test('a set corrected after its save was lost is one set, landed or not', async () => {
	for (const lost of ['loseAnswer', 'drop'] as const) {
		const account = new Account();
		const from = copy(squats(5, 8));
		const e = edit(from, copy(squats(5, 9)), account.put(from));
		account[lost] = true;
		await assert.rejects(saveGymEdit(account, 'w', e));
		account[lost] = false;
		await saveGymEdit(account, 'w', { ...e, local: copy(squats(5, 10)) });
		assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Squat 10'], lost);
	}
});

/// An edit whose answer was lost, or that never arrived, then another device's
/// write, then the edit sent again.
async function overtaken(from: number[], here: number[], there: number[], lost: 'loseAnswer' | 'drop') {
	const account = new Account();
	const e = edit(copy(squats(...from)), copy(squats(...here)), account.put(copy(squats(...from))));
	account[lost] = true;
	await assert.rejects(saveGymEdit(account, 'w', e));
	account[lost] = false;
	account.put(copy(squats(...there)));
	const saved = await saveGymEdit(account, 'w', e);
	return { reps: account.held!.sets.map((s) => s.reps), keptBoth: saved!.keptBoth };
}

test('what another device did to a set sent unanswered stands', async () => {
	assert.deepEqual(await overtaken([5], [5, 9], [5, 12], 'loseAnswer'), { reps: [5, 12], keptBoth: false });
	assert.deepEqual(await overtaken([5], [5, 9], [5], 'loseAnswer'), { reps: [5], keptBoth: false });
	assert.deepEqual(await overtaken([5, 8], [5, 9], [5, 8, 7], 'loseAnswer'), { reps: [5, 8, 7], keptBoth: false });
});

test('a save that never arrived is made again whole, equal sets or not', async () => {
	assert.deepEqual(await overtaken([5, 5], [5], [5, 5, 8], 'drop'), { reps: [5, 8], keptBoth: false });
	assert.deepEqual(await overtaken([5], [5, 9], [5, 12], 'drop'), { reps: [5, 12, 9], keptBoth: false });
});

test('an older database gets the save without an id, once', async () => {
	const account = new Account();
	account.older = true;
	const from = copy(squats(5));
	const e = edit(from, copy(squats(5, 9)), account.put(from));
	account.loseAnswer = true;
	await assert.rejects(saveGymEdit(account, 'w', e), /answer lost/);
	assert.equal(account.saves.length, 1);
	assert.deepEqual(e.trail.out?.sent.map((c) => c.saveId), [null]);
	account.loseAnswer = false;
	const saved = await saveGymEdit(account, 'w', e);
	assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Squat 9']);
	assert.equal(saved?.keptBoth, false);
});

test('a title written on both devices is said', async () => {
	const account = new Account();
	const from = copy(squats(5));
	const seen = account.put(from);
	account.put(copy(squats(5), { title: 'Theirs', notes: 'Theirs' }));
	const saved = await saveGymEdit(account, 'w', edit(from, copy(squats(5), { title: 'Mine', notes: 'Mine' }), seen));
	assert.equal(saved?.stored.row.title, 'Mine');
	assert.equal(saved?.stored.row.notes, 'Theirs\n\nMine');
	assert.equal(saved?.keptBoth, true);
});

test('deleted elsewhere after a lost answer, it comes back whole', async () => {
	const account = new Account();
	const from = copy([set('Squat', 5), set('Row', 8)]);
	const e = edit(from, copy([set('Squat', 4), set('Dip', 6)]), account.put(from));
	account.loseAnswer = true;
	await assert.rejects(saveGymEdit(account, 'w', e));
	account.loseAnswer = false;
	account.held = null;
	const saved = await saveGymEdit(account, 'w', e);
	assert.deepEqual(show(account.held!.sets), ['Squat 4', 'Dip 6']);
	assert.equal(saved?.broughtBack, true);
	assert.equal(e.trail.out, null);
});

test('a name whose capitals alone were corrected is saved', async () => {
	const account = new Account();
	const from = copy([set('squat', 5)]);
	await saveGymEdit(account, 'w', edit(from, copy([set('Squat', 5)]), account.put(from)));
	assert.deepEqual(show(account.held!.sets), ['Squat 5']);
});

/// A first save as the runner and the editor send it: made, then written over
/// if an earlier try may be stored.
async function firstSave(account: Account, e: GymEdit) {
	const again = e.trail.created.length > 0;
	if (!again) e.from = e.local;
	const at = account.stamp();
	await sendGymCreate(e.trail, { ...e.local, at }, async (id) => account.create(e.local, at, id));
	return again ? saveGymEdit(account, 'w', e) : null;
}

test('of several first saves, the one stored is what the next is an edit of', async () => {
	for (const landed of [0, 1, 2]) {
		const account = new Account();
		const e = edit(copy([]), copy([]), null);
		for (const [i, reps] of [[5], [5, 6], [5, 7]].entries()) {
			e.local = copy(squats(...reps));
			account.drop = i !== landed;
			account.loseAnswer = true;
			await assert.rejects(firstSave(account, e));
			if (i === landed) break;
		}
		account.drop = account.loseAnswer = false;
		e.local = copy(squats(5, 8));
		const saved = await firstSave(account, e);
		assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Squat 8'], `${landed}`);
		assert.equal(saved!.keptBoth, false);
	}
});

test('the first save the account names is the one, whatever another device wrote on it', async () => {
	for (const older of [false, true]) {
		const account = new Account();
		account.older = older;
		const e = edit(copy([]), copy(squats(5, 9)), null);
		account.loseAnswer = true;
		await assert.rejects(firstSave(account, e));
		account.loseAnswer = false;
		account.drop = true;
		e.local = copy(squats(5, 8));
		await assert.rejects(firstSave(account, e));
		account.drop = false;
		account.put(copy(squats(5, 9, 7)));
		const saved = await firstSave(account, e);
		// An older database names none, so the corrected set stays, and it is said.
		assert.deepEqual(show(account.held!.sets), show(squats(...(older ? [5, 9, 7, 8] : [5, 8, 7]))));
		assert.equal(saved!.keptBoth, older);
		assert.deepEqual(e.trail.created.map((c) => typeof c.saveId), Array(3).fill(older ? 'object' : 'string'));
	}
});

test('a first save made again after a delete for good keeps every set', async () => {
	const account = new Account();
	const e = edit(copy([]), copy(squats(5)), null);
	account.loseAnswer = true;
	await assert.rejects(firstSave(account, e));
	account.loseAnswer = false;
	await account.bringBack('w', { ...e.local.row, started_at: 's' });
	e.local = copy(squats(5, 6));
	await saveGymEdit(account, 'w', e);
	assert.deepEqual(show(account.held!.sets), ['Squat 5', 'Squat 6']);
});

test('a save taken back before its answer came does not return', async () => {
	const account = new Account();
	const from = copy(squats(5));
	const e = edit(from, copy(squats(5, 9)), account.put(from));
	account.drop = account.delayed = true;
	await assert.rejects(saveGymEdit(account, 'w', e));
	account.drop = false;
	const { late } = account;
	account.late = null;
	await saveGymEdit(account, 'w', { ...e, local: from });
	late!();
	assert.deepEqual(show(account.held!.sets), ['Squat 5']);
});

test('no set is lost and none multiplies, whatever answers are', async () => {
	let seed = 11;
	const rand = (n: number) => {
		seed = (seed * 48271) % 2147483647;
		return seed % n;
	};
	for (let round = 0; round < 6000; round++) {
		const account = new Account();
		account.older = round % 2 === 1;
		const from = copy(squats(...Array.from({ length: 1 + rand(3) }, () => 5)));
		let fives = from.sets.length;
		let most = fives;
		let fresh = 100;
		const alive = new Set<number>();
		const gone = new Set<number>();
		const said: string[] = [];
		const change = (who: string, sets: readonly MergeSet[]): MergeSet[] => {
			const at = rand(sets.length + 1);
			const was = sets[at]?.reps;
			const kind = was == null ? 0 : rand(4);
			const next = [...sets];
			const reps = who === 'there' && kind === 0 && rand(2) ? 5 : ++fresh;
			if (kind === 3) next.splice(at, 1);
			else next.splice(at, kind ? 1 : 0, set('Squat', reps));
			if (next.length === 0) return [...sets];
			if (kind) {
				if (was === 5) fives--;
				else {
					alive.delete(was!);
					if (who === 'here') gone.add(was!);
				}
			}
			if (kind < 3) {
				most++;
				if (reps === 5) fives++;
				else alive.add(reps);
			}
			said.push(`${who} ${next.map((s) => s.reps)}`);
			return next;
		};
		const e = edit(from, from, rand(2) ? account.put(from) : null);
		let made = e.seen !== null;
		let noticed = false;
		const save = async () => {
			const first = !made;
			const saved = first ? await firstSave(account, e) : await saveGymEdit(account, 'w', e);
			made = true;
			noticed ||= saved?.keptBoth ?? false;
			Object.assign(e, { from: e.local, seen: saved?.stored ?? null });
		};
		for (let i = 1 + rand(5); i > 0; i--) {
			if (rand(3)) e.local = copy(change('here', e.local.sets));
			if (account.held && rand(2)) account.put({ ...account.held!, sets: change('there', account.held!.sets) });
			const fate = rand(4);
			account.loseAnswer = account.loseRefusal = fate === 0;
			account.drop = fate === 1 || fate === 3;
			account.delayed = fate === 3;
			said.push(['answer lost', 'never arrived', 'saved', 'late'][fate]);
			await save().catch(() => {});
			said.push(`account ${account.held?.sets.map((s) => s.reps)}`);
		}
		account.loseAnswer = account.loseRefusal = account.drop = false;
		const { late } = account;
		if (rand(2)) account.late = null;
		await save();
		late?.();
		const reps = account.held!.sets.map((s) => s.reps!);
		const why = `${round}: ${said.join(' | ')} gave ${reps}`;
		for (const r of alive) assert.ok(reps.includes(r), `${r} lost, ${why}`);
		assert.ok(reps.filter((r) => r === 5).length >= fives, `a five lost, ${why}`);
		assert.ok(reps.length <= most, `too many, ${why}`);
		for (const r of gone) assert.ok(noticed || !reps.includes(r), `${r} came back unsaid, ${why}`);
	}
});

/// A session kept in the tab: `sets` when its first save went out, unanswered.
const keptWith = (sets: MergeSet[], metadata: JsonObject = OPEN): PendingFirstSave => ({
	id: 'w',
	title: 'Legs',
	duration_s: 60,
	metadata: OPEN,
	created: [{ ...copy(sets, { metadata }), at: 'v1', saveId: 's1' }],
});
const resend = (account: Account, trail: GymEdit['trail'], noted = () => {}) =>
	resendFirstSave(trail, async (m) => account.create(m, m.at, m.saveId), noted);

test('a kept session is shown unless it was finished elsewhere, and asking writes nothing', async () => {
	const account = new Account();
	const kept = keptWith([set('Squat', 5)]);
	assert.equal(await keptSessionOpen(account, kept), true, 'deleted or never stored');
	assert.equal(account.held, null);
	account.put(copy([set('Squat', 5)], { metadata: OPEN }));
	assert.equal(await keptSessionOpen(account, kept), true);
	account.put(copy([set('Squat', 5)], { metadata: DONE }));
	assert.equal(await keptSessionOpen(account, kept), false);
	assert.equal(await keptSessionOpen(account, keptWith([set('Squat', 5)], DONE)), true, 'its own Finish, with the answer lost');
	assert.deepEqual(account.saves, []);
});

test('a first save sent again keeps its id, and one that is refused is left to the edit after it', async () => {
	const account = new Account();
	const trail = { out: null, created: keptWith([set('Squat', 5)]).created };
	account.drop = true;
	await assert.rejects(resend(account, trail));
	account.drop = false;
	account.refuses = true;
	await resend(account, trail);
	assert.equal(account.held, null);
	account.refuses = false;
	await resend(account, trail);
	assert.deepEqual(show(account.held!.sets), ['Squat 5']);
	assert.deepEqual(trail.created.map((c) => c.saveId), ['s1']);
});

test('an older database takes it without the id, noted first', async () => {
	const account = new Account();
	account.older = true;
	const trail = { out: null, created: keptWith([set('Squat', 5)]).created };
	let noted = 0;
	await resend(account, trail, () => {
		noted++;
		assert.equal(account.held, null);
	});
	assert.equal(noted, 1);
	assert.deepEqual(trail.created.map((c) => c.saveId), [null]);
	assert.deepEqual(show(account.held!.sets), ['Squat 5']);
});

for (const landed of [true, false]) {
	test(`a tab and its duplicate go on as one workout, each adding its own sets (landed: ${landed})`, async () => {
		const account = new Account();
		const kept = keptWith([set('Squat', 5)]);
		if (landed) account.create(kept.created[0], 'v1', 's1');
		const trails = [kept, structuredClone(kept)].map((k) => ({ out: null, created: k.created }));
		if (!landed) for (const trail of trails) await resend(account, trail);
		for (const [i, mine] of [set('Row', 8), set('Curl', 12)].entries()) {
			const saved = await saveGymEdit(account, 'w', {
				...edit(kept.created[0], copy([set('Squat', 5), mine], { metadata: OPEN }), null),
				trail: trails[i],
			});
			assert.equal(saved?.keptBoth, false);
		}
		assert.deepEqual(show(account.held!.sets).sort(), ['Curl 12', 'Row 8', 'Squat 5']);
	});
}
