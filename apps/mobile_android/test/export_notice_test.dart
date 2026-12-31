import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/export_notice.dart';
import '../lib/l10n/gen/app_localizations.dart';

const _kinds = [
  'data_export_ready',
  'data_export_failed',
  'data_export_expired',
];
const _formats = ['backup', 'csv', 'gpx'];

void main() {
  test('every locale names every format with the screen label, first', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final kind in _kinds) {
        final lines = <String>{};
        for (final format in _formats) {
          final line = exportNoticeLine(l10n, kind, format);
          final name = exportName(l10n, format)!;
          expect(line, isNotNull, reason: '$locale $kind $format');
          expect(line, startsWith(name), reason: '$locale $kind $format');
          expect(line, isNot(contains('{')), reason: '$locale $kind $format');
          lines.add(line!);
        }
        if (locale == const Locale('en')) expect(lines, hasLength(3));
      }
    }
  });

  test('the English lines', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(
      exportNoticeLine(l10n, 'data_export_ready', 'backup'),
      'Everything: your download is ready',
    );
    expect(
      exportNoticeLine(l10n, 'data_export_failed', 'csv'),
      "A list of my runs: we couldn't make your download. Try again from "
      'Settings',
    );
    expect(
      exportNoticeLine(l10n, 'data_export_expired', 'gpx'),
      'Cloud export (GPX zip): your download was removed after 7 days. Ask '
      'for a new one any time',
    );
  });

  test('no format, an unknown one or another kind answers null', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final kind in _kinds) {
      expect(exportNoticeLine(l10n, kind, null), isNull);
      expect(exportNoticeLine(l10n, kind, ''), isNull);
      expect(exportNoticeLine(l10n, kind, 'parquet'), isNull);
      expect(exportNoticeLine(l10n, kind, 'toString'), isNull);
    }
    expect(exportNoticeLine(l10n, 'kudos', 'backup'), isNull);
    expect(exportNoticeLine(l10n, 'constructor', 'backup'), isNull);
  });
}
