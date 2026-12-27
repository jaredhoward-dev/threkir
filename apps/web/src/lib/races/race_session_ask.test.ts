import { test } from 'node:test';
import assert from 'node:assert/strict';

import { RaceSessionAsks } from './race_session_ask.ts';

function server() {
	const state: { code: string | null; asks: number } = { code: null, asks: 0 };
	const asked = new RaceSessionAsks(async () => {
		state.asks++;
		return state.code === null
			? { data: true, error: null }
			: { data: null, error: { code: state.code, message: 'refused' } };
	});
	return Object.assign(state, { asked });
}

test('an ask the server did not answer is a failure, and so is the next one a rowless read makes', async () => {
	const s = server();
	s.code = '57014';
	await assert.rejects(s.asked.ask('e1', 't1'));
	await assert.rejects(s.asked.askIfOwed('e1', 't1'));
	assert.equal(s.asks, 2);
});

test('a rowless read that asks again and is answered has a row to read, once', async () => {
	const s = server();
	s.code = '57014';
	await assert.rejects(s.asked.ask('e1', 't1'));
	s.code = null;
	assert.equal(await s.asked.askIfOwed('e1', 't1'), true);
	assert.equal(await s.asked.askIfOwed('e1', 't1'), false);
	assert.equal(s.asks, 2);
});

test('a refusal is an answer: no race, and it is not asked for again', async () => {
	for (const code of ['23514', '42501']) {
		const s = server();
		s.code = code;
		assert.equal(await s.asked.ask('e1', 't1'), false);
		assert.equal(await s.asked.askIfOwed('e1', 't1'), false);
		assert.equal(s.asks, 1, code);
	}
});

test('a race nobody asked for, or another date of one that is owed, is not asked for', async () => {
	const s = server();
	s.code = '57014';
	await assert.rejects(s.asked.ask('e1', 't1'));
	assert.equal(await s.asked.askIfOwed('e1', 't2'), false);
	assert.equal(await s.asked.askIfOwed('e2', 't1'), false);
	assert.equal(s.asks, 1);
});
