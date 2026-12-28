import { test } from 'node:test';
import assert from 'node:assert/strict';

import { findResumable } from './gym_resumable';
import { draftMetadata } from './gym_session_draft';

const old = {
	id: 'w1',
	title: 'Push day',
	metadata: { routine_id: 'r1', gym_session_draft: { saved_at: '2026-01-01T00:00:00Z', results: [] } },
};
const never = async () => assert.fail('no routine is needed');

test('the routine is asked for by its own id, however many newer ones there are', async () => {
	const asked: string[] = [];
	const found = await findResumable([{ id: 'w0', title: null, metadata: null }, old], async (id) => {
		asked.push(id);
		return { routine: { title: 'Push day, renamed' } };
	});
	assert.deepEqual(asked, ['r1']);
	assert.deepEqual(found, { draft: old, routineId: 'r1', title: 'Push day, renamed' });
});

test('a routine that is gone keeps the session, with nothing to resume', async () => {
	assert.deepEqual(await findResumable([old], async () => null), { draft: old, routineId: null, title: 'Push day' });
});

test('a failed read is thrown, never taken for a routine that is gone', async () => {
	await assert.rejects(
		findResumable([old], async () => {
			throw new Error('offline');
		}),
		/offline/,
	);
});

test('a session that carries its own steps, or no session at all, reads no routine', async () => {
	const step = {
		exerciseName: 'Squat',
		exerciseKey: 'squat',
		setIndex: 0,
		setType: 'working' as const,
		targetRepsMin: 5,
		targetRepsMax: null,
		targetWeightKg: 60,
		targetPercent1rm: null,
		targetRpe: null,
		restS: null,
		targetDurationS: null,
		targetDistanceM: null,
		supersetGroup: null,
	};
	const own = {
		title: 'Legs',
		metadata: draftMetadata('r2', [step as never], [], 0, '2026-01-01T00:00:00Z'),
	};
	assert.deepEqual(await findResumable([own], never), { draft: own, routineId: 'r2', title: 'Legs' });
	assert.equal(await findResumable([{ title: 'Done', metadata: { routine_id: 'r1' } }], never), null);
});
