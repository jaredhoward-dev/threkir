import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { JsonObject } from '../types';
import type { RoutineStep } from './gym_routine';
import type { StepOutcome } from './gym_session_types';
import {
	draftFitsSteps,
	draftSteps,
	routineChangedSince,
	GYM_SESSION_DRAFT_KEY,
	draftLoggedCount,
	draftMetadata,
	draftResults,
	draftRoutineId,
	hasSessionDraft,
	restoreSessionDraft,
	resumedStartedAt,
	serialWrites,
	sessionRow,
	stripSessionDraft,
} from './gym_session_draft';

const logged = (reps: number, weightKg: number | null = null): StepOutcome => ({
	kind: 'logged',
	entered: { reps, weightKg, rpe: null, durationS: null, distanceM: null },
});
const skipped: StepOutcome = { kind: 'skipped' };
const step = (name: string, setIndex = 0): RoutineStep => ({
	exerciseName: name,
	exerciseKey: name.toLowerCase(),
	position: 0,
	supersetGroup: null,
	supersetOrder: null,
	setIndex,
	setType: 'working',
	targetRepsMin: null,
	targetRepsMax: null,
	targetWeightKg: null,
	targetPercent1rm: null,
	targetRpe: null,
	restS: null,
	targetDurationS: null,
	targetDistanceM: null,
});
const plan = [step('Squat')];

test('a session reloaded before its first save was answered writes to the same row, stored or not', async () => {
	for (const landed of [true, false]) {
		const table = new Map<string, number>(landed ? [['w', 1]] : []);
		const calls: string[] = [];
		const row = sessionRow<number>(
			'w',
			{
				create: async (id, sets) => {
					calls.push('create');
					if (!table.has(id)) table.set(id, sets);
				},
				update: async (id, sets) => {
					calls.push('update');
					table.set(id, sets);
				},
			},
			true,
		);
		assert.ok(row.sent() && !row.stored(), 'a discard has something to look for');
		await row.save(2);
		assert.deepEqual([...table], [['w', 2]]);
		assert.deepEqual(calls, ['create', 'update']);
		assert.ok(row.stored());
	}
});

test('results stop before the current step — the step in hand has no outcome yet', () => {
	const out = draftResults([logged(5), skipped, undefined], 2);
	assert.equal(out.length, 2);
	assert.deepEqual(
		out.map((r) => [r.step_index, r.status]),
		[
			[0, 'completed'],
			[1, 'skipped'],
		],
	);
});

test('results carry every entered value, weights canonical kg', () => {
	const outcome: StepOutcome = {
		kind: 'logged',
		entered: { reps: 8, weightKg: 62.5, rpe: 7.5, durationS: 45, distanceM: 400 },
	};
	assert.deepEqual(draftResults([outcome], 1), [
		{
			step_index: 0,
			status: 'completed',
			reps: 8,
			weight_kg: 62.5,
			rpe: 7.5,
			duration_s: 45,
			distance_m: 400,
		},
	]);
});

test('results stay dense so a positional replay cannot shift steps', () => {
	const out = draftResults([logged(5), undefined, logged(3)], 3);
	assert.deepEqual(
		out.map((r) => [r.step_index, r.status]),
		[
			[0, 'completed'],
			[1, 'skipped'],
			[2, 'completed'],
		],
	);
});

test('a current index past the outcome list is clamped', () => {
	assert.equal(draftResults([logged(5)], 9).length, 1);
	assert.deepEqual(draftResults([logged(5)], 0), []);
	assert.deepEqual(draftResults([logged(5)], -1), []);
});

test('the metadata bag carries the routine link beside the snapshot', () => {
	const meta = draftMetadata('r1', plan, [logged(5)], 1, '2026-08-04T10:00:00.000Z');
	assert.equal(meta.routine_id, 'r1');
	const snap = meta[GYM_SESSION_DRAFT_KEY] as { saved_at: string; results: unknown[] };
	assert.equal(snap.saved_at, '2026-08-04T10:00:00.000Z');
	assert.equal(snap.results.length, 1);
	assert.equal(hasSessionDraft(meta), true);
	assert.equal(draftRoutineId(meta), 'r1');
});

test('a bag with no draft key is not a draft', () => {
	assert.equal(hasSessionDraft({ routine_id: 'r1', gym_adherence: 'completed' }), false);
	assert.equal(hasSessionDraft(null), false);
	assert.equal(hasSessionDraft('nonsense'), false);
	assert.equal(draftRoutineId({ routine_id: 'r1' }), null);
	assert.equal(restoreSessionDraft({ routine_id: 'r1' }, 3), null);
});

