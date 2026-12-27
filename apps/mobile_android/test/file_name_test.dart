import 'package:flutter_test/flutter_test.dart';

import '../lib/file_name.dart';

void main() {
  group('safeFileStem', () {
    test('keeps a plain name, with spaces as underscores', () {
      expect(safeFileStem('River Loop 5K', 'course'), 'River_Loop_5K');
    });

    test('keeps accented letters', () {
      expect(safeFileStem('Lac-Mégantic', 'course'), 'Lac-Mégantic');
    });

    test('keeps a name in Japanese', () {
      expect(safeFileStem('代々木公園 5キロ', 'course'), '代々木公園_5キロ');
    });

    test('keeps Cyrillic, Arabic and an emoji', () {
      expect(safeFileStem('Парк Победы', 'course'), 'Парк_Победы');
      expect(safeFileStem('حديقة الأزهر', 'course'), 'حديقة_الأزهر');
      expect(safeFileStem('Hill 🏔 Loop', 'course'), 'Hill_🏔_Loop');
    });

    test('keeps punctuation a filesystem accepts', () {
      expect(
        safeFileStem("O'Neill's Loop (short), v1.2", 'course'),
        "O'Neill's_Loop_(short),_v1.2",
      );
    });

    test('turns path separators into a break between words', () {
      expect(safeFileStem('Out/Back', 'course'), 'Out_Back');
      expect(safeFileStem(r'..\..\etc/passwd', 'course'), 'etc_passwd');
    });

    test('removes the characters Windows reserves', () {
      expect(safeFileStem('North: "Ridge" <5K>|?*', 'course'), 'North_Ridge_5K');
    });

    test('removes control characters', () {
      expect(
        safeFileStem('Lake\u0000\u0007 Loop\u007f\u0085', 'course'),
        'Lake_Loop',
      );
    });

    test('folds every kind of whitespace run into one underscore', () {
      expect(safeFileStem('Lake \t\n\u00a0\u3000 Loop', 'course'), 'Lake_Loop');
    });

    test('removes dots and spaces at either end', () {
      expect(safeFileStem(' . ..hidden loop.. . ', 'course'), 'hidden_loop');
    });

    test('falls back when nothing is left', () {
      expect(safeFileStem('', 'course'), 'course');
      expect(safeFileStem(' ... ', 'course'), 'course');
      expect(safeFileStem('///???', 'route'), 'route');
    });

    test('sets a Windows device name apart', () {
      expect(safeFileStem('CON', 'course'), '_CON');
      expect(safeFileStem('nul', 'course'), '_nul');
      expect(safeFileStem('com1.backup', 'course'), '_com1.backup');
      expect(safeFileStem('Conway', 'course'), 'Conway');
      expect(safeFileStem('COM10', 'course'), 'COM10');
    });

    test('cuts an over-long ASCII name at the byte limit', () {
      final stem = safeFileStem('a' * 300, 'course');
      expect(stem, 'a' * fileStemMaxBytes);
    });

    test('cuts an over-long name between characters, never inside one', () {
      expect(safeFileStem('公' * 100, 'course'), '公' * 66);
      expect(safeFileStem('🏔' * 60, 'course'), '🏔' * 50);
      expect(safeFileStem('a${'é' * 120}', 'course'), 'a${'é' * 99}');
    });

    test('leaves no dot or space where the cut falls', () {
      final stem = safeFileStem('${'a' * 198} . tail', 'course');
      expect(stem, 'a' * 198);
    });

    test('drops half of a broken surrogate pair', () {
      expect(safeFileStem('Loop\ud83c', 'course'), 'Loop');
      expect(safeFileStem('A\udfd4B', 'course'), 'A_B');
    });

    test('removes bidi controls and zero-width marks', () {
      expect(
        safeFileStem('Loop\u202egpx.exe', 'course'),
        'Loopgpx.exe',
      );
      expect(
        safeFileStem('\u2066River\u2069 \u200bLoop\u200e\ufeff', 'course'),
        'River_Loop',
      );
      expect(
        safeFileStem('Lo\u00adop\u2060 5K\u061c', 'course'),
        'Loop_5K',
      );
    });

    test('sees through hidden characters to an empty or reserved name', () {
      expect(
        safeFileStem('\u200b\u2060\u202e', 'course'),
        'course',
      );
      expect(
        safeFileStem('C\u200bON', 'course'),
        '_CON',
      );
      expect(
        safeFileStem('\u200b..Loop', 'course'),
        'Loop',
      );
    });

    test('keeps a non-joiner between Persian letters and drops one between Latin ones', () {
      expect(
        safeFileStem('مسیر می\u200cدویم', 'course'),
        'مسیر_می\u200cدویم',
      );
      expect(
        safeFileStem('Lo\u200cop\u200d 5K', 'course'),
        'Loop_5K',
      );
      expect(
        safeFileStem('می\u200c\u200c', 'course'),
        'می',
      );
    });

    test('keeps a joiner after an Indic virama, at the end of a word too', () {
      expect(
        safeFileStem('ශ\u0dca\u200dරී පාර', 'course'),
        'ශ\u0dca\u200dරී_පාර',
      );
      expect(
        safeFileStem('അവന\u0d4d\u200d', 'course'),
        'അവന\u0d4d\u200d',
      );
    });

    test('keeps a joined emoji whole', () {
      expect(
        safeFileStem('👩\u200d🦰 Loop', 'course'),
        '👩\u200d🦰_Loop',
      );
      expect(
        safeFileStem('❤\ufe0f\u200d🔥 Hill', 'course'),
        '❤\ufe0f\u200d🔥_Hill',
      );
    });

    test('leaves no dangling joiner where the cut falls', () {
      expect(
        safeFileStem('${'a' * 193}👩\u200d🦰', 'course'),
        '${'a' * 193}👩',
      );
    });
  });
}
