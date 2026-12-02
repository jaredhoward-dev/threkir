import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aroundSlot } from './slot_parts.ts';
import { withoutFinalStop } from './sentence_join.ts';
import { interpolate } from './interpolate.ts';
import { en } from './locales/en';
import { messages as ja } from './locales/ja';
import { messages as fr } from './locales/fr';

test('the marked-up piece sits where the locale template puts it', () => {
	const intro = (dict: Record<string, string>) =>
		aroundSlot((slot) => interpolate(dict['common.sentencePair'], { first: slot, second: 'Tell us.' }));
	assert.deepEqual(intro(en), { before: '', after: '. Tell us.' });
	assert.deepEqual(intro(ja), { before: '', after: '。Tell us.' });

	const radius = (dict: Record<string, string>) =>
		aroundSlot((slot) => interpolate(dict['common.labelValue'], { label: 'Radius', value: slot }));
	assert.deepEqual(radius(en), { before: 'Radius: ', after: '' });
	assert.deepEqual(radius(ja), { before: 'Radius：', after: '' });
	assert.deepEqual(radius(fr), { before: 'Radius : ', after: '' });
});

test('a template without the slot keeps its whole text before it', () => {
	assert.deepEqual(aroundSlot(() => 'No slot here'), { before: 'No slot here', after: '' });
});

test('a first sentence that brings its own full stop is joined without a second', () => {
	const pair = (dict: Record<string, string>, first: string) =>
		interpolate(dict['common.sentencePair'], { first: withoutFinalStop(first), second: 'Undo.' });
	assert.equal(pair(en, 'Course removed.'), 'Course removed. Undo.');
	assert.equal(pair(en, 'Comment removed'), 'Comment removed. Undo.');
	assert.equal(pair(ja, 'コースを削除しました。'), 'コースを削除しました。Undo.');
	assert.equal(withoutFinalStop('Remove it?'), 'Remove it?');
});
