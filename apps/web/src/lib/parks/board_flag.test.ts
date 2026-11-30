import { test } from 'node:test';
import assert from 'node:assert/strict';
import { canFlagEntry, FLAG_NOTE_MAX, flagNoteValid, trimFlagNote } from './board_flag.ts';

test('canFlagEntry: a signed-in runner may flag another runner', () => {
	assert.equal(canFlagEntry('runner-a', 'runner-b'), true);
});

test('canFlagEntry: never your own time', () => {
	assert.equal(canFlagEntry('runner-a', 'runner-a'), false);
});

test('canFlagEntry: signed out offers nothing', () => {
	assert.equal(canFlagEntry('runner-a', null), false);
	assert.equal(canFlagEntry('runner-a', undefined), false);
	assert.equal(canFlagEntry('runner-a', ''), false);
});

test('trimFlagNote: strips leading and trailing whitespace, newlines included', () => {
	assert.equal(trimFlagNote('\n\t  GPS jumps  \n'), 'GPS jumps');
	assert.equal(trimFlagNote('inner  space kept'), 'inner  space kept');
});

test('flagNoteValid: a blank note is refused', () => {
	assert.equal(flagNoteValid(''), false);
	assert.equal(flagNoteValid('   \n'), false);
});

test('flagNoteValid: 1 to 500 characters after trimming', () => {
	assert.equal(flagNoteValid('x'), true);
	assert.equal(flagNoteValid('x'.repeat(FLAG_NOTE_MAX)), true);
	assert.equal(flagNoteValid('x'.repeat(FLAG_NOTE_MAX + 1)), false);
	assert.equal(flagNoteValid(`  ${'x'.repeat(FLAG_NOTE_MAX)}  `), true);
});

test('flagNoteValid: counts code points, as Postgres length() does', () => {
	assert.equal(flagNoteValid('\u{1F3C3}'.repeat(FLAG_NOTE_MAX)), true);
	assert.equal(flagNoteValid('\u{1F3C3}'.repeat(FLAG_NOTE_MAX + 1)), false);
});
