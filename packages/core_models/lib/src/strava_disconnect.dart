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

/// The refusals (`500`) that leave the link in place: the tokens could not be
/// dropped, or the row could not be stamped. Trying again is the repair.
bool isStravaDisconnectUnfinished(String? code) =>
    code == 'vault_cleanup_failed' || code == 'stamp_failed';

/// A disconnect the function could not finish; the link is still in place.
/// [cause] is the transport's exception, kept for the log.
class StravaDisconnectUnfinished implements Exception {
  const StravaDisconnectUnfinished(this.code, {this.cause});

  final String code;
  final Object? cause;

  @override
  String toString() => 'StravaDisconnectUnfinished($code, $cause)';
}
