import 'package:flutter/material.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/list_format.dart';

/// A list of localised names is punctuated by the locale (decisions § 2717).
/// Web twin: apps/web/src/lib/i18n/list_format.test.ts, which pins the same
/// literals on Intl.ListFormat and holds every ARB's templates to it.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ja = lookupAppLocalizations(const Locale('ja'));
  final de = lookupAppLocalizations(const Locale('de'));
  final es = lookupAppLocalizations(const Locale('es'));

  test('a list of names reads in the locale\'s own punctuation and conjunction',
      () {
    const names = ['Winter base', 'Hill block', 'Summer 5k'];
    expect(formatList(en, names), 'Winter base, Hill block, and Summer 5k');
    expect(formatList(ja, names), 'Winter base、Hill block、Summer 5k');
    expect(formatList(de, names), 'Winter base, Hill block und Summer 5k');
    expect(formatList(ja, ['冬のベース', '坂道']), '冬のベース、坂道');
    expect(formatList(en, ['A', 'B']), 'A and B');
    expect(formatList(de, ['A', 'B']), 'A und B');
    expect(formatList(ja, ['Solo']), 'Solo');
    expect(formatList(en, []), '');
  });

  test('a plain run has the separator and no conjunction', () {
    expect(formatList(en, ['1', '3', '5'], kind: ListKind.plain), '1, 3, 5');
    expect(formatList(ja, ['1', '3', '5'], kind: ListKind.plain), '1、3、5');
    expect(formatList(de, ['1', '3', '5'], kind: ListKind.plain), '1, 3, 5');
    expect(formatList(ja, ['5 km', 'Tempo'], kind: ListKind.plain),
        '5 km、Tempo');
  });

  test('Spanish says "e" before an i sound, "y" otherwise', () {
    expect(formatList(es, ['Padre', 'hijo']), 'Padre e hijo');
    expect(formatList(es, ['Agua', 'Isla']), 'Agua e Isla');
    expect(formatList(es, ['Agua', 'hielo']), 'Agua y hielo');
    expect(formatList(es, ['A', 'B', 'iglesia']), 'A, B e iglesia');
  });
}
