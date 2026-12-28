import { test } from 'node:test';
import assert from 'node:assert/strict';
import { charCount, clampChars, withinChars } from './char_limit.ts';

// Mirrored by apps/mobile_android/test/char_limit_test.dart.

const RUNNER = String.fromCodePoint(0x1f3c3);
const FAMILY = String.fromCodePoint(0x1f468, 0x200d, 0x1f469, 0x200d, 0x1f467, 0x200d, 0x1f466);

test('charCount: counts code points, as char_length does', () => {
	assert.equal(charCount(''), 0);
	assert.equal(charCount('tempo'), 5);
	assert.equal(charCount(RUNNER), 1);
	assert.equal(charCount(FAMILY), 7);
	assert.equal(charCount('e\u0301'), 2);
	assert.equal(charCount('a\nb'), 3);
});

test('charCount: no text is zero characters', () => {
	assert.equal(charCount(null), 0);
	assert.equal(charCount(undefined), 0);
});

test('withinChars: takes text that is long only in UTF-16 units', () => {
	assert.equal(withinChars(RUNNER.repeat(60), 60), true);
	assert.equal(withinChars(RUNNER.repeat(61), 60), false);
});

test('withinChars: refuses joined emoji a grapheme count would let through', () => {
	assert.equal(withinChars(FAMILY.repeat(8), 60), true);
	assert.equal(withinChars(FAMILY.repeat(9), 60), false);
});

test('clampChars: keeps whole characters and never half of one', () => {
	assert.equal(clampChars('tempo', 5), 'tempo');
	assert.equal(clampChars('tempo run', 5), 'tempo');
	assert.equal(clampChars(RUNNER.repeat(3), 2), RUNNER.repeat(2));
	assert.equal(clampChars('', 5), '');
});
