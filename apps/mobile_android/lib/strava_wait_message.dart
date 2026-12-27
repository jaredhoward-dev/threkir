/// The words for a Strava throttle's wait, slotted into the sentences that
/// report one. Mirrors web's `integrations/strava_wait_message.ts`.
library;

import 'package:core_models/core_models.dart';

import 'l10n/gen/app_localizations.dart';

String stravaWaitText(AppLocalizations l10n, int? retryAfterS) {
  final wait = stravaRetryWait(retryAfterS);
  switch (wait.unit) {
    case StravaRetryUnit.minutes:
      return l10n.integrationsStravaWaitMinutes(wait.n);
    case StravaRetryUnit.hours:
      return l10n.integrationsStravaWaitHours(wait.n);
    case StravaRetryUnit.unknown:
      return l10n.integrationsStravaWaitUnknown;
  }
}
