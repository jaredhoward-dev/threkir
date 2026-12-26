import 'package:core_models/core_models.dart';

import 'auth_error.dart';
import 'l10n/gen/app_localizations.dart';

/// What to tell the runner about the runs a manual sync did not land, or null
/// when it landed them all (decisions § 3389). [parked] runs need an answer
/// from the runner; the rest go up later without one.
///
/// More than two reasons at once are counted together: the banner is up for
/// six seconds.
String? syncProblem(AppLocalizations l10n, RunPushOutcome outcome,
    {required int parked}) {
  final stopped = outcome.interruptedBy;
  final reasons = {
    ...outcome.trackFailed,
    ...outcome.refused.keys,
    ...outcome.uncompared,
    ...outcome.unconfirmed,
  };
  final unsent = outcome.retryable.difference(reasons).length;
  final waiting = [
    if (outcome.trackFailed.isNotEmpty)
      l10n.historySyncTrackFailed(outcome.trackFailed.length),
    if (outcome.refused.isNotEmpty)
      l10n.historySyncRefused(outcome.refused.length),
    if (outcome.uncompared.isNotEmpty)
      l10n.historySyncImportsWaiting(outcome.uncompared.length),
    if (outcome.unconfirmed.isNotEmpty)
      l10n.historySyncUnconfirmed(outcome.unconfirmed.length),
    if (unsent > 0) l10n.historySyncUnsent(unsent),
  ];
  final lines = [
    if (stopped != null)
      friendlyError(l10n, stopped)
    else if (waiting.isNotEmpty) ...[
      if (waiting.length > 2)
        l10n.historySyncSeveralReasons(outcome.retryable.length)
      else
        ...waiting,
      l10n.historySyncTriesAgain,
    ],
    if (parked > 0) l10n.historySyncBlocked(parked),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}
