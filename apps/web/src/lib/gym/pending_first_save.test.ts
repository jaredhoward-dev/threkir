import { test } from 'node:test';
import assert from 'node:assert/strict';

import { draftMetadata, restoreSessionDraft } from './gym_session_draft.ts';
import type { RoutineStep } from './gym_routine.ts';
import { dropFirstSave, dropFirstSaves, keepFirstSave, keptFirstSave, type PendingFirstSave } from './pending_first_save.ts';

const step = {
	exerciseName: 'Squat',
	exerciseKey: 'squat',
	position: 0,
	supersetGroup: null,
	supersetOrder: null,
	setIndex: 0,
	setType: 'working',
	targetRepsMin: 5,
	targetRepsMax: null,
	targetWeightKg: 60,
	targetPercent1rm: null,
	targetRpe: null,
	restS: null,
	targetDurationS: null,
	targetDistanceM: null,
} satisfies RoutineStep;
const entered = { reps: 5, weightKg: 60, rpe: null, durationS: null, distanceM: null };
const metadata = draftMetadata('r', [step, step], [{ kind: 'logged', entered }], 1, '2026-12-31T10:00:00Z');
const pending: PendingFirstSave = {
	id: 'w',
	title: 'Legs',
	duration_s: 60,
	metadata,
	created: [
		{
			row: { title: 'Legs', duration_s: 60, notes: null, is_public: false, metadata },
			sets: [{ exercise_name: 'Squat', reps: 5 }],
			at: '2026-12-31T10:00:00.000Z',
			saveId: 's1',
		},
	],
};

function fake(refuses = false) {
	const data = new Map<string, string>();
	return {
		data,
		getItem: (k: string) => data.get(k) ?? null,
		setItem(k: string, v: string) {
			if (refuses) throw new Error('QuotaExceededError');
			data.set(k, v);
		},
		removeItem: (k: string) => void data.delete(k),
		get length() {
			return data.size;
		},
		key: (i: number) => [...data.keys()][i] ?? null,
	};
}

test('a session kept is read back whole, by its runner and for its routine only', () => {
	const store = fake();
	keepFirstSave('me', 'r', pending, store);
	const kept = keptFirstSave('me', 'r', store);
	assert.deepEqual(kept, pending);
	assert.equal(restoreSessionDraft(kept!.metadata, 2)?.currentIndex, 1);
	assert.equal(keptFirstSave('someone', 'r', store), null);
	assert.equal(keptFirstSave('me', 'other', store), null);
	assert.ok([...store.data.keys()].every((k) => k.includes('me')), 'an account deletion finds its keys by the id');
	dropFirstSave('me', 'r', store);
	assert.equal(keptFirstSave('me', 'r', store), null);
});

test('a session ended elsewhere is dropped by its workout, and a sign-out drops all of one runner', () => {
	const store = fake();
	const fill = () => {
		keepFirstSave('me', 'r', pending, store);
		keepFirstSave('me', 'r2', { ...pending, id: 'w2' }, store);
		keepFirstSave('me', 'r3', { ...pending, id: 'w3' }, store);
		keepFirstSave('someone', 'r', pending, store);
		store.setItem('gym_first_save_me_broken', '{');
		store.setItem('other', 'x');
	};
	fill();
	dropFirstSaves('me', 'w', store);
	assert.equal(keptFirstSave('me', 'r', store), null);
	assert.equal(keptFirstSave('me', 'r2', store)?.id, 'w2');
	assert.equal(keptFirstSave('someone', 'r', store)?.id, 'w');
	fill();
	dropFirstSaves('me', null, store);
	assert.deepEqual([...store.data.keys()].sort(), ['gym_first_save_someone_r', 'other']);
	assert.doesNotThrow(() => dropFirstSaves('me', null, null));
});

test('one that cannot be replayed whole is not taken up', () => {
	const store = fake();
	for (const bad of ['{', '[]', '{}', JSON.stringify({ ...pending, created: [] }), JSON.stringify({ ...pending, created: [{}] }), JSON.stringify({ ...pending, metadata: {} })]) {
		store.data.set('gym_first_save_me_r', bad);
		assert.equal(keptFirstSave('me', 'r', store), null, bad);
	}
});

test('no storage, or a full one, does not stop the save', () => {
	assert.doesNotThrow(() => keepFirstSave('me', 'r', pending, fake(true)));
	assert.doesNotThrow(() => keepFirstSave('me', 'r', pending, null));
	assert.equal(keptFirstSave('me', 'r', null), null);
});
