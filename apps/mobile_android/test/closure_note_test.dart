import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/closure_note.dart';

/// The Dart reader of `fixtures/closure_note_cases.json`, the case table the
/// web test reads too.
void main() {
  final cases = (jsonDecode(
              File('../../fixtures/closure_note_cases.json').readAsStringSync())
          as Map<String, dynamic>)['cases'] as List;

  for (final c in cases.cast<Map<String, dynamic>>()) {
    test('readClosureNote: ${c['name']}', () {
      final read = readClosureNote(c['note'] as String?);
      expect(read.text, c['text']);
      final source = read.source;
      expect(
          source == null ? null : {'name': source.name, 'url': source.url},
          c['source']);
    });
  }
}
