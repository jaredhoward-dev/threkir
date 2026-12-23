import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	BOARD_PROMPT_DISMISSED_MAX,
	boardPromptStorageKey,
	boardPromptTime,
	parseDismissedRuns,
	withDismissedRun,
} from './board_prompt.ts';

const counted = { id: 'a', state: 'ok', counts_on_boards: true };
const ask = { owner: true, isPrivate: true, dismissed: false, times: [counted] };

test('the owner of a private run with a counted time is asked, about that time', () => {
	assert.equal(boardPromptTime(ask), counted);
});

test('the first time is the one named when the run holds several', () => {
	const second = { id: 'b', state: 'ok', counts_on_boards: true };
	assert.equal(boardPromptTime({ ...ask, times: [counted, second] }), counted);
});

test('nobody but the owner is asked', () => {
	assert.equal(boardPromptTime({ ...ask, owner: false }), null);
});

test('a run that is not private, or whose audience is unknown, is not asked about', () => {
	assert.equal(boardPromptTime({ ...ask, isPrivate: false }), null);
});

test('a run answered "Not now" is not asked about again', () => {
	assert.equal(boardPromptTime({ ...ask, dismissed: true }), null);
});

test('a run with no course time is not asked about', () => {
	assert.equal(boardPromptTime({ ...ask, times: [] }), null);
});

test('a time off the board for another reason leaves the prompt out, whatever else the run holds', () => {
	for (const off of [
		{ id: 'x', state: 'ok', counts_on_boards: false },
		{ id: 'x', state: 'excluded', counts_on_boards: false },
		{ id: 'x', state: 'under_review', counts_on_boards: false },
		{ id: 'x', state: 'a_state_from_later', counts_on_boards: true },
	]) {
		assert.equal(boardPromptTime({ ...ask, times: [off] }), null, off.state);
		assert.equal(boardPromptTime({ ...ask, times: [counted, off] }), null, off.state);
	}
});

test('an unclaimed time neither blocks the prompt nor is named by it', () => {
	const unclaimed = { id: 'u', state: 'unclaimed', counts_on_boards: false };
	const held = { id: 'x', state: 'under_review', counts_on_boards: false };
	assert.equal(boardPromptTime({ ...ask, times: [unclaimed, counted] }), counted);
	assert.equal(boardPromptTime({ ...ask, times: [counted, unclaimed] }), counted);
	assert.equal(boardPromptTime({ ...ask, times: [unclaimed] }), null);
	assert.equal(boardPromptTime({ ...ask, times: [unclaimed, counted, held] }), null);
});

test('the stored list keeps run ids only, each once', () => {
	assert.deepEqual(parseDismissedRuns(['a', 'b', 'a', '', 7, null]), ['a', 'b']);
	for (const junk of [null, undefined, 'a', { a: true }, 3]) {
		assert.deepEqual(parseDismissedRuns(junk), []);
	}
});

test('a dismissed run goes last, once, and the oldest drop past the cap', () => {
	assert.deepEqual(withDismissedRun(['a', 'b'], 'c'), ['a', 'b', 'c']);
	assert.deepEqual(withDismissedRun(['a', 'b'], 'a'), ['b', 'a']);
	const full = Array.from({ length: BOARD_PROMPT_DISMISSED_MAX }, (_, i) => `r${i}`);
	const next = withDismissedRun(full, 'new');
	assert.equal(next.length, BOARD_PROMPT_DISMISSED_MAX);
	assert.equal(next[0], 'r1');
	assert.equal(next.at(-1), 'new');
	assert.equal(parseDismissedRuns([...full, 'new']).length, BOARD_PROMPT_DISMISSED_MAX);
});

test('the storage key carries the account, so a shared browser keeps each account its own answers', () => {
	assert.equal(boardPromptStorageKey('u-1'), 'run_app.board_prompt_dismissed_v1:u-1');
});
