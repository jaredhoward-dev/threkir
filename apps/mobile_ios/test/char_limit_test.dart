import 'package:flutter_test/flutter_test.dart';

import '../lib/char_limit.dart';

// Mirrors apps/web/src/lib/util/char_limit.test.ts.

final _runner = String.fromCharCode(0x1f3c3);
final _family = String.fromCharCodes(
    [0x1f468, 0x200d, 0x1f469, 0x200d, 0x1f467, 0x200d, 0x1f466]);

void main() {
  test('charCount: counts code points, as char_length does', () {
    expect(charCount(''), 0);
    expect(charCount('tempo'), 5);
    expect(charCount(_runner), 1);
    expect(charCount(_family), 7);
    expect(charCount('e\u0301'), 2);
    expect(charCount('a\nb'), 3);
  });

  test('charCount: no text is zero characters', () {
    expect(charCount(null), 0);
  });

  test('withinChars: takes text that is long only in UTF-16 units', () {
    expect(withinChars(_runner * 60, 60), isTrue);
    expect(withinChars(_runner * 61, 60), isFalse);
  });

  test('withinChars: refuses joined emoji a grapheme count would let through',
      () {
    expect(withinChars(_family * 8, 60), isTrue);
    expect(withinChars(_family * 9, 60), isFalse);
  });

  test('clampChars: keeps whole characters and never half of one', () {
    expect(clampChars('tempo', 5), 'tempo');
    expect(clampChars('tempo run', 5), 'tempo');
    expect(clampChars(_runner * 3, 2), _runner * 2);
    expect(clampChars('', 5), '');
  });
}
