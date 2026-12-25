import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { exerciseDemosGateKey, settleExerciseDemosGate, type GateStore } from './gate';

const ANNA = '11111111-1111-4111-8111-111111111111';
const BEN = '22222222-2222-4222-8222-222222222222';
const ON = { ok: true, enabled: true } as const;
const OFF = { ok: true, enabled: false } as const;
const FAILED = { ok: false } as const;

function fakeStore(): GateStore & { data: Map<string, string>; reads: string[] } {
	const data = new Map<string, string>();
	const reads: string[] = [];
	return {
		data,
		reads,
		getItem: (k) => {
			reads.push(k);
			return data.get(k) ?? null;
		},
		setItem: (k, v) => void data.set(k, v),
		removeItem: (k) => void data.delete(k),
	};
}

const blocked: GateStore = {
	getItem: () => {
		throw new Error('blocked');
	},
	setItem: () => {
		throw new Error('blocked');
	},
	removeItem: () => {
		throw new Error('blocked');
	},
};

test('a first read that fails with nothing stored is off', () => {
	const store = fakeStore();
	assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), false);
	assert.equal(store.data.size, 0);
});

test('a server on is stored under the user, and a later failed read uses it', () => {
	const store = fakeStore();
	assert.equal(settleExerciseDemosGate(ON, ANNA, store), true);
	assert.deepEqual([...store.data.keys()], [exerciseDemosGateKey(ANNA)]);
	assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), true);
});

test('a server off clears what was stored, so a later failed read is off', () => {
	const store = fakeStore();
	settleExerciseDemosGate(ON, ANNA, store);
	assert.equal(settleExerciseDemosGate(OFF, ANNA, store), false);
	assert.equal(store.data.size, 0);
	assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), false);
});

test("another user's key is never read", () => {
	const store = fakeStore();
	settleExerciseDemosGate(ON, ANNA, store);
	assert.equal(settleExerciseDemosGate(FAILED, BEN, store), false);
	assert.deepEqual(store.reads, [exerciseDemosGateKey(BEN)]);
	assert.equal(settleExerciseDemosGate(OFF, BEN, store), false);
	assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), true);
});

test('signed out, nothing is read or stored', () => {
	const store = fakeStore();
	settleExerciseDemosGate(ON, ANNA, store);
	assert.equal(settleExerciseDemosGate(FAILED, null, store), false);
	assert.equal(settleExerciseDemosGate(ON, null, store), true);
	assert.equal(settleExerciseDemosGate(OFF, null, store), false);
	assert.deepEqual(store.reads, []);
	assert.deepEqual([...store.data.keys()], [exerciseDemosGateKey(ANNA)]);
});

test('storage that is missing or throws means no memory, and the server answer stands', () => {
	for (const store of [null, blocked]) {
		assert.equal(settleExerciseDemosGate(ON, ANNA, store), true);
		assert.equal(settleExerciseDemosGate(OFF, ANNA, store), false);
		assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), false);
	}
});

test('only the stored on value counts', () => {
	const store = fakeStore();
	store.data.set(exerciseDemosGateKey(ANNA), 'true');
	assert.equal(settleExerciseDemosGate(FAILED, ANNA, store), false);
});

test('the key holds the user id, so deleting the account forgets it', () => {
	assert.ok(exerciseDemosGateKey(ANNA).includes(ANNA));
});
