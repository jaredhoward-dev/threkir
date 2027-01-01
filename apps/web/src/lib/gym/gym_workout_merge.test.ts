import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { JsonObject } from '../types';
import {
	gymWorkoutPatch,
	identicalGymSets,
	landedGymCreate,
	mergeGymSets,
	mergeGymWorkout,
	sameGymSet,
	sentGymBase,
	type GymWorkoutCopy,
	type MergeSet,
} from './gym_workout_merge';

// Same cases, in the same order, as packages/core_models/test/gym_workout_merge_test.dart.
const s = (name: string, reps: number, kg: number, rpe: number | null = null): MergeSet => ({
	exercise_name: name,
	reps,
	weight_kg: kg,
	rpe,
	set_type: 'working',
	duration_s: null,
});
const show = (sets: readonly MergeSet[]) =>
	sets.map((x) => `${x.exercise_name} ${x.reps}x${x.weight_kg}${x.rpe == null ? '' : ` @${x.rpe}`}`);
const copy = (
	sets: MergeSet[],
	row: Partial<GymWorkoutCopy['row']> = {},
): GymWorkoutCopy => ({
	row: { title: null, duration_s: null, notes: null, is_public: false, metadata: {}, ...row },
	sets,
});
const draft: JsonObject = { routine_id: 'r', gym_session_draft: { results: [] } };
const done: JsonObject = { routine_id: 'r', gym_adherence: 'completed' };

const bench = s('Bench', 5, 60);
const squat = s('Squat', 5, 100);
const row = s('Row', 8, 50);

const cases: [string, MergeSet[], MergeSet[], MergeSet[], string[], boolean?][] = [
	[
		'different sets edited on each side',
		[bench, squat],
		[s('Bench', 5, 62.5), squat],
		[bench, s('Squat', 5, 105)],
		['Bench 5x62.5', 'Squat 5x105'],
	],
	[
		'sets added on each side stay with their exercise',
		[bench, squat],
		[bench, s('Bench', 4, 60), squat, row],
		[bench, squat, s('Squat', 3, 110), s('Curl', 10, 10)],
		['Bench 5x60', 'Bench 4x60', 'Squat 5x100', 'Squat 3x110', 'Curl 10x10', 'Row 8x50'],
	],
	[
		'a set added on each side to the same exercise is two sets',
		[bench],
		[bench, s('Bench', 4, 60)],
		[bench, s('Bench', 3, 65), squat],
		['Bench 5x60', 'Bench 3x65', 'Bench 4x60', 'Squat 5x100'],
	],
	[
		'the same set edited on each side is kept twice',
		[bench],
		[s('Bench', 5, 62.5)],
		[s('Bench', 6, 60)],
		['Bench 6x60', 'Bench 5x62.5'],
		true,
	],
	[
		'an effort rating and a weight on one set go together',
		[bench],
		[s('Bench', 5, 60, 8)],
		[s('Bench', 5, 65)],
		['Bench 5x65 @8'],
	],
	[
		'one of several equal sets edited on each side',
		[bench, bench, bench],
		[bench, s('Bench', 4, 60), bench],
		[bench, bench, s('Bench', 3, 60)],
		['Bench 5x60', 'Bench 4x60', 'Bench 3x60'],
	],
	[
		'a set deleted here and left alone there goes',
		[bench, squat],
		[squat],
		[bench, squat, row],
		['Squat 5x100', 'Row 8x50'],
	],
	[
		'a set deleted there and edited here stays',
		[bench, squat],
		[s('Bench', 5, 62.5), squat],
		[squat],
		['Bench 5x62.5', 'Squat 5x100'],
		true,
	],
	[
		'a save that landed with its answer lost is not logged twice',
		[bench],
		[s('Bench', 5, 62.5), row, squat],
		[s('Bench', 5, 62.5), row],
		['Bench 5x62.5', 'Row 8x50', 'Squat 5x100'],
	],
	[
		'a weight the column rounded is the same weight',
		[],
		[s('Bench', 5, 61.2349), squat],
		[s('bench ', 5, 61.23)],
		['bench  5x61.23', 'Squat 5x100'],
	],
	[
		'two equal sets added here and one there are two',
		[],
		[bench, bench],
		[bench],
		['Bench 5x60', 'Bench 5x60'],
	],
	[
		'of two equal sets, one changed there and one deleted here are both kept',
		[bench, bench],
		[bench],
		[s('Bench', 4, 60), bench],
		['Bench 4x60', 'Bench 5x60'],
		true,
	],
	[
		'one deleted and one added here is not two changed',
		[bench, s('Bench', 9, 60), s('Bench', 7, 60)],
		[bench, s('Bench', 7, 60), s('Bench', 3, 60)],
		[bench, s('Bench', 7, 60), s('Bench', 7, 60)],
		['Bench 5x60', 'Bench 7x60', 'Bench 7x60', 'Bench 3x60'],
		true,
	],
	[
		'an equal set further off is not in doubt',
		[bench, squat, bench],
		[bench, squat],
		[s('Bench', 4, 60), squat, bench],
		['Bench 4x60', 'Squat 5x100'],
	],
	[
		'a name spelled right here and a weight changed there go together',
		[bench],
		[{ ...bench, exercise_name: 'BENCH', exercise_id: 'b' }],
		[s('Bench', 5, 65)],
		['BENCH 5x65'],
	],
	[
		'a set deleted here while another device moved it stays, and that is said',
		[bench, squat],
		[squat],
		[squat, bench],
		['Squat 5x100', 'Bench 5x60'],
		true,
	],
	[
		'a set deleted on each side is gone, whatever else was logged',
		[bench, squat],
		[squat],
		[squat, row],
		['Squat 5x100', 'Row 8x50'],
	],
];
for (const [name, base, local, server, want, both = false] of cases) {
	test(name, () => {
		const m = mergeGymSets(base, local, server);
		assert.deepEqual(show(m.sets), want);
		assert.equal(m.keptBoth, both);
	});
}

