// Source-scan guard: run detail, and every section it draws, keeps the page
// gutter (`AppInsets.gutter`). The page mixed side margins of 12, 16, 20 and
// 24 dp, so its left edge stepped in and out down the screen.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _files = [
  'lib/screens/run_detail_screen.dart',
  'lib/screens/public_run_screen.dart',
  'lib/widgets/run_race_section.dart',
  'lib/widgets/run_segment_efforts.dart',
  'lib/widgets/run_social_section.dart',
  'lib/widgets/workout_review_section.dart',
  'lib/widgets/pacing_strategy_section.dart',
  'lib/widgets/run_park_course_chips.dart',
];

/// A side inset of 20 or 24 spelled out: a page margin of its own.
final _literal = RegExp(
    r'EdgeInsets(?:Directional)?\.(?:fromLTRB|fromSTEB|all|symmetric)\((?:horizontal:\s*)?(?:20|24)\b');

void main() {
  test('run pages take their side margin from AppInsets.gutter', () {
    final found = <String>[];
    for (final path in _files) {
      final lines = File(path).readAsLinesSync();
      expect(lines.join('\n'), contains('AppInsets.gutter'), reason: path);
      for (final (i, line) in lines.indexed) {
        if (_literal.hasMatch(line)) found.add('$path:${i + 1}: ${line.trim()}');
      }
    }
    expect(found, isEmpty);
  });
}
