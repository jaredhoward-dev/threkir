import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { FILE_STEM_MAX_BYTES, safeFileStem } from './file_name.ts';

describe('safeFileStem', () => {
	it('keeps a plain name, with spaces as underscores', () => {
		assert.equal(safeFileStem('River Loop 5K', 'course'), 'River_Loop_5K');
	});

	it('keeps accented letters', () => {
		assert.equal(safeFileStem('Lac-Mégantic', 'course'), 'Lac-Mégantic');
	});

	it('keeps a name in Japanese', () => {
		assert.equal(safeFileStem('代々木公園 5キロ', 'course'), '代々木公園_5キロ');
	});

	it('keeps Cyrillic, Arabic and an emoji', () => {
		assert.equal(safeFileStem('Парк Победы', 'course'), 'Парк_Победы');
		assert.equal(safeFileStem('حديقة الأزهر', 'course'), 'حديقة_الأزهر');
		assert.equal(safeFileStem('Hill 🏔 Loop', 'course'), 'Hill_🏔_Loop');
	});

	it('keeps punctuation a filesystem accepts', () => {
		assert.equal(safeFileStem("O'Neill's Loop (short), v1.2", 'course'), "O'Neill's_Loop_(short),_v1.2");
	});

	it('turns path separators into a break between words', () => {
		assert.equal(safeFileStem('Out/Back', 'course'), 'Out_Back');
		assert.equal(safeFileStem('..\\..\\etc/passwd', 'course'), 'etc_passwd');
	});

	it('removes the characters Windows reserves', () => {
		assert.equal(safeFileStem('North: "Ridge" <5K>|?*', 'course'), 'North_Ridge_5K');
	});

	it('removes control characters', () => {
		assert.equal(safeFileStem('Lake\u0000\u0007 Loop\u007f\u0085', 'course'), 'Lake_Loop');
	});

	it('folds every kind of whitespace run into one underscore', () => {
		assert.equal(safeFileStem('Lake \t\n\u00a0\u3000 Loop', 'course'), 'Lake_Loop');
	});

	it('removes dots and spaces at either end', () => {
		assert.equal(safeFileStem(' . ..hidden loop.. . ', 'course'), 'hidden_loop');
	});

	it('falls back when nothing is left', () => {
		assert.equal(safeFileStem('', 'course'), 'course');
		assert.equal(safeFileStem(' ... ', 'course'), 'course');
		assert.equal(safeFileStem('///???', 'route'), 'route');
	});

	it('sets a Windows device name apart', () => {
		assert.equal(safeFileStem('CON', 'course'), '_CON');
		assert.equal(safeFileStem('nul', 'course'), '_nul');
		assert.equal(safeFileStem('com1.backup', 'course'), '_com1.backup');
		assert.equal(safeFileStem('Conway', 'course'), 'Conway');
		assert.equal(safeFileStem('COM10', 'course'), 'COM10');
	});

	it('cuts an over-long ASCII name at the byte limit', () => {
		const stem = safeFileStem('a'.repeat(300), 'course');
		assert.equal(stem, 'a'.repeat(FILE_STEM_MAX_BYTES));
	});

	it('cuts an over-long name between characters, never inside one', () => {
		assert.equal(safeFileStem('公'.repeat(100), 'course'), '公'.repeat(66));
		assert.equal(safeFileStem('🏔'.repeat(60), 'course'), '🏔'.repeat(50));
		assert.equal(safeFileStem('a' + 'é'.repeat(120), 'course'), 'a' + 'é'.repeat(99));
	});

	it('leaves no dot or space where the cut falls', () => {
		const stem = safeFileStem('a'.repeat(198) + ' . tail', 'course');
		assert.equal(stem, 'a'.repeat(198));
	});

	it('drops half of a broken surrogate pair', () => {
		assert.equal(safeFileStem('Loop\ud83c', 'course'), 'Loop');
		assert.equal(safeFileStem('A\udfd4B', 'course'), 'A_B');
	});

	it('removes bidi controls and zero-width marks', () => {
		assert.equal(safeFileStem('Loop\u202egpx.exe', 'course'), 'Loopgpx.exe');
		assert.equal(safeFileStem('\u2066River\u2069 \u200bLoop\u200e\ufeff', 'course'), 'River_Loop');
		assert.equal(safeFileStem('Lo\u00adop\u2060 5K\u061c', 'course'), 'Loop_5K');
	});

	it('sees through hidden characters to an empty or reserved name', () => {
		assert.equal(safeFileStem('\u200b\u2060\u202e', 'course'), 'course');
		assert.equal(safeFileStem('C\u200bON', 'course'), '_CON');
		assert.equal(safeFileStem('\u200b..Loop', 'course'), 'Loop');
	});

	it('keeps a non-joiner between Persian letters and drops one between Latin ones', () => {
		assert.equal(safeFileStem('مسیر می\u200cدویم', 'course'), 'مسیر_می\u200cدویم');
		assert.equal(safeFileStem('Lo\u200cop\u200d 5K', 'course'), 'Loop_5K');
		assert.equal(safeFileStem('می\u200c\u200c', 'course'), 'می');
	});

	it('keeps a joiner after an Indic virama, at the end of a word too', () => {
		assert.equal(safeFileStem('ශ\u0dca\u200dරී පාර', 'course'), 'ශ\u0dca\u200dරී_පාර');
		assert.equal(safeFileStem('അവന\u0d4d\u200d', 'course'), 'അവന\u0d4d\u200d');
	});

	it('keeps a joined emoji whole', () => {
		assert.equal(safeFileStem('👩\u200d🦰 Loop', 'course'), '👩\u200d🦰_Loop');
		assert.equal(safeFileStem('❤\ufe0f\u200d🔥 Hill', 'course'), '❤\ufe0f\u200d🔥_Hill');
	});

	it('leaves no dangling joiner where the cut falls', () => {
		assert.equal(safeFileStem('a'.repeat(193) + '👩\u200d🦰', 'course'), 'a'.repeat(193) + '👩');
	});
});