// The marker's shape is a three-rail contract: Dart's `routine_history.dart`
// asks `is Map` and the `gym_routine_history` RPC asks
// `jsonb_typeof(...) = 'object'`. `typeof x === 'object'` answers true for an
// array, so without this the same row read as in-flight on web and as
// performed on the other two.
test('a non-object under the draft key is not a draft — the SQL + Dart answer', () => {
	assert.equal(hasSessionDraft({ routine_id: 'r1', [GYM_SESSION_DRAFT_KEY]: [] }), false);
	assert.equal(
		hasSessionDraft({ routine_id: 'r1', [GYM_SESSION_DRAFT_KEY]: [{ step_index: 0 }] }),
		false,
	);
	assert.equal(hasSessionDraft({ [GYM_SESSION_DRAFT_KEY]: null }), false);
	assert.equal(hasSessionDraft({ [GYM_SESSION_DRAFT_KEY]: 'in flight' }), false);
	assert.equal(hasSessionDraft({ [GYM_SESSION_DRAFT_KEY]: 3 }), false);
	// …and every reader built on the same predicate agrees.
	assert.equal(draftRoutineId({ routine_id: 'r1', [GYM_SESSION_DRAFT_KEY]: [] }), null);
	assert.equal(restoreSessionDraft({ routine_id: 'r1', [GYM_SESSION_DRAFT_KEY]: [] }, 3), null);
	assert.equal(draftLoggedCount({ routine_id: 'r1', [GYM_SESSION_DRAFT_KEY]: [] }), 0);
});

test('an array metadata bag is not a bag', () => {
	assert.equal(hasSessionDraft([{ [GYM_SESSION_DRAFT_KEY]: { results: [] } }]), false);
	assert.deepEqual(stripSessionDraft(['a']), {});
});

test('a draft with no usable routine link reports none', () => {
	assert.equal(draftRoutineId({ [GYM_SESSION_DRAFT_KEY]: { results: [] } }), null);
	assert.equal(draftRoutineId({ routine_id: '', [GYM_SESSION_DRAFT_KEY]: { results: [] } }), null);
});

test('a round trip through the wire shape restores the same outcomes', () => {
	const outcomes: (StepOutcome | undefined)[] = [logged(5, 60), skipped, logged(8, 40), undefined];
	const meta = draftMetadata('r1', plan, outcomes, 3, '2026-08-04T10:00:00.000Z');
	const back = restoreSessionDraft(meta, 4);
	assert.ok(back);
	assert.equal(back.currentIndex, 3);
	assert.deepEqual(back.outcomes, [logged(5, 60), skipped, logged(8, 40), undefined]);
});

test('a mobile-written snapshot restores identically (same key, same field names)', () => {
	const fromMobile = {
		routine_id: 'r1',
		gym_session_draft: {
			saved_at: '2026-08-04T09:00:00.000Z',
			results: [
				{
					step_index: 0,
					status: 'completed',
					reps: 5,
					weight_kg: 60,
					rpe: null,
					duration_s: null,
					distance_m: null,
				},
				{
					step_index: 1,
					status: 'skipped',
					reps: null,
					weight_kg: null,
					rpe: null,
					duration_s: null,
					distance_m: null,
				},
			],
		},
	};
	const back = restoreSessionDraft(fromMobile, 3);
	assert.ok(back);
	assert.equal(back.currentIndex, 2);
	assert.deepEqual(back.outcomes, [logged(5, 60), skipped, undefined]);
});

test('a routine that shrank between save and resume replays only what still fits', () => {
	const meta = draftMetadata('r1', plan, [logged(5), logged(6), logged(7)], 3, 'now');
	const back = restoreSessionDraft(meta, 2);
	assert.ok(back);
	assert.equal(back.currentIndex, 2);
	assert.equal(back.outcomes.length, 2);
});

test('an unreadable results list resumes on the same row rather than forking a new draft', () => {
	const back = restoreSessionDraft({ [GYM_SESSION_DRAFT_KEY]: { results: 'broken' } }, 3);
	assert.ok(back);
	assert.equal(back.currentIndex, 0);
	assert.deepEqual(back.outcomes, [undefined, undefined, undefined]);
});

test('a non-numeric value in a snapshot reads as absent, never NaN', () => {
	const back = restoreSessionDraft(
		{
			[GYM_SESSION_DRAFT_KEY]: {
				results: [{ step_index: 0, status: 'completed', reps: 'five', weight_kg: null }],
			},
		},
		1,
	);
	assert.ok(back);
	assert.deepEqual(back.outcomes[0], {
		kind: 'logged',
		entered: { reps: null, weightKg: null, rpe: null, durationS: null, distanceM: null },
	});
});