test('no set either side changed or added is ever missing', () => {
	let seed = 7;
	const rand = (n: number) => {
		seed = (seed * 48271) % 2147483647;
		return seed % n;
	};
	const any = () => s(['Bench', 'Squat', 'Row'][rand(3)], rand(4), rand(3) * 10);
	const several = (n: number) => Array.from({ length: rand(n) }, any);
	const edited = (from: MergeSet[]) => [
		...from.filter(() => rand(5) > 0).map((x) => (rand(3) === 0 ? { ...x, reps: rand(4) } : x)),
		...several(3),
	];
	for (let round = 0; round < 3000; round++) {
		const base = several(6);
		const local = edited(base);
		const server = edited(base);
		const out = mergeGymSets(base, local, server).sets;
		for (const x of [...local, ...server]) {
			if (base.some((b) => sameGymSet(b, x))) continue;
			assert.ok(
				out.some((o) => sameGymSet(o, x)),
				`${round}: ${show(base)} / ${show(local)} / ${show(server)} gave ${show(out)}`,
			);
		}
		assert.deepEqual(show(mergeGymSets(base, base, server).sets), show(server));
		assert.deepEqual(show(mergeGymSets(base, local, base).sets), show(local));
		assert.deepEqual(show(mergeGymSets(base, local, local).sets), show(local));
	}
});

test('columns and metadata keys changed on each side are all kept', () => {
	const m = mergeGymWorkout(
		copy([bench], { title: 'A', metadata: { x: 1, gone: 1 } }),
		copy([bench], { title: 'B', metadata: { x: 1, mine: 2 } }),
		copy([bench], { title: 'A', metadata: { x: 3, gone: 1 } }),
	);
	assert.equal(m.copy.row.title, 'B');
	assert.deepEqual(m.copy.row.metadata, { x: 3, mine: 2 });
	assert.equal(m.keptBoth, false);
});

const notes: [string, string | null, string | null, string | null, string, boolean?][] = [
	['written on each side', null, 'Mine', 'Theirs', 'Theirs\n\nMine', true],
	['rewritten on each side', 'Old', 'Mine', 'Theirs', 'Theirs\n\nMine', true],
	['cleared here and rewritten there', 'Old', null, 'Theirs', 'Theirs', true],
	['rewritten here and cleared there', 'Old', 'Mine', null, 'Mine', true],
	['one of them already in the other', 'Old', 'Mine', 'Theirs\n\nMine', 'Theirs\n\nMine', true],
	['corrected here and added to there', 'Old', 'New', 'Old\n\nTheirs', 'New\n\nTheirs'],
	['added to here and corrected there', 'Old', 'Old\n\nMine', 'New', 'New\n\nMine'],
	['cleared here and added to there', 'Old', null, 'Old\n\nTheirs', 'Theirs'],
	['a word of it is not a paragraph', 'Old', 'Mine', 'Older', 'Older\n\nMine', true],
	['changed alike on each side', 'Old', 'New', 'New', 'New'],
	['changed there alone', 'Old', 'Old', 'New', 'New'],
];
for (const [name, base, local, server, want, both = false] of notes) {
	test(`a note ${name}`, () => {
		const m = mergeGymWorkout(copy([], { notes: base }), copy([], { notes: local }), copy([], { notes: server }));
		assert.equal(m.copy.row.notes, want);
		assert.equal(m.keptBoth, both);
	});
}

