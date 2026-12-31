import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	answerArrived,
	COACH_REPLY_OVERDUE_MS,
	liveRowIndex,
	mayHaveSaved,
	overdueQuestion,
	savedQuestionId,
	stillCut,
	turnInHand,
	type TurnMessage,
} from './coach_turn.ts';

const user = (id: string | null, content: string): TurnMessage => ({ id, role: 'user', content });
const coach = (id: string | null, content: string): TurnMessage => ({ id, role: 'assistant', content });

test('only a refusal proves a question was not saved', () => {
	for (const status of [400, 401, 403, 404, 409, 429]) assert.equal(mayHaveSaved(status), false, String(status));
	for (const status of [null, 200, 500, 502, 503, 504]) assert.equal(mayHaveSaved(status), true, String(status));
});

test('a saved question is a row that was not there before', () => {
	const rows = [user('a', 'How far?'), coach('b', 'Easy 5k.'), user('c', 'How far?')];
	assert.equal(savedQuestionId(rows, new Set(['a', 'b']), 'How far?'), 'c');
});

test('the same question asked earlier is not proof this one was saved', () => {
	const rows = [user('a', 'How far?'), coach('b', 'Easy 5k.')];
	assert.equal(savedQuestionId(rows, new Set(['a', 'b']), 'How far?'), null);
	assert.equal(savedQuestionId([coach('d', 'How far?')], new Set(), 'How far?'), null);
	assert.equal(savedQuestionId([user('d', 'How fast?')], new Set(), 'How far?'), null);
});

test('a live row lands on the bubble already drawn for it', () => {
	const shown = [user('a', 'One'), user(null, 'Two'), coach(null, 'Run ea')];
	assert.equal(liveRowIndex(shown, { id: 'a', role: 'user', content: 'One' }), 0);
	assert.equal(liveRowIndex(shown, { id: 'x', role: 'user', content: 'Two' }), 1);
	assert.equal(liveRowIndex(shown, { id: 'y', role: 'assistant', content: 'Run easy today.' }), 2);
});

test('a live row that is no bubble on screen is a message of its own', () => {
	const shown = [user('a', 'One'), user(null, 'Two'), coach(null, '')];
	assert.equal(liveRowIndex(shown, { id: 'x', role: 'user', content: 'Three' }), -1);
	assert.equal(liveRowIndex(shown, { id: 'x', role: 'user', content: 'One' }), -1);
	assert.equal(liveRowIndex(shown, { id: 'y', role: 'assistant', content: 'Run easy.' }), -1);
});

test('an answer is cut until something follows it', () => {
	const none = { questionId: 'a', partial: '', turnId: null };
	const part = { questionId: 'a', partial: 'Run ea', turnId: 't1' };
	assert.equal(stillCut([user('a', 'One')], none), true);
	assert.equal(stillCut([user('a', 'One'), coach(null, 'Run ea')], part), true);
	assert.equal(stillCut([user('a', 'One'), coach('b', 'Run easy.')], none), false);
	assert.equal(stillCut([user('a', 'One'), coach('b', 'Run easy.')], part), false);
	assert.equal(stillCut([user('a', 'One'), coach('b', 'Run ea'), user('c', 'Two')], part), false);
	assert.equal(stillCut([user('z', 'One')], none), false);
	assert.equal(stillCut([user('a', 'One')], null), false);
});

test('a question left without a reply is cut only once the reply is overdue', () => {
	const asked = 1_000_000;
	const late = asked + COACH_REPLY_OVERDUE_MS + 1;
	assert.deepEqual(overdueQuestion(user('a', 'One'), asked, late), {
		questionId: 'a',
		partial: '',
		turnId: null,
	});
	assert.equal(overdueQuestion(user('a', 'One'), asked, asked + 30_000), null);
	assert.equal(overdueQuestion(coach('b', 'Run easy.'), asked, late), null);
	assert.equal(overdueQuestion(user(null, 'One'), asked, late), null);
	assert.equal(overdueQuestion(user('a', 'One'), Number.NaN, late), null);
	assert.equal(overdueQuestion(undefined, asked, late), null);
});

test('only a 409 that names the question says the server has it in hand', () => {
	assert.equal(turnInHand(409, 'coach_turn_answering'), true);
	assert.equal(turnInHand(409, 'coach_turn_answered'), true);
	assert.equal(turnInHand(409, undefined), false);
	assert.equal(turnInHand(503, 'coach_turn_answering'), false);
});

test('an answer has arrived when the conversation ends with one that is new', () => {
	const rows = [user('a', 'How far?'), coach('b', 'Easy 5k.')];
	assert.equal(answerArrived(rows, new Set(['a'])), true);
	assert.equal(answerArrived(rows, new Set(['a', 'b'])), false);
	assert.equal(answerArrived(rows.slice(0, 1), new Set()), false);
	assert.equal(answerArrived([], new Set()), false);
});
