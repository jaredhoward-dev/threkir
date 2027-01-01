import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/activity_type_labels.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/run_discipline.dart';

void main() {
  final cases = ((jsonDecode(File('../../fixtures/run_discipline_cases.json')
          .readAsStringSync()) as Map)['cases'] as List)
      .cast<List<dynamic>>();

  test('every stored sub_sport has the shared answer, and an unknown one has '
      'none', () {
    for (final [stored, expected] in cases) {
      expect(runDiscipline(stored)?.name, expected, reason: '$stored');
    }
    expect(runDiscipline(null), isNull);
  });

  test('every word is reached and named in every language', () {
    expect({for (final [_, word] in cases) ?word},
        {for (final d in Discipline.values) d.name});
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final d in Discipline.values) {
        expect(disciplineLabel(l10n, d).trim(), isNotEmpty,
            reason: '${d.name} in $locale');
      }
    }
  });
}