test('a title or a length changed on each side is the one here, and that is said', () => {
	const from = copy([bench], { title: 'A', duration_s: 60 });
	const there = copy([bench], { title: 'C', duration_s: 80 });
	const title = mergeGymWorkout(from, copy([bench], { title: 'B', duration_s: 60 }), there);
	assert.deepEqual([title.copy.row.title, title.copy.row.duration_s, title.keptBoth], ['B', 80, true]);
	const length = mergeGymWorkout(from, copy([bench], { title: 'A', duration_s: 70 }), there);
	assert.deepEqual([length.copy.row.title, length.copy.row.duration_s, length.keptBoth], ['C', 70, true]);
	const cleared = mergeGymWorkout(from, copy([bench], { title: null, duration_s: 60 }), there);
	assert.deepEqual([cleared.copy.row.title, cleared.keptBoth], ['C', true]);
});

test('the clock of a session open on both sides is not a change to speak of', () => {
	const m = mergeGymWorkout(
		copy([bench], { metadata: draft, duration_s: 60 }),
		copy([bench], { metadata: draft, duration_s: 90 }),
		copy([bench], { metadata: draft, duration_s: 95 }),
	);
	assert.equal(m.keptBoth, false);
});

test('a session finished elsewhere stays finished and gains the sets here', () => {
	const m = mergeGymWorkout(
		copy([bench], { metadata: draft, duration_s: 60 }),
		copy([bench, row], { metadata: draft, duration_s: 90 }),
		copy([bench, squat], { metadata: done, duration_s: 1800 }),
	);
	assert.deepEqual(m.copy.row.metadata, done);
	assert.equal(m.copy.row.duration_s, 1800);
	assert.deepEqual(show(m.copy.sets), ['Bench 5x60', 'Squat 5x100', 'Row 8x50']);
});

test('finished on both sides, the first verdict stands', () => {
	const m = mergeGymWorkout(
		copy([bench], { metadata: draft }),
		copy([bench, row], { metadata: { gym_adherence: 'partial' } }),
		copy([bench, squat], { metadata: { gym_adherence: 'completed' } }),
	);
	assert.deepEqual(m.copy.row.metadata, { gym_adherence: 'completed' });
	assert.equal(m.copy.sets.length, 3);
});

test('finished here while still open elsewhere is finished', () => {
	const m = mergeGymWorkout(
		copy([bench], { metadata: draft }),
		copy([bench, row], { metadata: done }),
		copy([bench, squat], { metadata: { ...draft, gym_session_draft: { results: [1] } } }),
	);
	assert.deepEqual(m.copy.row.metadata, done);
	assert.equal(m.copy.sets.length, 3);
});

test('sets missing from a save caught half way are not deletions', () => {
	const m = mergeGymWorkout(copy([bench, squat]), copy([bench, squat, row]), copy([]));
	assert.equal(m.copy.sets.length, 3);
});

test('with no record of the start, every set of both is kept', () => {
	const m = mergeGymWorkout(
		null,
		copy([bench, row], { title: 'Mine' }),
		copy([bench, squat], { title: 'Theirs', metadata: { k: 1 } }),
	);
	assert.deepEqual(show(m.copy.sets), ['Bench 5x60', 'Squat 5x100', 'Row 8x50']);
	assert.equal(m.copy.row.title, 'Mine');
	assert.deepEqual(m.copy.row.metadata, { k: 1 });
	assert.equal(m.keptBoth, true);
});

test('an edit is sent as the columns it changed', () => {
	assert.deepEqual(
		gymWorkoutPatch(
			copy([bench], { title: 'A', metadata: { a: 1 } }),
			copy([bench], { title: null, metadata: { a: 1 } }),
		),
		{ title: null },
	);
});

test('a name\'s capitals or the exercise it is bound to are worth saving', () => {
	assert.ok(identicalGymSets([bench], [{ ...bench, exercise_name: ' Bench', exercise_id: null }]));
	assert.ok(!identicalGymSets([bench], [{ ...bench, exercise_name: 'bench' }]));
	assert.ok(!identicalGymSets([bench], [{ ...bench, exercise_id: 'b' }]));
});

test('with no record of the start, one finished on either side is finished', () => {
	for (const [local, server] of [
		[done, draft],
		[draft, done],
	]) {
		const m = mergeGymWorkout(null, copy([bench], { metadata: local }), copy([bench], { metadata: server }));
		assert.deepEqual(m.copy.row.metadata, done);
	}
});

