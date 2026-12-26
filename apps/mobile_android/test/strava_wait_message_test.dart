import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/strava_wait_message.dart';

void main() {
  test('every locale carries the figure, in minutes or hours', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      expect(stravaWaitText(l, 7 * 60), isNot(stravaWaitText(l, 7 * 3600)),
          reason: '$locale');
      for (final s in [7 * 60, 7 * 3600]) {
        final wait = stravaWaitText(l, s);
        expect(wait, contains('7'), reason: '$locale');
        expect(l.stravaClubsErrRateLimited(wait), contains(wait),
            reason: '$locale');
        expect(l.integrationsSyncPartialRateLimited(0, 0, wait), contains(wait),
            reason: '$locale');
        expect(l.integrationsStravaConnectedPartialRateLimited(0, 0, wait),
            contains(wait),
            reason: '$locale');
      }
    }
  });

  test('with no wait known no locale states a figure', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      final wait = stravaWaitText(l, null);
      for (final line in [
        l.stravaClubsErrRateLimited(wait),
        l.integrationsSyncPartialRateLimited(0, 0, wait),
        l.integrationsStravaConnectedPartialRateLimited(0, 0, wait),
      ]) {
        expect(line, contains(wait), reason: '$locale');
        expect(line, isNot(matches(RegExp('[1-9]'))), reason: '$locale');
      }
    }
  });
}
