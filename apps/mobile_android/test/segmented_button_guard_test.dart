// Source-scan guard for issue #666. `SegmentedButton` divides the width it is
// given equally between its segments and then truncates the labels inside
// them — no ellipsis, no fade, no overflow banner. Measured against real
// Roboto across the seven ARB locales at 320 / 360 / 411 dp and 1.0x / 2.0x,
// ten of the app's eleven segmented controls lost characters; two of them at
// 1.0x, with no text scaling involved at all. Given room instead of a bound it
// takes its intrinsic width and bursts the container (decisions § 500).
//
// The replacement is ui_kit's `ChoiceChipRow`. The ban is allowlist-free on
// purpose: the one control that measured clean did so only for its two current
// labels in seven current locales, which is not a property, it is a
// coincidence.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Blanks comments and string literals to spaces, preserving offsets.
String _blank(String src) {
  final out = src.split('');
  var i = 0;
  while (i < src.length) {
    final c = src[i];
    if (c == '/' && i + 1 < src.length && src[i + 1] == '/') {
      var j = src.indexOf('\n', i);
      if (j < 0) j = src.length;
      for (var k = i; k < j; k++) {
        out[k] = ' ';
      }
      i = j;
    } else if (c == '/' && i + 1 < src.length && src[i + 1] == '*') {
      var j = src.indexOf('*/', i + 2);
      j = j < 0 ? src.length : j + 2;
      for (var k = i; k < j; k++) {
        if (out[k] != '\n') out[k] = ' ';
      }
      i = j;
    } else if (c == '\'' || c == '"') {
      var j = i + 1;
      while (j < src.length) {
        if (src[j] == r'\') {
          j += 2;
          continue;
        }
        if (src[j] == c) {
          j++;
          break;
        }
        if (src[j] == '\n') break;
        j++;
      }
      for (var k = i + 1; k < j - 1 && k < src.length; k++) {
        if (out[k] != '\n') out[k] = ' ';
      }
      i = j;
    } else {
      i++;
    }
  }
  return out.join();
}

List<String> _scan(String source, String path) {
  final hits = <String>[];
  final blanked = _blank(source);
  for (final match
      in RegExp(r'\b(SegmentedButton|ButtonSegment)\b').allMatches(blanked)) {
    final line = '\n'.allMatches(blanked.substring(0, match.start)).length + 1;
    hits.add('$path:$line');
  }
  return hits;
}

final _wrapping =
    RegExp(r'\bwrapping(?:Choice|Filter|Action|Input)?Chip\(');

List<File> _appAndKit() => [
      for (final root in const ['lib', '../../packages/ui_kit/lib'])
        for (final entity in Directory(root).listSync(recursive: true))
          if (entity is File && entity.path.endsWith('.dart')) entity,
    ];

int _lineAt(String s, int at) =>
    '\n'.allMatches(s.substring(0, at)).length + 1;

List<String> _bareChips(String source, String path) {
  final blanked = _blank(source);
  return [
    for (final m in RegExp(
            r'\b(?:Choice|Filter|Action|Input|Raw)?Chip(?:\.elevated)?\(')
        .allMatches(blanked))
      '$path:${_lineAt(blanked, m.start)}',
  ];
}

List<String> _countBadges(String source, String path) {
  final blanked = _blank(source);
  final hits = <String>[];
  for (final m in RegExp(r'\bBadge(\.count)?\(').allMatches(blanked)) {
    var depth = 0;
    var end = m.end - 1;
    for (; end < blanked.length; end++) {
      if (blanked[end] == '(') depth++;
      if (blanked[end] == ')' && --depth == 0) break;
    }
    final args = blanked.substring(m.end, end);
    if (m.group(1) != null || RegExp(r'\blabel:').hasMatch(args)) {
      hits.add('$path:${_lineAt(blanked, m.start)}');
    }
  }
  return hits;
}