test('logged count ignores skipped steps', () => {
	const meta = draftMetadata('r1', plan, [logged(5), skipped, logged(6)], 3, 'now');
	assert.equal(draftLoggedCount(meta), 2);
	assert.equal(draftLoggedCount({ routine_id: 'r1' }), 0);
});

test('elapsed re-anchors to now minus the saved duration', () => {
	const now = Date.parse('2026-08-04T12:00:00.000Z');
	assert.equal(resumedStartedAt(600, now), '2026-08-04T11:50:00.000Z');
	assert.equal(resumedStartedAt(null, now), '2026-08-04T12:00:00.000Z');
	assert.equal(resumedStartedAt(0, now), '2026-08-04T12:00:00.000Z');
	assert.equal(resumedStartedAt(-5, now), '2026-08-04T12:00:00.000Z');
});

test('save-as-is drops only the draft marker', () => {
	const meta = { ...draftMetadata('r1', plan, [logged(5)], 1, 'now'), notes_kept: true };
	const stripped = stripSessionDraft(meta);
	assert.equal(stripped.routine_id, 'r1');
	assert.equal(stripped.notes_kept, true);
	assert.equal(GYM_SESSION_DRAFT_KEY in stripped, false);
	assert.deepEqual(stripSessionDraft(null), {});
});

test('both metadata builders are assignable to the jsonb column they are written to', () => {
	// The pin is the ANNOTATION, checked by `npm run check` rather than at
	// runtime: both results go straight into `gym_workouts.metadata`, and a
	// return type of `Record<string, unknown>` is refused by `Json` however
	// JSON-shaped its contents are (decisions § 1363). Widening either return,
	// or turning either draft shape back into an `interface`, fails the
	// typecheck here instead of pushing an `as JsonObject` back out to the two
	// call sites that carried one.
	const built: JsonObject = draftMetadata('r1', plan, [logged(5)], 1, 'now');
	const stripped: JsonObject = stripSessionDraft(built);
	assert.equal(GYM_SESSION_DRAFT_KEY in built, true);
	assert.equal(GYM_SESSION_DRAFT_KEY in stripped, false);
});

test('a draft carries its own steps, targets and all, and hands them back', () => {
	const full: RoutineStep = {
		...step('Squat', 1),
		supersetGroup: 2,
		setType: 'warmup',
		targetRepsMin: 5,
		targetRepsMax: 8,
		targetWeightKg: 62.5,
		targetPercent1rm: null,
		targetRpe: 7.5,
		restS: 90,
		targetDurationS: 30,
		targetDistanceM: 400,
	};
	const meta = draftMetadata('r1', [full, step('Row')], [logged(5)], 1, 'now');
	assert.deepEqual(draftSteps(JSON.parse(JSON.stringify(meta))), [
		{ ...full, position: 0 },
		{ ...step('Row'), position: 1 },
	]);
});

test('steps are taken whole or not at all', () => {
	const draftWith = (steps: unknown, results: unknown[] = []) => ({
		gym_session_draft: { results, steps },
	});
	const ok = { exercise_name: 'Squat', exercise_key: 'squat', set_index: 0 };
	assert.equal(draftSteps(draftWith([ok]))?.length, 1);
	assert.equal(draftSteps(draftWith(undefined)), null, 'saved by an older app');
	assert.equal(draftSteps(draftWith([])), null);
	assert.equal(draftSteps(draftWith([ok, { exercise_name: 'Row' }])), null, 'one unusable step');
	assert.equal(draftSteps(draftWith([ok], [{}, {}])), null, 'more results than steps');
	assert.equal(draftSteps({ routine_id: 'r1' }), null);
});

