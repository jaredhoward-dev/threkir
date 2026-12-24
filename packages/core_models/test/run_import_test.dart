import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

Run _run(RunSource source, [Map<String, dynamic>? metadata]) => Run(
      id: 'r',
      startedAt: DateTime.utc(2026),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: source,
      metadata: metadata,
    );

void main() {
  test('runIsImport says what private.run_is_import says', () {
    final body = Directory('../../apps/backend/supabase/migrations')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.sql'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final defined = RegExp(
        r'function private\.run_is_import\(.*?\$\$(.*?)\$\$',
        dotAll: true);
    final sql = body
        .map((f) => defined.allMatches(f.readAsStringSync()).lastOrNull)
        .nonNulls
        .last
        .group(1)!;
    Set<String> quoted(String pattern) => {
          for (final m in RegExp(r"'(\w+)'")
              .allMatches(RegExp(pattern).firstMatch(sql)!.group(1)!))
            m.group(1)!,
        };
    expect({
      for (final s in RunSource.values) if (runIsImport(_run(s))) s.name,
    }, quoted(r'p_source in \(([^)]*)\)'));
    final keys = quoted(r'array\[([^\]]*)\]');
    expect(keys, isNotEmpty);
    for (final key in keys) {
      expect(runIsImport(_run(RunSource.app, {key: 'x'})), isTrue, reason: key);
    }
    expect(runIsImport(_run(RunSource.app, {'title': 'restored_at'})), isFalse);
  });
}
