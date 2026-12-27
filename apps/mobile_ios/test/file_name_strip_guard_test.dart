// A file named after what a person typed goes through `safeFileStem`
// (lib/file_name.dart), which keeps every script. An ASCII-only strip turned a
// route called 皇居ランニング into a file called "route.gpx" (decisions § 3434).
//
// Every negated ASCII class in lib/ is listed here with what it is for, so a new
// one is a decision rather than a copy. `file_name_strip_guard.test.ts` is web's
// half.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _listed = <String, int>{
  // Matches a word boundary in the server's answer, strips nothing.
  'lib/account_erasure.dart': 2,
  // The club's web address.
  'lib/club_slug.dart': 1,
  // Matches an rpc error code, strips nothing.
  'lib/group_run.dart': 2,
  // Splits a guide title into search words.
  'lib/help_guides.dart': 1,
  // Keyword matching on imported labels.
  'lib/route_marker_import.dart': 1,
};

final _asciiOnly =
    RegExp(r'\[\^[^\]\n]*(?:a-z|\\w)[^\]\n]*\]', caseSensitive: false);

int _count(String source) => _asciiOnly
    .allMatches(source.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), ''))
    .length;

void main() {
  test('the pattern sees the strip this guard is about, and not a Unicode one',
      () {
    expect(_count(r"name.replaceAll(RegExp(r'[^a-zA-Z0-9-_ ]'), '')"), 1);
    expect(_count(r"name.replaceAll(RegExp(r'[^\w-]+'), '-')"), 1);
    expect(_count(r"name.replaceAll(RegExp(r'[^\p{L}\p{N}]+'), '-')"), 0);
  });

  test('the finisher certificate is named through safeFileStem', () {
    final source = File('lib/widgets/finisher_certificate_card.dart')
        .readAsStringSync();
    expect(source, contains("safeFileStem(widget.eventTitle, 'event')"));
  });

  test('no ASCII-only strip is left unlisted, and no listing is stale', () {
    final found = <String, int>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final count = _count(file.readAsStringSync());
      if (count > 0) found[file.path] = count;
    }
    expect(
      found,
      _listed,
      reason: 'a file named from typed text uses safeFileStem; anything else '
          'is listed with its reason',
    );
  });
}