// The cases of gym_session_draft_test.dart's `gymDraftFitsSteps` group, in order.
test('an older draft resumes only while its logged sets still line up with the steps', () => {
	const steps = (...names: string[]) => names.map((exerciseKey) => ({ exerciseKey }));
	const meta = draftMetadata('r1', [], [logged(5), skipped, logged(8)], 3, 'now');
	const sets = [{ exercise_name: 'Squat' }, { exercise_name: ' Row ' }];
	const fits = (s: { exercise_name: string }[], names: string[], changed = true, m: unknown = meta) =>
		draftFitsSteps(m, s, steps(...names), changed);

	assert.equal(fits(sets, ['squat', 'squat', 'row', 'curl']), true);
	assert.equal(fits(sets, ['squat', 'squat', 'squat', 'row']), false, 'a set was added');
	assert.equal(fits(sets, ['row', 'squat', 'squat']), false, 'reordered');
	assert.equal(fits(sets, ['squat', 'squat']), false, 'the logged step was removed');
	assert.equal(
		fits([...sets, { exercise_name: 'Curl' }], ['squat', 'squat', 'row', 'curl']),
		true,
		'a set left by a rewind is past the snapshot',
	);
	assert.equal(fits([sets[0]], ['squat', 'squat', 'row']), false, 'a result with no set');
	assert.equal(fits([], ['squat', 'squat', 'row'], false), false, 'nor when unchanged');
	const carry: StepOutcome = {
		kind: 'logged',
		entered: { reps: null, weightKg: null, rpe: null, durationS: null, distanceM: 400 },
	};
	const distance = draftMetadata('r1', [], [carry], 1, 'now');
	assert.equal(fits([], ['carry'], true, distance), false, 'a distance set has no row');
	assert.equal(fits([], ['carry'], false, distance), true);
	assert.equal(fits(sets, ['curl'], true, { routine_id: 'r1' }), true, 'not a draft');
});

test('a routine counts as changed unless it was last saved before the session began', () => {
	assert.equal(routineChangedSince('2026-12-01T10:00:00Z', '2026-12-01T10:00:00.5+00:00'), false);
	assert.equal(routineChangedSince('2026-12-01T10:00:01Z', '2026-12-01T10:00:00Z'), true);
	assert.equal(routineChangedSince(null, '2026-12-01T10:00:00Z'), true);
	assert.equal(routineChangedSince('2026-12-01T10:00:00Z', undefined), true);
});

test('a discard asked for while the first autosave is in flight deletes the row it made', async () => {
	const inTurn = serialWrites();
	const rows = new Set<string>();
	let draftId: string | null = null;
	let abandoned = false;
	let landed = () => {};
	const insert = new Promise<void>((resolve) => (landed = resolve));

	const autosave = inTurn(async () => {
		if (abandoned) return;
		await insert;
		rows.add('w1');
		draftId = 'w1';
	});
	abandoned = true;
	const discard = inTurn(async () => {
		const id = draftId;
		draftId = null;
		if (id) rows.delete(id);
	});
	const late = inTurn(async () => {
		if (abandoned) return;
		rows.add('w2');
	});

	landed();
	await Promise.all([autosave, discard, late]);
	assert.deepEqual([...rows], [], 'no draft row outlives the discard');
	assert.equal(draftId, null);
});

test('writes run one at a time in the order asked, and a failed one does not block the next', async () => {
	const inTurn = serialWrites();
	const seen: string[] = [];
	const slow = inTurn(async () => {
		seen.push('a start');
		await new Promise((resolve) => setTimeout(resolve, 5));
		seen.push('a end');
		return 1;
	});
	const failing = inTurn(async () => {
		seen.push('b');
		throw new Error('offline');
	});
	const last = inTurn(async () => {
		seen.push('c');
		return 3;
	});
	assert.equal(await slow, 1);
	await assert.rejects(failing, /offline/);
	assert.equal(await last, 3);
	assert.deepEqual(seen, ['a start', 'a end', 'b', 'c']);
});

// Below, the runner's writers (GymSessionRunner.svelte) over a fake table that
// refuses a taken id and answers it with the stored row, as `createGymWorkout`
// does. A save's request can stall past its turn; `land` is when it arrives.
type Saved = { state: 'draft' | 'finished'; sets: number };

function stalledSession(draft: string | null = null) {
	const inTurn = serialWrites(5);
	const table = new Map<string, Saved>();
	if (draft) table.set(draft, { state: 'draft', sets: 1 });
	let request: Promise<void> = Promise.resolve();
	const row = sessionRow<Saved>(draft, {
		create: async (id, fields) => {
			await request;
			if (!table.has(id)) table.set(id, fields);
		},
		update: async (id, fields) => {
			await request;
			if (table.has(id)) table.set(id, fields);
		},
	});
	let finished: Saved | null = null;
	let discarded = false;
	const send = (fields: Saved, over: Promise<void>) => {
		request = over;
		const sent = row.save(fields);
		request = Promise.resolve();
		return sent;
	};
	const settle = () =>
		inTurn(async () => {
			if (finished) await row.save(finished);
			else if (discarded) table.delete(row.id);
		});
	return {
		row,
		table,
		settled: () => inTurn(async () => {}),
		autosave: (sets: number, over: Promise<void> = Promise.resolve()) =>
			inTurn(async (turn) => {
				try {
					await send({ state: 'draft', sets }, over);
				} finally {
					if (turn.overtaken()) void settle();
				}
			}),
		finish: async (sets: number) => {
			const fields: Saved = { state: 'finished', sets };
			await inTurn(() => row.save(fields));
			finished = fields;
		},
		discard: () =>
			inTurn(async () => {
				if (!row.sent()) return;
				table.delete(row.id);
				discarded = true;
			}),
	};
}

