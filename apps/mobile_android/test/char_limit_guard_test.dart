// The server counts a capped text column in code points. Flutter's `maxLength`
// and `LengthLimitingTextInputFormatter` count grapheme clusters, so they let
// through joined emoji the server refuses, and cut a paste with nothing said;
// `String.length` counts UTF-16 units (decisions § 3492). A capped field takes
// `charLimitCounter`, its save `refuseTooLong`, and a check in code
// `withinChars` or `clampChars`. `char_limit_guard.test.ts` is web's half.
import 'package:flutter_test/flutter_test.dart';

import 'source_scan.dart';

// Fields that hold digits or a code, where the counts cannot differ.
const _allowedFields = <String, int>{
  // Hour, minute and second digits.
  'lib/manual_duration_input.dart': 1,
  // A three-letter currency code.
  'lib/widgets/event_form_sheet.dart': 1,
};

const _allowedLengths = <String, int>{
  // `chars` is already a list of code points.
  'lib/client_name.dart': 1,
  // A log line, not a field.
  'lib/loggable_message.dart': 2,
};

final _field = RegExp(r'\bmaxLength\s*:|\bLengthLimitingTextInputFormatter\(');
const _cap = r'(?:columnLength\(|_?\w*(?:[Nn]ame|[Tt]itle|[Pp]lace|[Nn]otes?|'
    r'[Tt]ext|[Mm]essage|[Rr]eason|[Ee]mail|[Dd]escription|[Ll]abel|[Ss]urface)'
    r'Max\b|\w*MaxChars\b|kMax\w*Chars\b|k\w+MaxLength\b)';
final _length = RegExp(r'(?<!\.runes)\.length\s*(?:>=?|<=?)\s*'
    '$_cap'
    r'|\.substring\(0,\s*'
    '$_cap');

int _fields(String source) => _field.allMatches(blankNonCode(source)).length;
int _lengths(String source) => _length
    .allMatches(blankNonCode(source, keepInterpolations: true))
    .length;

Map<String, int> _scan(int Function(String) count) {
  final found = <String, int>{};
  for (final file in dartFiles('lib')) {
    if (file.path.startsWith('lib/l10n/gen/')) continue;
    final n = count(file.readAsStringSync());
    if (n > 0) found[file.path] = n;
  }
  return found;
}

void main() {
  test('the scan finds the shapes it is for', () {
    expect(dartFiles('lib').length, greaterThan(300));
    expect(_fields('maxLength: 120,'), 1);
    expect(_fields('[LengthLimitingTextInputFormatter(500)]'), 1);
    expect(_fields('// No maxLength: it counts what the screen shows'), 0);
    expect(_lengths('if (title.length > groupRunTitleMax) return;'), 1);
    expect(_lengths("x.length > columnLength('routes.name')"), 1);
    expect(_lengths('s.substring(0, kPlanDescriptionMaxChars)'), 1);
    expect(_lengths(r"x = '${s.substring(0, noteMaxChars - 1)}…';"), 1);
    expect(_lengths(r"x = 'a ${b} s.substring(0, noteMaxChars)';"), 0);
    expect(_lengths('note.runes.length <= kFlagNoteMax'), 0);
    expect(_lengths('rows.length > kMaxSeasonRaces'), 0);
  });

  test('no field takes a plain maxLength', () {
    expect(
      _scan(_fields),
      _allowedFields,
      reason: 'hold a text field to its limit with '
          'buildCounter: charLimitCounter(controller, max)',
    );
  });

  test('no text cap is checked in UTF-16 units', () {
    expect(
      _scan(_lengths),
      _allowedLengths,
      reason: 'compare with withinChars or clampChars from lib/char_limit.dart',
    );
  });
}