void main() {
  test('no screen builds a SegmentedButton', () {
    final files = <File>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) files.add(entity);
    }
    // Assert the population, not only the property.
    expect(files.length, greaterThan(100));
    final offenders = <String>[];
    for (final file in files) {
      offenders.addAll(_scan(file.readAsStringSync(), file.path));
    }
    expect(offenders, isEmpty,
        reason: 'use ui_kit ChoiceChipRow — a chip is sized by its own label '
            'and the run reflows, so no label is ever truncated. '
            'Offenders: ${offenders.join(', ')}');
  });

  // Material's chips draw their label on one line and fade out what the
  // screen has no room for, at large text or in a long language (decisions
  // §§ 3513, 3525, 3539).
  test('nothing builds a Material chip that can cut its label', () {
    final offenders = <String>[];
    var wrapping = 0;
    for (final file in _appAndKit()) {
      final source = file.readAsStringSync();
      wrapping += _wrapping.allMatches(_blank(source)).length;
      if (file.path.endsWith('/wrapping_chips.dart')) continue;
      offenders.addAll(_bareChips(source, file.path));
    }
    expect(wrapping, greaterThan(40));
    expect(offenders, isEmpty,
        reason: 'use ui_kit wrappingChoiceChip, wrappingFilterChip, '
            'wrappingActionChip, wrappingInputChip, wrappingChip or '
            'ChoiceChipRow. '
            'Offenders: ${offenders.join(', ')}');
  });

  // Material's Badge grows over its icon as the text does (decisions
  // §§ 3513, 3525). One with no label is a dot, which does not grow.
  test('nothing puts a count on an icon with a plain Badge', () {
    final offenders = <String>[];
    var counted = 0;
    for (final file in _appAndKit()) {
      final source = file.readAsStringSync();
      counted += RegExp(r'\bCountedIcon\(').allMatches(_blank(source)).length;
      if (file.path.endsWith('/counted_icon.dart')) continue;
      offenders.addAll(_countBadges(source, file.path));
    }
    expect(counted, greaterThan(4));
    expect(offenders, isEmpty,
        reason: 'use ui_kit CountedIcon. Offenders: ${offenders.join(', ')}');
  });

  group('the matcher', () {
    test('flags the control', () {
      expect(_scan('SegmentedButton<int>(segments: []);', 'x.dart'),
          ['x.dart:1']);
    });

    test('flags a lone ButtonSegment, which cannot exist without one', () {
      expect(_scan('final s = ButtonSegment(value: 1);', 'x.dart'),
          ['x.dart:1']);
    });

    test('spares a mention inside a line comment', () {
      expect(_scan('// SegmentedButton is banned\n', 'x.dart'), isEmpty);
    });

    test('spares a mention inside a doc block', () {
      expect(_scan('/*\n ButtonSegment\n*/\nChoiceChipRow();', 'x.dart'),
          isEmpty);
    });

    test('spares a mention inside a string literal', () {
      expect(_scan("final s = 'SegmentedButton';", 'x.dart'), isEmpty);
    });

    test('spares the replacement', () {
      expect(_scan('ChoiceChipRow<int>(options: [ChoiceChipOption()]);', 'x.dart'),
          isEmpty);
    });

    test('flags each bare chip and spares the wrapping ones', () {
      for (final chip in const [
        'ChoiceChip(',
        'FilterChip(',
        'FilterChip.elevated(',
        'ActionChip(',
        'InputChip(',
        'RawChip(',
        'Chip(',
      ]) {
        expect(_bareChips('$chip label: Text(x));', 'x.dart'), ['x.dart:1'],
            reason: chip);
      }
      expect(
          _bareChips(
              'wrappingFilterChip(label: x); wrappingActionChip(label: x); '
              'wrappingInputChip(c, label: x); wrappingChip(c, label: x); '
              'ParkCourseFilterChip(x); _MetaChip(x);',
              'x.dart'),
          isEmpty);
    });

    test('flags a badge with a count and spares a dot', () {
      expect(_countBadges('Badge(label: Text(n), child: Icon(i));', 'x.dart'),
          ['x.dart:1']);
      expect(_countBadges('Badge.count(count: n);', 'x.dart'), ['x.dart:1']);
      expect(
          _countBadges(
              'Badge(smallSize: 8, child: Icon(i)); f(label: x);', 'x.dart'),
          isEmpty);
    });

    test('spares a longer identifier that merely contains the name', () {
      expect(_scan('MySegmentedButtonShim();', 'x.dart'), isEmpty);
    });
  });
}
