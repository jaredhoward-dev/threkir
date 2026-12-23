import { test } from 'node:test';
import assert from 'node:assert/strict';
import { forgetAccount } from './forget_account.ts';

const GONE = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';

function fakeStore(keys: string[], refuses: string[] = []) {
	const data = new Set(keys);
	return {
		data,
		get length() {
			return data.size;
		},
		key: (i: number) => [...data][i] ?? null,
		removeItem(key: string) {
			if (refuses.includes(key)) throw new Error(`refused ${key}`);
			data.delete(key);
		},
	};
}

test("every key of the deleted account goes, another account's and the browser's own stay", () => {
	const store = fakeStore([
		`water_ml_${GONE}_2026-12-20`,
		`water_queue_${GONE}`,
		`run_app.goals_v1:${GONE}`,
		`run_app.disclosure_v1:gear:${GONE}`,
		`coach_chat:${GONE}:no_plan`,
		`water_queue_${OTHER}`,
		`run_app.goals_v1:${OTHER}`,
		'water_ml_anon_2026-12-20',
		'run_app.theme',
	]);
	forgetAccount(store, GONE);
	assert.deepEqual(
		[...store.data],
		[`water_queue_${OTHER}`, `run_app.goals_v1:${OTHER}`, 'water_ml_anon_2026-12-20', 'run_app.theme'],
	);
});

test('one key that cannot be removed does not keep the rest, and is reported', () => {
	const stuck = `water_queue_${GONE}`;
	const store = fakeStore([stuck, `run_app.goals_v1:${GONE}`], [stuck]);
	assert.throws(() => forgetAccount(store, GONE), /refused/);
	assert.deepEqual([...store.data], [stuck]);
});

test('no user id removes nothing', () => {
	const store = fakeStore(['run_app.theme']);
	forgetAccount(store, '');
	assert.deepEqual([...store.data], ['run_app.theme']);
});
