import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A button that names its label's colour through `styleFrom` gets Material's
/// pressed tint in that colour, painted twice, and a coral or red label then
/// reads 3.9:1 on a dialog while the finger is down. `AppButtonStyles`
/// (packages/ui_kit) carries a tint that was measured, so a coloured label
/// comes from there. The ordinary text colour has the room to spare.
void main() {
  List<String> offenders(String path, String src) => [
        for (final m in _styleFrom.allMatches(src))
          if (_colouredLabel(m.group(1)!, _span(src, m.end - 1)))
            '$path:${_line(src, m.start)}',
        for (final m in _button.allMatches(src))
          if (_redWords.hasMatch(_span(src, m.end - 1)))
            '$path:${_line(src, m.start)}',
      ];

  test('a button with a coloured label takes an AppButtonStyles style', () {
    final bad = <String>[];
    var shared = 0;
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      shared += RegExp(r'\bAppButtonStyles\.danger').allMatches(src).length;
      if (f.path.endsWith('widgets/destructive_alert_dialog.dart')) continue;
      bad.addAll(offenders(f.path, src));
    }
    expect(bad, isEmpty,
        reason: 'use AppButtonStyles.danger(context), dangerFill(context) or '
            'label(color):\n${bad.join('\n')}');
    expect(shared, greaterThan(20), reason: 'the scan lost its buttons');
  });

  test('the scan refuses a coloured label and passes the rest', () {
    List<String> scan(String s) => offenders('x', s);
    expect(scan('TextButton.styleFrom(foregroundColor: cs.error)'), isNotEmpty);
    expect(
        scan('OutlinedButton.styleFrom(minimumSize: s, '
            'foregroundColor: AppSemanticColors.of(c).danger)'),
        isNotEmpty);
    expect(
        scan('TextButton.styleFrom(foregroundColor: semantic.primaryText)'),
        isNotEmpty);
    expect(
        scan('FilledButton.styleFrom(backgroundColor: scheme.error, '
            'foregroundColor: scheme.onError)'),
        isNotEmpty);
    expect(
        scan('TextButton(onPressed: go, child: Text(t, '
            'style: TextStyle(color: theme.colorScheme.error)))'),
        isNotEmpty);

    expect(
        scan('TextButton.styleFrom(foregroundColor: '
            'theme.colorScheme.onSurface)'),
        isEmpty);
    expect(scan('TextButton.styleFrom(minimumSize: s)'), isEmpty);
    expect(scan('FilledButton.styleFrom(backgroundColor: white)'), isEmpty);
    expect(scan('TextButton(style: AppButtonStyles.danger(c), child: t)'),
        isEmpty);
  });
}

final _styleFrom =
    RegExp(r'\b(Text|Outlined|Elevated|Filled)Button\.styleFrom\(');
final _button =
    RegExp(r'\b(?:Text|Outlined|Elevated|Filled)Button(?:\.(?:icon|tonal))?\(');
final _red = RegExp(r'\b(?:error|onError|danger|onDanger)\b');
final _redWords = RegExp(r'\bcolor:[^,;]*(?:\.error|\.danger)\b');

bool _colouredLabel(String kind, String args) {
  if (kind == 'Filled') return _red.hasMatch(args);
  final color = RegExp(r'\bforegroundColor:\s*([^,]*)').firstMatch(args);
  return color != null && !RegExp(r'\bonSurface\b').hasMatch(color.group(1)!);
}

int _line(String src, int at) => '\n'.allMatches(src.substring(0, at)).length + 1;

String _span(String src, int open) {
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '(') depth++;
    if (src[i] == ')' && --depth == 0) return src.substring(open, i + 1);
  }
  return src.substring(open);
}