const bases: [string, MergeSet[], MergeSet[][], MergeSet[], string[], boolean][] = [
	['it landed alone', [bench, bench], [[bench]], [bench], ['Bench 5x60'], false],
	['it landed and more was logged on top', [bench], [[bench, row]], [bench, row, squat], ['Bench 5x60', 'Row 8x50'], false],
	['another device wrote and it never landed', [bench], [[bench, row]], [bench, squat], ['Bench 5x60'], false],
	['only the columns changed, so it never landed', [bench], [[squat]], [bench], ['Bench 5x60'], false],
	['a set taken away is there again', [bench, bench], [[bench]], [bench, bench, row], ['Bench 5x60'], true],
	['the last landed and a set it took away was logged again', [bench, bench], [[bench, row], [row]], [bench, row], ['Row 8x50'], true],
	['the first of two landed', [bench], [[bench, row], [bench, squat]], [bench, row, s('Curl', 1, 1)], ['Bench 5x60', 'Row 8x50'], false],
];
for (const [name, from, sent, held, want, unsure] of bases) {
	test(`what a save sent before stored: ${name}`, () => {
		const b = sentGymBase(copy(from), sent.map((x) => copy(x)), copy(held, { title: 'New' }));
		assert.deepEqual(show(b.base.sets), want);
		assert.equal(b.unsure, unsure);
	});
}

const known: [string, MergeSet[], [string | null, MergeSet[]][], MergeSet[], string[], string[]][] = [
	['the first of two', [bench], [['a', [bench, row]], ['b', [bench, squat]]], [bench, s('Curl', 1, 1)], ['a'], ['Bench 5x60', 'Row 8x50']],
	['none of them', [bench], [['a', [bench, row]]], [bench, row], [], ['Bench 5x60']],
	['one that took a set away', [bench, bench], [['a', [bench]]], [bench, bench, row], ['a'], ['Bench 5x60']],
	['not one that took a set away', [bench, bench], [['a', [bench]]], [bench, row], [], ['Bench 5x60', 'Bench 5x60']],
	['none, but for one sent without an id', [bench], [[null, [bench, row]], ['b', [bench, squat]]], [bench, row, squat], [], ['Bench 5x60', 'Row 8x50']],
];
for (const [name, from, sent, held, landed, want] of known) {
	test(`the account says which save it stored: ${name}`, () => {
		const b = sentGymBase(copy(from), sent.map(([saveId, x]) => ({ ...copy(x), saveId })), copy(held, { title: 'New' }), landed);
		assert.deepEqual(show(b.base.sets), want);
		assert.equal(b.unsure, false);
	});
}

test('a column a save sent before stored is where the next edit starts', () => {
	const { base } = sentGymBase(
		copy([bench], { title: 'A', notes: 'n', metadata: { gone: 1, x: 1 } }),
		[copy([bench], { title: 'B', notes: 'm', metadata: { x: 2, mine: 3 } })],
		copy([bench, row], { title: 'B', notes: 'web', metadata: { x: 9, mine: 3 } }),
	);
	assert.deepEqual(base.row, { ...base.row, title: 'B', notes: 'n', metadata: { x: 1, mine: 3 } });
});

const creates: [string, MergeSet[][], MergeSet[], number, string[], boolean?][] = [
	['the only one, whatever the account shows', [[bench, row]], [bench], 9, ['Bench 5x60', 'Row 8x50']],
	['the one whose stamp the account has', [[bench], [bench, row], [bench, squat]], [bench, row], 1, ['Bench 5x60', 'Row 8x50']],
	['a set of an older one is left to the runner once more was logged', [[bench, row], [bench, squat]], [bench, row], 9, ['Bench 5x60'], true],
	['a set the account does not show was not stored', [[bench], [bench, row]], [bench, squat], 9, ['Bench 5x60']],
];
for (const [name, sent, held, by, want, unsure = false] of creates) {
	test(`which first save is stored: ${name}`, () => {
		const made = landedGymCreate(
			sent.map((x, i) => ({ ...copy(x), at: `2026-12-26T10:00:0${i}.000Z` })),
			copy(held),
			`2026-12-26T10:00:0${by}+00:00`,
		);
		assert.deepEqual(show(made.base!.sets), want);
		assert.equal(made.unsure, unsure);
	});
}

const named: [string, [string | null, MergeSet[]][], string[], string[] | null][] = [
	['the one it names, whatever it shows', [['a', [bench]], ['b', [bench, row]]], ['a'], ['Bench 5x60']],
	['one without an id, when it names none', [[null, [bench]], ['b', [bench, row]]], [], ['Bench 5x60']],
	['none, when each had an id', [['a', [bench]], ['b', [bench, row]]], [], null],
];
for (const [name, sent, landed, want] of named) {
	test(`the account says which first save it stored: ${name}`, () => {
		const at = '2026-12-26T10:00:00.000Z';
		const made = landedGymCreate(
			sent.map(([saveId, x]) => ({ ...copy(x), at, saveId })),
			copy([bench, row]),
			'2026-12-26T11:00:00.000Z',
			landed,
		);
		assert.deepEqual(made.base && show(made.base.sets), want);
		assert.equal(made.unsure, false);
	});
}
