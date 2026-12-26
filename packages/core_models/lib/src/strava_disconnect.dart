/// What the `strava-import` Edge Function's `disconnect` answers, and how
/// much of it a client may claim (decisions § 3348).
///
/// `200 { ok: true, strava_deauth }` means the link and tokens are gone here.
/// `strava_deauth` is the separate question of whether Strava ended its side:
/// `ok` it did, `skipped` there was nothing of this account's to end,
/// `failed` it may not have. Only the first two earn a plain "disconnected";
/// anything else, an absent field included, says the app may still be listed
/// at Strava. A needless mention costs a look at one page; a missing one
/// leaves an access the runner believes is gone.
///
/// TS↔Dart parity pair with
/// `apps/web/src/lib/integrations/strava_disconnect.ts`. Lives in the SHARED
/// core_models package because `api_client` consumes it, so it needs no
/// iOS-twin mirror.
library;

/// Where an athlete revokes an app's access themselves.
const String kStravaAppsUrl = 'https://www.strava.com/settings/apps';

enum DisconnectOutcome { done, grantMayRemain }

DisconnectOutcome stravaDisconnectOutcome(Object? data) {
  final deauth = data is Map ? data['strava_deauth'] : null;
  return deauth == 'ok' || deauth == 'skipped'
      ? DisconnectOutcome.done
      : DisconnectOutcome.grantMayRemain;
}

/// The refusals (`500`) that leave a link in place: it could not be ended, or
/// it was connected again meanwhile (decisions § 3397). `vault_cleanup_failed`
/// is an older function's. Trying again is the repair.
bool isStravaDisconnectUnfinished(String? code) =>
    code == 'vault_cleanup_failed' || code == 'stamp_failed';

const _endedByStrava = {'athlete_deauthorized', 'invalid_grant', 'unauthorized'};

typedef StravaEnd = ({String at, bool heldElsewhere});

/// When the link ended, for a runner who did not end it and has not closed the
/// notice saying so (decisions § 3397): Strava reported that the athlete
/// removed the app, stopped accepting the grant, or its athlete was linked to
/// two accounts and the other one kept the link (`heldElsewhere`, decisions
/// § 3425), where connecting is refused until it is disconnected there. Null
/// otherwise. `at` is the row's own text, because closing the notice writes it
/// back.
StravaEnd? stravaEndToTell(Map<String, dynamic>? row) {
  final at = row?['disconnected_at'];
  if (at is! String || at == row?['end_dismissed_for']) return null;
  final reason = row?['disconnected_reason'];
  final heldElsewhere = reason == 'duplicate_athlete';
  return heldElsewhere || _endedByStrava.contains(reason)
      ? (at: at, heldElsewhere: heldElsewhere)
      : null;
}

/// A disconnect the function could not finish; the link is still in place.
/// [cause] is the transport's exception, kept for the log.
class StravaDisconnectUnfinished implements Exception {
  const StravaDisconnectUnfinished(this.code, {this.cause});

  final String code;
  final Object? cause;

  @override
  String toString() => 'StravaDisconnectUnfinished($code, $cause)';
}
