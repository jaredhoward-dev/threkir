import { test } from 'node:test';
import assert from 'node:assert/strict';
import { dropSessionResumeCheckin, loadSessionResume, saveSessionResume } from './session_resume_store';
import { clearSessionResume, sessionResumeKey } from './session_resume_key';
import type { SessionResumeRecord } from './session_resume';

const record: SessionResumeRecord = {
	v: 1,
	planId: 'p1',
	planUpdatedAt: '2026-12-18T10:00:00Z',
	planTitle: 'Morning flow',
	stepIndex: 0,
	stepKey: 'a:1',
	phase: 'waiting',
	startedAtMs: 1,
	savedAtMs: 2,
	activeMs: 0,
	results: [],
	checkin: null,
	workoutId: null,
	catchUp: null
};

function withStorage(storage: unknown, body: () => void) {
	(globalThis as Record<string, unknown>).localStorage = storage;
	try {
		body();
	} finally {
		delete (globalThis as Record<string, unknown>).localStorage;
	}
}

test('a saved record loads back for its user only, and clear removes it', () => {
	const map = new Map<string, string>();
	withStorage(
		{
			getItem: (k: string) => map.get(k) ?? null,
			setItem: (k: string, v: string) => void map.set(k, v),
			removeItem: (k: string) => void map.delete(k)
		},
		() => {
			saveSessionResume('u1', record);
			assert.ok(map.has(sessionResumeKey('u1')));
			assert.deepEqual(loadSessionResume('u1'), record);
			assert.equal(loadSessionResume('u2'), null);
			clearSessionResume('u1');
			assert.equal(loadSessionResume('u1'), null);
		}
	);
});

test('withdrawing consent drops the check-in and keeps the session', () => {
	const map = new Map<string, string>();
	withStorage(
		{
			getItem: (k: string) => map.get(k) ?? null,
			setItem: (k: string, v: string) => void map.set(k, v),
			removeItem: (k: string) => void map.delete(k)
		},
		() => {
			saveSessionResume('u1', { ...record, checkin: { label: 'Back?', score: 6 } });
			dropSessionResumeCheckin('u1');
			assert.deepEqual(loadSessionResume('u1'), record);
			dropSessionResumeCheckin('u2');
			assert.equal(loadSessionResume('u2'), null);
		}
	);
});

test('a corrupt record loads as null', () => {
	withStorage({ getItem: () => '{oops' }, () => {
		assert.equal(loadSessionResume('u1'), null);
	});
});

test('no storage and throwing storage never throw', () => {
	assert.equal(loadSessionResume('u1'), null);
	assert.doesNotThrow(() => saveSessionResume('u1', record));
	const throwing = () => {
		throw new Error('quota');
	};
	withStorage({ getItem: throwing, setItem: throwing, removeItem: throwing }, () => {
		assert.equal(loadSessionResume('u1'), null);
		assert.doesNotThrow(() => saveSessionResume('u1', record));
		assert.doesNotThrow(() => clearSessionResume('u1'));
	});
});
