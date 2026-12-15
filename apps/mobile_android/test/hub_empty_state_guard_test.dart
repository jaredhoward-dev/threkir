// A hub tab hands its one action to the hub's FAB, so an empty state whose
// button calls the same function shows that action twice on one screen
// (decisions § 2662, § 3001). Fails when an `EmptyState`'s `onCta` is the
// callback the file's `PrimaryAction` already carries.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _primary = RegExp(r'PrimaryAction\([^;]*?onPressed:\s*([^,]+),', dotAll: true);
final _cta = RegExp(r'onCta:\s*([^,]+),');

List<String> repeats(String src) {
  if (!src.contains('HubTabBody(')) return const [];
  final primary = {for (final m in _primary.allMatches(src)) m.group(1)!.trim()};
  return [
    for (final m in _cta.allMatches(src))
      if (primary.contains(m.group(1)!.trim())) m.group(1)!.trim(),
  ];
}

void main() {
  test('no hub tab repeats its primary action in its empty state', () {
    final problems = [
      for (final f in Directory('lib/screens').listSync().whereType<File>())
        if (f.path.endsWith('.dart'))
          for (final r in repeats(f.readAsStringSync())) '${f.path}: $r',
    ];
    expect(problems, isEmpty);
  });

  test('the guard sees a repeat', () {
    expect(
      repeats('HubTabBody(primary: PrimaryAction(label: a, onPressed: _add,), '
          'body: EmptyState(onCta: _add,))'),
      ['_add'],
    );
  });
}