function stall(): { request: Promise<void>; land: () => void } {
	let land = () => {};
	const request = new Promise<void>((resolve) => (land = resolve));
	return { request, land };
}

test('a save that never settles holds Finish and Discard only for its turn', async () => {
	const s = stalledSession();
	void s.autosave(1, new Promise<void>(() => {}));
	await s.finish(2);
	assert.deepEqual([...s.table], [[s.row.id, { state: 'finished', sets: 2 }]]);

	const d = stalledSession();
	void d.autosave(1, new Promise<void>(() => {}));
	await d.discard();
	assert.deepEqual([...d.table], []);
});

test('a first save that lands after the save or Finish that passed it is the same row', async () => {
	const s = stalledSession();
	const first = stall();
	const late = s.autosave(1, first.request);
	await s.finish(3);
	first.land();
	// Read before the runner's own repair runs, as when the tab has closed.
	await late;
	assert.deepEqual([...s.table], [[s.row.id, { state: 'finished', sets: 3 }]]);

	const a = stalledSession();
	const slow = stall();
	const lateDraft = a.autosave(1, slow.request);
	await a.autosave(2);
	slow.land();
	await lateDraft;
	assert.deepEqual([...a.table], [[a.row.id, { state: 'draft', sets: 2 }]]);
});

test('a first save that was stored but not answered is brought up to date by the next', async () => {
	const s = stalledSession();
	const lost = sessionRow<Saved>(null, {
		create: async (id, fields) => {
			if (s.table.has(id)) return;
			s.table.set(id, fields);
			throw new Error('connection lost');
		},
		update: async (id, fields) => void s.table.set(id, fields),
	});
	await assert.rejects(lost.save({ state: 'draft', sets: 1 }), /connection lost/);
	assert.equal(lost.sent(), true);
	assert.equal(lost.stored(), false);
	await lost.save({ state: 'finished', sets: 2 });
	assert.deepEqual([...s.table], [[lost.id, { state: 'finished', sets: 2 }]]);
	assert.equal(lost.stored(), true);
});

test('a first save that lands after the Discard that passed it does not come back as a draft', async () => {
	const s = stalledSession();
	const first = stall();
	const late = s.autosave(1, first.request);
	await s.discard();
	first.land();
	await late;
	await s.settled();
	assert.deepEqual([...s.table], []);
});

test('a later save that lands after the Finish that passed it does not leave the workout a draft', async () => {
	const s = stalledSession();
	await s.autosave(1);
	const second = stall();
	const late = s.autosave(2, second.request);
	await s.finish(3);
	second.land();
	await late;
	await s.settled();
	assert.deepEqual([...s.table], [[s.row.id, { state: 'finished', sets: 3 }]]);
});

test('a resumed session keeps its row and is never created again', async () => {
	const s = stalledSession('w1');
	assert.equal(s.row.id, 'w1');
	assert.equal(s.row.stored(), true);
	const resumed = sessionRow<Saved>('w1', {
		create: async () => assert.fail('the row exists'),
		update: async (id, fields) => void s.table.set(id, fields),
	});
	await resumed.save({ state: 'draft', sets: 2 });
	assert.deepEqual([...s.table], [['w1', { state: 'draft', sets: 2 }]]);
	assert.notEqual(sessionRow(null, { create: async () => {}, update: async () => {} }).id, s.row.id);
});

test('a write is only overtaken once a later one has started', async () => {
	const inTurn = serialWrites(5);
	const alone = await inTurn(async (turn) => {
		await new Promise((resolve) => setTimeout(resolve, 20));
		return turn.overtaken();
	});
	assert.equal(alone, false, 'slow with nothing behind it');
	const order: string[] = [];
	const slow = inTurn(async (turn) => {
		await new Promise((resolve) => setTimeout(resolve, 30));
		order.push('slow');
		return turn.overtaken();
	});
	await inTurn(async () => void order.push('next'));
	assert.equal(await slow, true);
	assert.deepEqual(order, ['next', 'slow']);
});
